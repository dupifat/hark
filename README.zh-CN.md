<p align="center">
  <img src="Sources/Hark/Resources/AppIcon-master.jpg" width="128" alt="hark logo" />
</p>

<h1 align="center">hark</h1>

<p align="center">
  <strong>轻量、100% 本地离线的 macOS 26 (Apple Silicon) 中英文语音输入工具。</strong>
</p>

<p align="center">
  <a href="README.md">English</a> | 简体中文
</p>

<p align="center">
  <a href="https://github.com/dupifat/hark/releases/latest">下载最新版 Release</a> ·
  <a href="#快速安装与上手无需编译">快速安装</a> ·
  <a href="#日常使用方式">使用方式</a> ·
  <a href="DESIGN.md">架构设计</a>
</p>

---

**hark** 静默驻留在 macOS 菜单栏，基于 [`dkaraush/tinyasr`](https://github.com/dkaraush/tinyasr) 完全在本地运行：边说边实时把文字打进当前输入框，并在识别到更准确上下文时自动修订前文。无需联网、无需 API Key、无订阅费，音频与识别内容绝不离开你的 Mac，也不落盘保存历史。

## 核心特性

- **100% 本地离线与隐私保护**：内置 INT4 量化 Zipformer 模型、Silero VAD 静音过滤、`tinylid` 自动语种识别与 `tinypar` 自动分段；所有文字仅在内存中临时流转，退出即清空。
- **开箱即用中英文双语**：默认内置中文（原生支持简体 `zh-Hans` / 繁体 `zh-Hant`，句内英文单词自动保留）与英文（`en-ru-uk`）模型，支持自动切语；设置页还可按需下载 35+ 其他语种包。
- **边说边实时上屏 + 自动修订**：说话时文字直接实时输入到光标位置，不干扰系统剪贴板；当模型修正前文同音字/标点或自动切换中英文时，仅退格修改变化部分。若你在说话途中**手动敲键盘改字**或**切换了窗口**，hark 会立即锁定已输入前缀，绝不回删你的手动修改。
- **智能混合热键**：默认 **右 Option (`⌥`)**（可在设置中自定义）——长按即说即停，双击进入免提连说，按 `Esc` 随时取消。
- **macOS 26 Liquid Glass 悬浮提示**：不抢焦点的玻璃质感悬浮状态条，自动跟随输入框光标；遇到密码框或不可编辑区域时自动退回剪贴板并提示「已复制」。

---

## 快速安装与上手（无需编译）

**系统要求**：**macOS 26 (Tahoe) 及以上**，**Apple Silicon 芯片**（M1 / M2 / M3 / M4 / M5）。

### 第 1 步：下载并安装
1. 前往 [**GitHub Releases 页面**](https://github.com/dupifat/hark/releases/latest) 下载最新的 **`hark-macos-arm64.zip`**。
2. 双击压缩包解压出 **`hark.app`**。
3. 将 **`hark.app`** 拖入 **`应用程序（/Applications）`** 文件夹。

### 第 2 步：首次打开前解除隔离属性（`xattr`）
由于 hark 目前采用开源免费构建（ad-hoc 签名，未经过付费 Apple 开发者公证），从浏览器下载后 macOS Gatekeeper 会默认拦截。只需打开 Mac 的**终端（Terminal）**执行一次：

```bash
xattr -cr /Applications/hark.app
```

### 第 3 步：启动并授予权限
从启动台（Launchpad）、聚焦搜索或 `/Applications` 打开 **hark**，首次启动会自动弹出引导窗口，按提示完成两项系统授权：

1. **麦克风权限** *（必需）* — 点击 **Grant Microphone**，允许 hark 在本地采集麦克风音频。
2. **辅助功能权限** *（推荐）* — 点击 **Open Accessibility Settings**，在 **系统设置 → 隐私与安全性 → 辅助功能** 中勾选开启 **hark**，用于响应全局右 Option 热键、实时把文字输入到当前应用以及跟随光标定位悬浮条。
   - *说明*：如果暂时跳过辅助功能授权，hark 依然可以用降级模式运行——点击菜单栏声波图标 → **Start Dictation** 开始录音，结束后文字会自动复制到剪贴板。

> **升级新版本提示**：以后下载新版覆盖 `/Applications/hark.app` 后，同样执行一次 `xattr -cr /Applications/hark.app`。因为每次开源构建的 ad-hoc 签名哈希会变化，如果升级后发现快捷键无响应，去 **系统设置 → 隐私与安全性 → 辅助功能** 里把 **hark** 先关闭再重新打开一次即可。

---

## 日常使用方式

把光标点进任意可输入的地方（备忘录、微信、浏览器、Slack、VS Code、终端等），用 **右 Option (`⌥`)** 即可随时听写：

| 操作 | 触发手势 |
|---|---|
| **按住说话（Push-to-talk）** | **长按 右 `⌥`**（> 0.25 秒）开始说，松开自动结束并精修 |
| **免提连说（Hands-free）** | **双击 右 `⌥`** 开始连续说话，再次轻按一次结束 |
| **中途取消** | 按 **`Esc`**（或悬停点击悬浮条上的 `✕`） |
| **重新复制上一句** | 点击菜单栏声波图标 → **Copy Last Transcript** |

### 常用设置
- **中英文自动切换**：默认选择 **Auto (`tinylid`)**，说中文或英文会自动识别切换；也可以在菜单栏直接锁定单一语种。
- **简体 / 繁体中文切换**：打开 **Settings (`⌘,`) → Language**，可自由选择 **简体中文 (`zh-Hans`)** 或 **繁體中文 (`zh-Hant`)**。
- **下载更多语言**：打开 **Settings (`⌘,`) → Models**，可直接下载日语、韩语、粤语、法语、德语、西班牙语等 35+ 语言包（自动校验 SHA-256）。
- **自定义热键与麦克风**：在 **Settings (`⌘,`) → General** 中可录制任意修饰键或组合键，以及指定外接麦克风。

---

## 从源码自行编译（开发者）

依赖环境：macOS 26+、Xcode 26+、Rust（`rustup` + `aarch64-apple-darwin`）、Python 3、[XcodeGen](https://github.com/yonaskolb/XcodeGen)（`brew install xcodegen`）。

```bash
git clone --recurse-submodules https://github.com/dupifat/hark.git
cd hark
./scripts/build-tinyasr.sh
./scripts/fetch-models.sh
./scripts/build-appicon.sh
xcodegen generate
xcodebuild -project hark.xcodeproj -scheme hark -configuration Release build
```

完整架构、状态机与 TinyASR FFI 设计详见 [DESIGN.md](DESIGN.md)。

---

## 开源协议

本项目基于 **BSD 3-Clause License**（[LICENSE](LICENSE)）开源。内置与引用的第三方开源组件（`tinyasr` Apache 2.0、Silero VAD MIT）说明见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
