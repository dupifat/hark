<p align="center">
  <img src="Sources/Hark/Resources/AppIcon-master.jpg" width="128" alt="hark icon" />
</p>

<h1 align="center">hark</h1>

<p align="center">
  <strong>A lightweight, 100% on-device Chinese &amp; English dictation utility for macOS 26 (Apple Silicon).</strong>
</p>

<p align="center">
  English | <a href="README.zh-CN.md">简体中文</a>
</p>

<p align="center">
  <a href="https://github.com/dupifat/hark/releases/latest">Download Latest Release</a> ·
  <a href="#quick-start-no-build-required">Quick Start</a> ·
  <a href="#how-to-use">How to Use</a> ·
  <a href="DESIGN.md">Architecture</a>
</p>

---

**hark** lives quietly in your macOS menu bar, streams words directly at your active cursor as you speak, automatically revises earlier words as context improves, and runs entirely offline using [`dkaraush/tinyasr`](https://github.com/dkaraush/tinyasr). No cloud APIs, no subscriptions, no audio or transcript data ever leaves your Mac.

## Features

- **100% offline & private**: Powered by quantized INT4 Zipformer models, Silero VAD, `tinylid` spoken language ID, and `tinypar` paragraph formatting. Zero transcript history is written to disk.
- **Chinese & English out of the box**: Bundles Chinese (`zh-Hans` / `zh-Hant`, with inline English preserved) and English (`en-ru-uk`) packs with automatic language detection, plus 35+ optional language packs downloadable inside Settings.
- **Live streaming typing with smart revision**: Words appear directly at your cursor while you speak and refine themselves incrementally in place—without touching your clipboard. If you manually type a fix or switch windows mid-dictation, hark immediately locks earlier text so your edits are never undone.
- **Smart hybrid hotkey**: Default **Right Option (`⌥`)** (customizable in Settings)—hold for push-to-talk, double-tap for hands-free mode, `Esc` to cancel.
- **macOS 26 Liquid Glass HUD**: Non-activating floating status pill anchored near your text caret, with automatic clipboard fallback in secure password fields or non-editable targets.

---

## Quick Start (No Build Required)

**System Requirements**: **macOS 26 (Tahoe) or later** on an **Apple Silicon Mac** (M1 / M2 / M3 / M4 / M5).

### 1. Download & Install
1. Go to the [**Releases page**](https://github.com/dupifat/hark/releases/latest) and download **`hark-macos-arm64.zip`**.
2. Double-click the zip file to extract **`hark.app`**.
3. Drag **`hark.app`** into your **`/Applications`** folder.

### 2. Allow First Launch (`xattr`)
Because hark is an open-source, ad-hoc signed build (not notarized with a paid Apple Developer account), macOS Gatekeeper flags downloaded zips on first launch. Open **Terminal** once and run:

```bash
xattr -cr /Applications/hark.app
```

### 3. Open & Grant Permissions
Launch **hark** from Launchpad, Spotlight, or `/Applications`. On first launch, the onboarding window walks you through two macOS permissions:

1. **Microphone** *(required)* — Click **Grant Microphone** so hark can capture audio locally on your Mac.
2. **Accessibility** *(recommended)* — Click **Open Accessibility Settings** and enable **hark** under **System Settings → Privacy & Security → Accessibility**. This enables the global Right Option hotkey, live typing at your cursor, and caret-anchored HUD positioning.
   - *Note*: If you skip Accessibility, hark still runs in degraded mode—you can click the menu bar waveform icon → **Start Dictation**, and the finished text will be copied to your clipboard automatically.

> **Updating to a newer release**: After replacing `/Applications/hark.app` with a newer release, re-run `xattr -cr /Applications/hark.app`. Because ad-hoc builds change binary hash across releases, if the global hotkey stops responding after an update, toggle **hark** off and back on once in **System Settings → Privacy & Security → Accessibility**.

---

## How to Use

Click into any text field (Notes, browser, Slack, WeChat, VS Code, Terminal, etc.) and trigger hark with **Right Option (`⌥`)**:

| Action | Gesture |
|---|---|
| **Push-to-talk** | **Hold Right `⌥`** (> 0.25 s) while speaking, release to finalize |
| **Hands-free toggle** | **Double-tap Right `⌥`** to start speaking, press once again to stop |
| **Cancel & discard** | Press **`Esc`** (or click the `✕` button on the floating pill) |
| **Copy last transcript** | Click the menu bar waveform icon → **Copy Last Transcript** |

### Tips
- **Switching Chinese / English**: Leave language on **Auto (`tinylid`)** to switch seamlessly between Chinese and English, or pick a fixed language from the menu bar.
- **Simplified / Traditional Chinese**: Open **Settings (`⌘,`) → Language** to choose between **Simplified Chinese (简体中文)** and **Traditional Chinese (繁體中文)**.
- **More languages**: Open **Settings (`⌘,`) → Models** to download additional TinyASR packs (Japanese, Korean, French, German, Spanish, Cantonese, etc.) with built-in SHA-256 verification.
- **Custom hotkey & microphone**: Configurable under **Settings (`⌘,`) → General**.

---

## Building from Source (Developers)

Prerequisites: macOS 26+, Xcode 26+, Rust (`rustup` + `aarch64-apple-darwin`), Python 3, and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
git clone --recurse-submodules https://github.com/dupifat/hark.git
cd hark
./scripts/build-tinyasr.sh
./scripts/fetch-models.sh
./scripts/build-appicon.sh
xcodegen generate
xcodebuild -project hark.xcodeproj -scheme hark -configuration Release build
```

See [DESIGN.md](DESIGN.md) for the full architecture, state machines, and TinyASR FFI design.

---

## License

hark is licensed under the **BSD 3-Clause License** ([LICENSE](LICENSE)). See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for Apache 2.0 (`tinyasr` & models) and MIT (Silero VAD) notices.
