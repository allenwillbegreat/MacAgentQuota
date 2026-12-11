#!/usr/bin/env python3
"""查询 Codex 和 Antigravity CLI 的额度，并只缓存显示所需的数据。"""

import argparse
import datetime
import fcntl
import json
import math
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request

from common import DATA_DIR, load, save

STATE = "query_state.json"
PROVIDERS = ("agy", "codex")
DEBUG = bool(os.environ.get("MAC_AGENT_QUOTA_DEBUG"))


def number(value):
    if type(value) in (int, float) and math.isfinite(value):
        return value
    return None


def agy_binary():
    config = load("config.json")
    override = config.get("agy_path")
    if isinstance(override, str) and override:
        path = os.path.expanduser(override)
        return shutil.which(path) if os.path.isabs(path) else None

    # Finder 和 LaunchAgent 不会加载终端的 PATH。
    paths = [os.path.expanduser("~/.local/bin"), "/opt/homebrew/bin", "/usr/local/bin"]
    paths.extend(p for p in os.get_exec_path() if os.path.isabs(p))
    return shutil.which("agy", path=os.pathsep.join(paths))


def agy_reset(bucket, now):
    reset_time = bucket.get("reset_time")
    if isinstance(reset_time, str):
        try:
            # agy 会输出纳秒，macOS 自带的 Python 3.9 只支持微秒精度。
            iso = re.sub(r"\.(\d+)", lambda match: "." + match[1][:6].ljust(6, "0"), reset_time, count=1)
            reset = datetime.datetime.fromisoformat(iso.replace("Z", "+00:00")).timestamp()
            if reset > 0:
                return reset
        except (ValueError, OverflowError):
            pass

    seconds = number(bucket.get("reset_in_seconds"))
    if seconds is not None and seconds > 0:
        return now + seconds
    return None


def parse_agy(payload, now):
    command = payload.get("command")
    data = command.get("data") if isinstance(command, dict) else None
    groups = data.get("groups") if isinstance(data, dict) else None
    if not isinstance(groups, list):
        return []

    quotas = {}
    for group in groups:
        if not isinstance(group, dict) or not isinstance(group.get("buckets"), list):
            continue
        for bucket in group["buckets"]:
            if not isinstance(bucket, dict):
                continue
            key = bucket.get("id")
            if not isinstance(key, str) or not key.startswith("gemini-"):
                continue
            window = bucket.get("window")
            fraction = number(bucket.get("remaining_fraction"))
            amount = number(bucket.get("remaining_amount"))
            quotas[key] = {
                "id": key,
                "window": window if isinstance(window, str) else "",
                "remaining_percentage": 100 * fraction if fraction is not None and 0 <= fraction <= 1 else None,
                "remaining_amount": amount if amount is not None and amount >= 0 else None,
                "resets_at": agy_reset(bucket, now),
                "disabled": bucket.get("disabled") is True,
            }
    return list(quotas.values())


def fetch_agy():
    binary = agy_binary()
    if not binary:
        return "missing_cli"

    try:
        # 在空目录执行，避免把当前工程配置带入额度查询。
        with tempfile.TemporaryDirectory(prefix="mac-agent-quota-agy-") as cwd:
            result = subprocess.run(
                [binary, "usage", "--json"], cwd=cwd, stdin=subprocess.DEVNULL,
                stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, check=True, timeout=15,
            )
        payload = json.loads(result.stdout)
    except subprocess.TimeoutExpired:
        return "timeout"
    except (OSError, subprocess.CalledProcessError, ValueError):
        return "query_failed"

    if not isinstance(payload, dict) or payload.get("status") != "SUCCESS":
        return "query_failed"
    now = time.time()
    quotas = parse_agy(payload, now)
    if not any(q["remaining_percentage"] is not None or q["remaining_amount"] is not None or q["disabled"]
               for q in quotas):
        return "no_data"
    save("agy.json", {"updated": now, "quotas": quotas})
    return "ok"


def codex_auth():
    codex_home = os.path.expanduser(os.environ.get("CODEX_HOME") or "~/.codex")
    try:
        with open(os.path.join(codex_home, "auth.json")) as f:
            auth = codex_tokens(json.load(f))
            if auth:
                return auth
    except (OSError, ValueError):
        pass

    try:
        result = subprocess.run(
            ["/usr/bin/security", "find-generic-password", "-s", "Codex Auth", "-w"],
            capture_output=True, check=True, timeout=10,
        )
        return codex_tokens(json.loads(result.stdout))
    except (OSError, subprocess.SubprocessError, ValueError):
        return None


