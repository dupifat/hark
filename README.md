# hark

A lightweight, 100% on-device macOS menu bar dictation utility for **macOS 26+ (Tahoe)** on **Apple Silicon (`arm64`)**, powered by [`dkaraush/tinyasr`](https://github.com/dkaraush/tinyasr).

See [DESIGN.md](DESIGN.md) for the complete architecture specification.

## Highlights

- **Private & offline**: Everything runs locally on Apple Silicon with Silero VAD, `tinylid` language detection, and `tinypar` automatic paragraph formatting. Zero audio or transcript data leaves your Mac or touches disk.
- **Chinese & English out of the box**: Bundles `zh.tzf` (native Simplified `zh-Hans` & Traditional `zh-Hant` + inline English) and `en-ru-uk.tzf` with a 2-pack LRU RAM cache (~90 MB) for instant Chinese ↔ English switching, plus on-demand Hugging Face downloads for 35+ additional language packs in Settings.
- **Smart hybrid hotkey**: Default **Right Option (`⌥`)** (customizable in Settings):
  - **Hold (> 0.25 s)**: Push-to-talk (release to finalize & insert).
  - **Double-tap**: Hands-free toggle (press again to stop).
  - **`Esc`**: Cancel immediately and discard.
- **macOS 26 Liquid Glass HUD**: Non-activating floating live-preview pill anchored near your text caret (or active window bottom-center) with a soft 5-minute recording cap.
- **Non-destructive insertion**: Pastes via `Cmd+V` and restores your previous clipboard after ~200 ms. Automatically falls back to clipboard + `"Copied"` notice in secure password fields, non-editable contexts, or when Accessibility isn't granted.

## Installing CI Builds on macOS

GitHub Actions compiles `hark-macos-arm64.zip` natively on `macos-26` (`arm64`) with ad-hoc signing (`CODE_SIGN_IDENTITY="-"`):

1. Download `hark-macos-arm64.zip` from **Actions** (or **Releases** on `v*` tags), unzip, and move `hark.app` into `/Applications/`.
2. Remove the macOS Gatekeeper quarantine attribute before first launch:
   ```bash
   xattr -cr /Applications/hark.app
   ```
3. Launch `hark.app` and complete the onboarding prompts for **Microphone** and **Accessibility**.

> **Note on TCC Accessibility across ad-hoc updates**: Because ad-hoc builds have a new binary hash on each CI build, macOS may ask you to re-toggle hark in **System Settings → Privacy & Security → Accessibility** after updating. To preserve Accessibility trust across updates locally, you can re-sign `/Applications/hark.app` with a persistent self-signed Keychain certificate (`codesign --force --deep --sign "Your Local Cert" /Applications/hark.app`).

## Building Locally (macOS 26, Apple Silicon)

Prerequisites: Xcode 26+, Rust (`rustup` + `aarch64-apple-darwin`), Python 3, and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
git clone --recurse-submodules https://github.com/dupifat/hark.git
cd hark
./scripts/build-tinyasr.sh
./scripts/fetch-models.sh
./scripts/build-appicon.sh
xcodegen generate
xcodebuild -project hark.xcodeproj -scheme hark -configuration Release build
```

## License

hark is licensed under the **BSD 3-Clause License** ([LICENSE](LICENSE)). See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for Apache 2.0 (`tinyasr` + models) and MIT (Silero VAD) attributions.
