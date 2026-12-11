<p align="center">
  <img src="docs/logo.png" alt="MacAgentQuota Logo" width="128" height="128" />
</p>

<h1 align="center">MacAgentQuota</h1>

<p align="center">
  <strong>一款严格遵循 macOS 15 (Sequoia) Apple HIG 规范的原生桌面 AI 额度小组件</strong><br />
  实时追踪 <strong>Codex</strong> 与 <strong>Antigravity (Gemini)</strong> 剩余配额与重置倒计时
</p>

<p align="center">
  简体中文 | <a href="README_EN.md">English</a>
</p>

<p align="center">
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14.0%2B-000000?logo=apple&logoColor=white" />
  <img alt="SwiftUI" src="https://img.shields.io/badge/SwiftUI-AppKit-F05138?logo=swift&logoColor=white" />
  <img alt="License MIT" src="https://img.shields.io/badge/License-MIT-blue.svg" />
</p>

---

## 视觉预览

### 深色模式 (Dark Mode)
![MacAgentQuota Dark Mode Preview](docs/preview-dark.png)

### 浅色模式 (Light Mode)
![MacAgentQuota Light Mode Preview](docs/preview-light.png)

---

## 设计与功能亮点

- **严格对齐 macOS 15 (Sequoia) 官方小组件几何规范**
  - 原生支持 **小号 (`170 × 170`)**、**中号 (`364 × 170`)**、**大号 (`364 × 382`)** 三种标准尺寸，一键切换并自动记忆位置与偏好。
  - 统一 `22pt` 平滑圆角（Squircle）、`10pt` 同心外框边距与 `12pt` 内部子卡片圆角（$22 - 10 = 12$），视觉紧凑克制。
- **原生动态毛玻璃材质 (Vibrancy)**
  - 基于 AppKit `NSVisualEffectView`（深色 `.hudWindow` / 浅色 `.popover`）实现实时壁纸透射与磨砂层次，搭配 `1px` 玻璃边缘高光内描边。
  - 支持 **跟随系统 / 浅色模式 / 深色模式** 实时切换，低余量（`≤ 20%`）自动高亮为苹果语义红（System Red）。
- **苹果原生排版与零抖动数值**
  - 自动匹配系统光学字体（`SF Pro Display` / `SF Pro Text` / `PingFang SC`），全部百分比、余量次数与倒计时开启等宽数字（`.monospacedDigit()`）。
- **轻量、省电且免 Xcode 编译**
  - 纯 SwiftUI + AppKit 单文件编译，仅依赖系统命令行工具，无需安装 Xcode。
  - 仅在桌面图标层之上、普通窗口之下静默驻留，不占程序坞（Dock），支持开机自启、自由拖拽、睡眠自动暂停与唤醒恢复。

---

## 使用前提

- **系统要求**：macOS 14.0 或更高版本（推荐 macOS 15 Sequoia），已安装 Apple Command Line Tools：
  ```bash
  xcode-select --install
  ```
- **Codex**：已通过官方 ChatGPT 账号登录 Codex CLI（可在终端执行 `codex login`）。
- **Antigravity (Gemini)**：已安装并登录官方 `agy` CLI（v1.5.22+），终端运行 `agy usage --json` 可正常返回额度。
  - 如 `agy` 安装在自定义路径，可在 `~/.mac-agent-quota/config.json` 中指定：
    ```json
    {"agy_path": "~/.local/bin/agy"}
    ```

> 仅支持官方订阅账号；第三方 API Key / 中转站无法读取官方配额窗口。

---

## 快速安装

```bash
git clone https://github.com/allenwillbegreat/MacAgentQuota.git
cd MacAgentQuota
bash install.sh
```

安装脚本会自动完成：
1. 调用系统 `swiftc` 编译生成 `build/MacAgentQuota.app`；
2. 安装至 `~/Applications/MacAgentQuota.app`；
3. 注册用户级 `LaunchAgent` 实现开机自动启动，并立即在桌面右上角显示小组件。

### 仅本地编译（不安装开机自启）
```bash
bash build.sh
open build/MacAgentQuota.app
```

---

## 日常使用

- **拖拽定位**：按住小组件任意空白处拖动即可调整位置，位置自动持久化。
- **切换尺寸与外观**：右键点击小组件，或点击顶部菜单栏的仪表盘图标：
  - **小组件尺寸**：小号 (`170 × 170`) / 中号 (`364 × 170`) / 大号 (`364 × 382`)
  - **外观模式**：跟随系统 / 浅色模式 / 深色模式
  - **显示 / 隐藏 / 立即刷新 / 退出小组件**
- **悬停快捷刷新**：鼠标悬停至小组件右上角时会浮现刷新图标，点击可立即强制同步。
- **刷新策略**：
  - 默认在北京时间 `08:00 – 22:00` 期间每 **1 小时**自动轮询一次，夜间（`22:00 – 08:00`）暂停自动查询并展示本地缓存；
  - 系统进入睡眠时自动中止定时器和在途任务，唤醒后自动恢复。

---

## 排查问题

若某项额度一直显示 `—`，可在终端运行脱敏诊断命令查看各服务状态：

```bash
MAC_AGENT_QUOTA_DEBUG=1 /usr/bin/python3 -B ~/Applications/MacAgentQuota.app/Contents/Resources/fetcher.py --force
```

---

## 隐私说明

- 所有缓存与查询状态仅保存在本机目录 `~/.mac-agent-quota/`（权限 `0700`），不上传至任何第三方服务器。
- Antigravity 额度通过官方 `agy usage --json` 读取；Codex 额度仅使用本机 `~/.codex/auth.json` 或钥匙串中的 `Codex Auth` 向官方 `chatgpt.com` 查询。

---

## 卸载

```bash
bash uninstall.sh
```

卸载会移除开机自启项、应用本体 `~/Applications/MacAgentQuota.app` 及本地缓存目录 `~/.mac-agent-quota`。

---

## 项目结构

```text
MacAgentQuota/
├── Sources/
│   └── main.swift        # SwiftUI + AppKit 原生桌面小组件与菜单栏控制
├── scripts/
│   ├── fetcher.py        # Codex & Antigravity (Gemini) 配额采集器
│   └── common.py         # 本地原子化 JSON 缓存读写
├── Assets/
│   └── AppIcon.icns      # macOS 多分辨率应用图标
├── docs/
│   ├── logo.png          # 1024×1024 高清应用图标
│   ├── logo.svg          # 纯矢量 Logo 源文件
│   ├── preview-dark.png  # 深色模式全尺寸预览
│   └── preview-light.png # 浅色模式全尺寸预览
├── Info.plist            # macOS 应用元信息 (LSUIElement)
├── build.sh              # 免 Xcode 一键编译脚本
├── install.sh            # 安装与 LaunchAgent 注册脚本
├── uninstall.sh          # 完整卸载脚本
└── LICENSE               # MIT License
```

---

## License

本项目基于 [MIT License](LICENSE) 开源。