def codex_tokens(data):
    tokens = data.get("tokens") if isinstance(data, dict) else None
    if not isinstance(tokens, dict):
        return None
    access = tokens.get("access_token") or tokens.get("accessToken")
    account = tokens.get("account_id") or tokens.get("accountId")
    if isinstance(access, str) and access:
        return access, account if isinstance(account, str) else None
    return None


def parse_codex(data, now):
    limits = data.get("rate_limit") if isinstance(data, dict) else None
    if not isinstance(limits, dict):
        return {}
    windows = {}
    for bucket in (limits.get("primary_window"), limits.get("secondary_window")):
        if not isinstance(bucket, dict):
            continue
        used = number(bucket.get("used_percent"))
        if used is None:
            continue
        duration = number(bucket.get("limit_window_seconds")) or 0
        reset = number(bucket.get("reset_at"))
        after = number(bucket.get("reset_after_seconds"))
        if reset is None and after is not None:
            reset = now + after
        if reset is not None and reset > 1e12:
            reset /= 1000
        window = "five_hour" if 0 < duration <= 86400 else "weekly"
        windows[window] = {"used_percentage": used, "resets_at": reset, "window_seconds": duration}
    return windows


def fetch_codex():
    auth = codex_auth()
    if not auth:
        return "not_logged_in"

    access, account = auth
    req = urllib.request.Request(
        "https://chatgpt.com/backend-api/wham/usage",
        headers={"User-Agent": "codex-cli", "Accept": "application/json"},
    )
    req.add_unredirected_header("Authorization", f"Bearer {access}")
    if account:
        req.add_unredirected_header("ChatGPT-Account-Id", account)
    try:
        with urllib.request.urlopen(req, timeout=10) as response:
            data = json.load(response)
    except urllib.error.HTTPError:
        return "http_error"
    except (OSError, ValueError):
        return "query_failed"

    now = time.time()
    windows = parse_codex(data, now)
    if not windows:
        return "no_data"
    save("codex.json", {"updated": now, **windows})
    return "ok"


def stop_query(_signal, _frame):
    # 允许 subprocess.run 清理正在执行的 CLI 子进程。
    raise SystemExit(0)


def main(due, force=False, until=None):
    with open(os.path.join(DATA_DIR, "query.lock"), "a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return

        state = load(STATE)
        for provider, fetch in (("agy", fetch_agy), ("codex", fetch_codex)):
            last = state.get(provider)
            checked = number(last.get("checked")) if isinstance(last, dict) else None
            # 加锁后确认 Swift 检查的记录仍然有效，避免与终端手动刷新重复。
            if not force and due.get(provider) != (checked or 0):
                continue
            started = time.time()
            if until is not None and started >= until:
                return
            status = fetch()
            state[provider] = {"checked": started, "status": status}
            save(STATE, state)
            if DEBUG:
                print(f"{provider}: {status}", file=sys.stderr)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--force", action="store_true", help="刷新两个服务")
    mode.add_argument("--due", action="append", nargs=2, metavar=("PROVIDER", "LAST_CHECKED"),
                      help="查询 Swift 选定的服务")
    parser.add_argument("--until", type=float, help="自动查询窗口结束的 Unix 时间")
    args = parser.parse_args()
    if args.due and (args.until is None or not math.isfinite(args.until)):
        parser.error("--due requires a finite --until")
    if args.force and args.until is not None:
        parser.error("--until is only for automatic queries")
    due = {}
    for provider, value in args.due or []:
        try:
            checked = float(value)
        except ValueError:
            parser.error("LAST_CHECKED must be a finite number")
        if provider not in PROVIDERS or not math.isfinite(checked):
            parser.error("--due requires a known provider and a finite LAST_CHECKED")
        due[provider] = checked
    signal.signal(signal.SIGTERM, stop_query)
    if args.until is not None:
        remaining = args.until - time.time()
        if remaining <= 0:
            sys.exit(0)
        signal.signal(signal.SIGALRM, stop_query)
        signal.setitimer(signal.ITIMER_REAL, remaining)
    main(due, force=args.force, until=args.until)
