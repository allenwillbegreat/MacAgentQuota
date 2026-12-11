<p align="center">
  <img src="docs/logo.png" alt="MacAgentQuota Logo" width="128" height="128" />
</p>

<h1 align="center">MacAgentQuota</h1>

<p align="center">
  <strong>A native macOS desktop quota widget crafted to Apple's macOS 15 (Sequoia) Human Interface Guidelines</strong><br />
  Monitor <strong>Codex</strong> and <strong>Antigravity (Gemini)</strong> remaining quotas and reset countdowns right on your desktop
</p>

<p align="center">
  <a href="README.md">简体中文</a> | English
</p>

<p align="center">
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14.0%2B-000000?logo=apple&logoColor=white" />
  <img alt="SwiftUI" src="https://img.shields.io/badge/SwiftUI-AppKit-F05138?logo=swift&logoColor=white" />
  <img alt="License MIT" src="https://img.shields.io/badge/License-MIT-blue.svg" />
</p>

---

## Previews

### Dark Mode
![MacAgentQuota Dark Mode Preview](docs/preview-dark.png)

### Light Mode
![MacAgentQuota Light Mode Preview](docs/preview-light.png)

---

## Highlights

- **Authentic macOS 15 (Sequoia) Widget Geometry**
  - Supports all three official macOS widget sizes: **Small (`170 × 170`)**, **Medium (`364 × 170`)**, and **Large (`364 × 382`)** with instant switching and saved placement.
  - Continuous `22pt` squircle frame paired with concentric `10pt` outer glass channels and `12pt` inner provider cards ($22 - 10 = 12$).
- **Native Vibrancy & Dual Appearance**
  - Uses AppKit `NSVisualEffectView` (`.hudWindow` in Dark Mode, `.popover` in Light Mode) for live behind-window desktop blur plus a subtle `1px` specular glass edge highlight.
  - Supports **System / Light / Dark** appearance modes; remaining quotas `≤ 20%` automatically shift to Apple System Red.
- **Apple Optical Typography & Tabular Figures**
  - Native `SF Pro Display` / `SF Pro Text` / `PingFang SC` hierarchy with `.monospacedDigit()` on all percentages, remaining counts, and countdowns to eliminate layout jitter.
- **Lightweight, Zero-Xcode Build**
  - Compiles directly via Apple Command Line Tools (`swiftc`), lives cleanly on the desktop layer without cluttering the Dock, and handles macOS sleep/wake automatically.

---

## Prerequisites

- **macOS 14.0+** (macOS 15 Sequoia recommended) with Apple Command Line Tools installed:
  ```bash
  xcode-select --install
  ```
- **Codex**: Signed in with an official ChatGPT account (`codex login`).
- **Antigravity (Gemini)**: Official `agy` CLI (v1.5.22+) installed and signed in so `agy usage --json` returns quota data.
  - To specify a custom `agy` binary path, create `~/.mac-agent-quota/config.json`:
    ```json
    {"agy_path": "~/.local/bin/agy"}
    ```

> Official subscription accounts are required; third-party API keys or relay endpoints are not supported.

---

## Installation

```bash
git clone https://github.com/allenwillbegreat/MacAgentQuota.git
cd MacAgentQuota
bash install.sh
```

The installer will:
1. Compile `build/MacAgentQuota.app` using `swiftc`;
2. Copy the app to `~/Applications/MacAgentQuota.app`;
3. Register a user `LaunchAgent` for login startup and launch the widget in the top-right corner of your desktop.

### Build Only
```bash
bash build.sh
open build/MacAgentQuota.app
```

---

## Usage

- **Reposition**: Drag anywhere on the widget background; its position is persisted automatically.
- **Switch Size & Appearance**: Right-click the widget or click the gauge icon in the macOS menu bar:
  - **Widget Size**: Small (`170 × 170`) / Medium (`364 × 170`) / Large (`364 × 382`)
  - **Appearance**: Follow System / Light / Dark
  - **Show / Hide / Refresh Now / Quit**
- **Hover Refresh**: Hover over the top-right corner of the widget to reveal a subtle refresh button.
- **Smart Refresh Schedule**:
  - Automatically checks once per hour between `08:00` and `22:00` (Asia/Shanghai) and pauses overnight to save energy while displaying the latest local cache.
  - Automatically cancels timers and in-flight queries on system sleep and resumes on wake.

---

## Troubleshooting

Run the diagnostic query manually to inspect provider status codes:

```bash
MAC_AGENT_QUOTA_DEBUG=1 /usr/bin/python3 -B ~/Applications/MacAgentQuota.app/Contents/Resources/fetcher.py --force
```

---

## Privacy

- All quota snapshots and state files stay strictly local in `~/.mac-agent-quota/` (`0700` permissions) with no third-party telemetry or cloud sync.
- Antigravity quotas are queried via the official `agy` CLI; Codex quotas read your local `~/.codex/auth.json` or macOS Keychain (`Codex Auth`) to query official `chatgpt.com`.

---

## Uninstall

```bash
bash uninstall.sh
```

Removes the LaunchAgent, `~/Applications/MacAgentQuota.app`, and `~/.mac-agent-quota/`.

---

## Project Structure

```text
MacAgentQuota/
├── Sources/
│   └── main.swift        # Native SwiftUI + AppKit desktop widget & menu bar app
├── scripts/
│   ├── fetcher.py        # Codex & Antigravity (Gemini) quota fetcher
│   └── common.py         # Atomic local JSON cache helpers
├── Assets/
│   └── AppIcon.icns      # Multi-resolution macOS app icon
├── docs/
│   ├── logo.png          # 1024×1024 master PNG logo
│   ├── logo.svg          # Scalable SVG vector logo
│   ├── preview-dark.png  # Dark mode showcase
│   └── preview-light.png # Light mode showcase
├── Info.plist            # App bundle metadata (LSUIElement)
├── build.sh              # Command-line Swift build script
├── install.sh            # Install & LaunchAgent setup script
├── uninstall.sh          # Clean uninstaller
└── LICENSE               # MIT License
```

---

## License

Released under the [MIT License](LICENSE).
