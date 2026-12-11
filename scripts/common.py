"""Local quota cache storage under ~/.mac-agent-quota/."""

import json
import os
import tempfile

DATA_DIR = os.path.expanduser("~/.mac-agent-quota")
os.makedirs(DATA_DIR, mode=0o700, exist_ok=True)


def load(name):
    try:
        with open(os.path.join(DATA_DIR, name)) as f:
            data = json.load(f)
            return data if isinstance(data, dict) else {}
    except (OSError, ValueError):
        return {}


def save(name, obj):
    """Atomic JSON write to prevent partial reads by the desktop widget."""
    fd, tmp = tempfile.mkstemp(dir=DATA_DIR)
    try:
        with os.fdopen(fd, "w") as f:
            json.dump(obj, f, allow_nan=False)
        os.replace(tmp, os.path.join(DATA_DIR, name))
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)
