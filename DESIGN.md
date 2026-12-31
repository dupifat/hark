# hark — v1 Architecture & Design Specification

## 1. Overview

**hark** is a lightweight, privacy-first, on-device dictation utility for **macOS 26+ (Tahoe)** on **Apple Silicon (`arm64`)**. It lives unobtrusively in the menu bar, streams live transcription previews inside a floating macOS 26 Liquid Glass pill near the active text caret, runs a higher-accuracy second pass when speech ends, and inserts the result directly at the cursor in any app.

### Core Goals
- **Zero-cloud privacy**: 100% on-device speech recognition via [`dkaraush/tinyasr`](https://github.com/dkaraush/tinyasr). No audio leaves the machine; no transcript history is ever persisted to disk.
- **Fast, bilingual out of the box**: Bundled Chinese (`zh`) and English (`en-ru-uk`) INT4 quantized Zipformer packs plus `silero_vad`, `tinylid` auto-detection, and a 2-pack LRU RAM cache (~90 MB) enable instant Chinese ↔ English switching.
- **Effortless ergonomics**: Smart hybrid global hotkey (default **Right Option `⌥`**: hold for push-to-talk, double-tap for hands-free toggle) with live streaming preview and non-destructive clipboard-restoring insertion.
- **Reproducible CI-first build**: Authored cross-platform (including Linux), compiled and tested natively on GitHub Actions `macos-26` (`arm64`) runners via `XcodeGen`, Rust Cargo, and `xcodebuild`.

### Non-Goals for v1
- No LLM post-processing, rewriting, or prompt templates (raw STT output + `tinypar` paragraphing only).
- No persistent transcript history or search database.
- No menu bar icon animation, sound cues, system media ducking, or Launch at Login (`SMAppService`).
- No Intel (`x86_64`) support, Mac App Store sandboxing, Developer ID notarization, DMG installer, Homebrew Cask, or Sparkle auto-updater (all deferred post-v1).

---

## 2. High-Level Architecture

hark is a non-sandboxed `LSUIElement = true` macOS application structured into cleanly separated, testable Swift modules backed by a native Rust C-API library (`TinyASR.xcframework`).

```mermaid
flowchart LR
    subgraph Input["Input & Triggers"]
        HK["HotkeyMonitor<br/>(CGEventTap)"]
        MIC["AudioCaptureService<br/>(AVAudioEngine -> 16kHz f32)"]
    end

    subgraph Core["Orchestration (DictationCoordinator)"]
        SM["Session State Machine<br/>(PTT / Hands-Free / 5m Cap)"]
        LID["LanguageCoordinator<br/>(tinylid + 2-Pack LRU)"]
    end

    subgraph Engine["TinyASRKit (Swift Package)"]
        FFI["CTinyASR C Bridge<br/>(tinyasr.h / tinylid.h)"]
        RUST["TinyASR.xcframework<br/>(libtinyasr.a + Silero VAD + tinypar)"]
    end

    subgraph Output["UI & Text Output"]
        HUD["FloatingHUDController<br/>(Liquid Glass NSPanel)"]
        INS["TextInsertionService<br/>(AX + Pasteboard + Cmd+V)"]
        MB["MenuBar & Settings<br/>(SwiftUI + Copy Last)"]
    end

    HK --> SM
    MIC --> SM
    SM --> LID
    LID --> FFI
    FFI --> RUST
    RUST -->|"Streaming partials + RMS"| HUD
    RUST -->|"Final second-pass + tinypar"| INS
    INS -->|"Fallback: Copied"| HUD
    INS -->|"Store single lastTranscript"| MB
```

### Concurrency & Threading Model
- **`@MainActor`**: All AppKit/SwiftUI UI (`FloatingHUDController`, `MenuBarController`, `SettingsView`, `OnboardingView`), `DictationCoordinator` state transitions, `NSPasteboard` snapshots/writes, and `AXUIElement` queries.
- **Audio Real-Time Tap (`AVAudioEngine` render thread)**: Zero-allocation/lock-minimal copy of converted 16 kHz mono `Float32` frames into a thread-safe audio ring/chunk channel + RMS level computation. Never calls TinyASR directly on the CoreAudio IO thread.
- **`TinyASREngine` (`actor` / dedicated serial `DispatchQueue`)**: Owns all opaque C pointers (`tinyasr_models`, `tinyasr_session`, `tinyasr_file`, `tinylid`). All streaming chunk feeds, `tinylid` classification, pack loading/eviction, and second-pass decodes execute serially off the main thread so UI and audio capture never block.
- **Global Event Tap (`CFRunLoop` / background or main tap callback)**: Lightweight `CGEventTap` callback extracts key/modifier state and dispatches timestamps + events to the pure-Swift `HotkeyStateMachine`.

---

## 3. Core State Machines

### 3.1 Dictation Session State Machine

```mermaid
stateDiagram-v2
    [*] --> Idle

    Idle --> RecordingPTT : Hotkey held > 250ms
    Idle --> RecordingHandsFree : Hotkey double-tapped (<= 300ms)<br/>or Menu Bar "Start Dictation"

    RecordingPTT --> Finalizing : Hotkey released<br/>or 5-min soft cap reached
    RecordingHandsFree --> Finalizing : Hotkey pressed again,<br/>HUD Stop clicked,<br/>or 5-min soft cap reached

    RecordingPTT --> Idle : Esc pressed / HUD Cancel clicked<br/>(discard buffer & close mic)
    RecordingHandsFree --> Idle : Esc pressed / HUD Cancel clicked<br/>(discard buffer & close mic)

    Finalizing --> Inserting : Second-pass + tinypar complete<br/>(non-empty text)
    Finalizing --> Idle : Empty / silence-only result<br/>or Esc / Cancel during finalizing

    Inserting --> Feedback : Inserted at cursor<br/>or fell back to clipboard ("Copied")
    Feedback --> Idle : Auto-dismiss timer (~1.2s for "Copied",<br/>~0.15s fade for clean paste)

    RecordingPTT --> Error : Mic disconnect / engine failure
    RecordingHandsFree --> Error : Mic disconnect / engine failure
    Finalizing --> Error : Model/decode failure
    Error --> Idle : Brief HUD error toast (~2.5s)
```

Key invariants:
1. **Mic strictly scoped to Recording**: `AVAudioEngine` starts only on entering `Recording*` and stops immediately on exiting `Recording*` (into `Finalizing`, `Idle`, or `Error`).
2. **Soft 5-minute recording cap**: At `300s`, the coordinator transitions cleanly to `Finalizing`, runs the second pass, and inserts the transcript (never silently drops audio).
3. **Cancellation at any point**: Pressing `Esc` or clicking the HUD cancel button immediately aborts recording or discards an in-flight second pass without touching the clipboard or inserting text.

### 3.2 Smart Hybrid Hotkey State Machine

Default binding: **Right Option (`⌥`, keyCode `61` / `kVK_RightOption`)**. Customizable in Settings to any **modifier-only key** (Right Option, Left Option, Right Command, Left Command, Right Control, Fn/Globe) or **standard key combination** (e.g., `⌥Space`).

```mermaid
stateDiagram-v2
    [*] --> Idle

    Idle --> PendingFirstPress : Hotkey Down

    PendingFirstPress --> PushToTalkActive : Hold timer fires (250ms)<br/>while still held
    PendingFirstPress --> AwaitingSecondTap : Hotkey Up (< 250ms)<br/>start double-tap window (300ms)
    PendingFirstPress --> Idle : Another key pressed<br/>(modifier used as shortcut chord, e.g. ⌥C)

    AwaitingSecondTap --> HandsFreeActive : Hotkey Down within 300ms
    AwaitingSecondTap --> Idle : 300ms window expires<br/>or other key pressed

    PushToTalkActive --> Idle : Hotkey Up -> Stop & Finalize

    HandsFreeActive --> Idle : Hotkey Down (next press) -> Stop & Finalize
```

Important modifier-only ergonomics:
- **Chord suppression**: If the user holds Right Option and presses another key (e.g., `⌥Backspace`, `⌥Left`, `⌥3`) *before* the 250 ms PTT threshold expires, the state machine immediately cancels `PendingFirstPress` back to `Idle` so normal macOS Option-key typing and shortcuts are never hijacked.
- **No accidental single-tap triggers**: A stray single tap of Right Option (< 250 ms) expires cleanly after 300 ms without starting dictation.
- **Degraded mode without Accessibility**: If `AXIsProcessTrusted()` is `false`, `CGEventTap` cannot intercept global modifier events; the menu bar item exposes a manual **Start / Stop Dictation** action and shows a status badge linking to Accessibility settings.

---

## 4. Audio Capture Pipeline

### Capture & Conversion
- **Engine**: `AVAudioEngine` configured with the user-selected input device (`AudioDeviceID` via CoreAudio `kAudioOutputUnitProperty_CurrentDevice` on `inputNode.audioUnit`, defaulting to macOS System Default).
- **Resampling**: Hardware microphones typically run at 44.1 kHz or 48 kHz (mono or stereo). An `AVAudioConverter` converts incoming buffers on the fly to TinyASR's required format:
  - **Sample rate**: `16,000 Hz`
  - **Channels**: `1` (mono)
  - **Format**: `Float32` PCM normalized to `[-1.0, 1.0]`
- **Bluetooth / AirPods discipline**: Because opening a Bluetooth mic forces macOS into low-bitrate HFP/SCO output audio, `AVAudioEngine` is **never kept open while idle**. It starts on dictation start and tears down immediately when recording stops.
- **Level metering**: Each audio tap callback computes an exponentially smoothed RMS level (`[0.0, 1.0]`) published at ~30 Hz to the HUD waveform/bar indicator.
- **Utterance buffer**: All captured 16 kHz `Float32` samples for the current utterance are appended to an in-memory buffer for `tinylid` replay and the final full-context second pass. At the 5-minute soft cap, maximum buffer RAM is strictly bounded:
  `300 s × 16,000 samples/s × 4 bytes = 19.2 MB`.
- **Device hot-plug resilience**: Observes `AVAudioEngineConfigurationChange` and CoreAudio default-device changes. If the chosen microphone disconnects mid-recording, hark either seamlessly falls back to system default (if recording hasn't failed) or cleanly finalizes captured audio and surfaces a brief HUD notice.

---

## 5. TinyASR Engine, FFI & Model Management

### 5.1 Rust-to-Swift FFI Architecture

`dkaraush/tinyasr` is pinned as a git submodule at `vendor/tinyasr` and built with:

```bash
cargo build --release --target aarch64-apple-darwin --features c-api
```

This produces `libtinyasr.a` alongside `include/tinyasr.h` and `include/tinylid.h`, packaged by `scripts/build-tinyasr.sh` into `TinyASR.xcframework` and wrapped in a local Swift Package (`Packages/TinyASRKit`):

- **`CTinyASR`** (system/binary target): Exposes `tinyasr.h` and `tinylid.h` via a `module.modulemap` linked against `TinyASR.xcframework`.
- **`TinyASRKit`** (idiomatic Swift wrapper):
  - Wraps opaque C handles (`tinyasr_models`, `tinyasr_session`, `tinyasr_file`, `tinylid`) in RAII Swift classes (`deinit` guarantees corresponding C `*_free` calls).
  - Enforces TinyASR's single-language-code contract on `tinyasr_session_new` (each session receives one resolved ISO language code such as `"en"` or `"zh"`, never a multi-language string or null).
  - Attaches the bundled `tinypar` model via `tinyasr_set_para` for automatic paragraph segmentation on transcripts exceeding ~300 characters.
  - Uses built-in **Silero VAD** to gate non-speech segments and suppress silence hallucinations.
  - *(Implementation verification gate: exact C function parameter lists and struct layouts will be verified directly against the pinned `vendor/tinyasr/include/tinyasr.h` and `tinylid.h` headers before writing Swift bindings.)*

### 5.2 Model Packaging, Storage & Manifest

Because `TelegramMessenger/TinyASR` packages Chinese in `zh.tzf.gz` and English in `en-ru-uk.tzf.gz`, hark bundles both plus `silero_vad.onnx.gz`, `tinylid.bin.gz`, and `tinypar.tpar.gz` out of the box (decompressed at build time so `tinyasr_load_file` streams directly from disk).

#### Bundled Models (`.app/Contents/Resources/Models/`, ~77 MiB compressed)
| File (decompressed) | Role | Compressed Size |
|---|---|---|
| `zh.tzf` (`zh.tzf.gz`) | Mandarin Chinese ASR pack (`zh-Hans`, `zh-Hant` + inline English) | ~35.5 MiB |
| `en-ru-uk.tzf` (`en-ru-uk.tzf.gz`) | English, Russian, Ukrainian ASR pack | ~31.9 MiB |
| `silero_vad.onnx` (`silero_vad.onnx.gz`) | Silero VAD (shared by `tinyasr` and `tinylid`) | ~1.9 MiB |
| `tinylid.bin` (`tinylid.bin.gz`) | Spoken language identification (78 languages, 4-bit Whisper-tiny encoder) | ~3.7 MiB |
| `tinypar.tpar` (`tinypar.tpar.gz`) | Automatic paragraph splitting for long dictations (>300 chars) | ~700 KB |

> **Important Git Policy**: Model binaries (`.gz`) and `TinyASR.xcframework` are **never committed to Git**. They are fetched/built at build time via `scripts/fetch-models.sh` and `scripts/build-tinyasr.sh` (cached in GitHub Actions).

#### On-Demand Downloadable Models
- Stored in `~/Library/Application Support/hark/models/`.
- Driven by a static bundled `Resources/models-manifest.json` containing:
  ```json
  {
    "version": 1,
    "baseURL": "https://huggingface.co/TelegramMessenger/TinyASR/resolve/main/models/",
    "auxModels": [
      { "id": "tinylid", "filename": "tinylid.bin.gz", "sha256": "...", "bytes": 4194304, "bundled": true },
      { "id": "tinypar", "filename": "tinypar.tpar.gz", "sha256": "...", "bytes": 716800, "bundled": true }
    ],
    "packs": [
      {
        "id": "zh",
        "filename": "zh.tzf.gz",
        "languages": ["zh"],
        "displayName": "Chinese (中文)",
        "sha256": "...",
        "bytes": 37200000,
        "bundled": true
      },
      {
        "id": "en-es-it-pt",
        "filename": "en-es-it-pt.tzf.gz",
        "languages": ["en", "es", "it", "pt"],
        "displayName": "English / Spanish / Italian / Portuguese",
        "sha256": "...",
        "bytes": 36700000,
        "bundled": true
      }
    ]
  }
  ```
- Downloads write to a `.tmp` file, stream SHA-256 verification via `CryptoKit`, and atomically move into place on success. Corrupt or partial downloads are deleted automatically.

### 5.3 2-Pack LRU RAM Cache & `tinylid` Auto-Language Coordinator

- **2-Pack LRU Cache**: `TinyASREngine` keeps up to **2 loaded ASR packs** resident in RAM (~90 MB total). On first launch, the default/most recently used pack (and the other bundled pack once used) stays hot in memory, eliminating reload delay when alternating between Chinese and English.
- **Persistent Helpers**: `tinylid` (~4 MiB) and `tinypar` (~700 KB) stay loaded while the app runs.
- **Auto Language Mode (Default)**:
  1. When dictation starts, `LanguageCoordinator` immediately opens a streaming `tinyasr_session` using the **last-used language** (defaulting to `"en"` or `"zh"` based on user preference/last session) so live preview appears with zero wait.
  2. In parallel, VAD-filtered speech frames are fed to `tinylid`.
  3. Once **~1.5 seconds of VAD-detected speech** have accumulated, `tinylid` scores languages **restricted strictly to languages covered by currently installed packs**.
  4. If a different installed language wins above a confidence threshold (e.g., `>= 0.65`, with margin over the current language):
     - Close the provisional streaming session.
     - Retrieve (from 2-pack LRU) or load the winning pack and open a new `tinyasr_session` for the winning language code.
     - Replay the buffered PCM samples from the start of the utterance into the new session so the live HUD updates seamlessly in the correct language.
  5. When recording stops (`Finalizing`), run TinyASR's **full-context second pass** over the complete utterance buffer using the resolved winning language pack + `tinypar`.
- **Manual Language Mode**: If the user selects a specific language (e.g., `Chinese` or `English`) in the menu bar or Settings, `tinylid` is skipped and the selected pack/language is used directly for both streaming and second pass.

### 5.4 Chinese Script Output (Simplified / Traditional)
- Settings exposes a **Chinese Script** preference defaulting to **Simplified Chinese (`zh-Hans`, 简体中文)** with an option for **Traditional Chinese (`zh-Hant`, 繁體中文)**.
- `zh.tzf` natively supports both `"zh-Hans"` and `"zh-Hant"` decoder codes directly in `tinyasr_session_new` / `tinyasr_file_new` (keeping inline English words intact), so hark passes the exact script code straight to TinyASR with zero post-conversion artifacts.

---

## 6. Text Insertion, Clipboard & Privacy

### 6.1 Insertion Pipeline (`TextInsertionService`)

When `Finalizing` produces non-empty text:
1. **Store in-memory fallback**: Update `AppState.lastTranscript = finalText` (in memory only — never written to disk).
2. **Pre-flight eligibility checks**:
   - Is Accessibility granted (`AXIsProcessTrusted()`)? If **no** → fallback to clipboard.
   - Is Secure Event Input active (`IsSecureEventInputEnabled()`) or is the focused accessibility element an `AXSecureTextField`? If **yes** → **skip auto-pasting** and fallback to clipboard.
   - Query focused element via `AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute)`: if an element exists and is explicitly non-editable (e.g., desktop/Finder window with no text input and `kAXValueAttribute` not settable and role not in `{AXTextField, AXTextArea, AXComboBox, AXWebArea, AXGroup}`), fallback to clipboard. *(Note: Electron apps, browsers, and terminals frequently report `AXWebArea` or `AXGroup`, so those are treated as paste-eligible rather than falsely rejected.)*
3. **Paste with non-destructive clipboard restore**:
   - Snapshot **all items and all UTI representations** from `NSPasteboard.general` (including transient/concealed markers if present).
   - Clear pasteboard and write `finalText` (`.string`) along with an internal `org.nspasteboard.TransientType` marker so third-party clipboard managers can optionally ignore ephemeral dictation pastes.
   - Record `let writtenChangeCount = pasteboard.changeCount`.
   - Synthesize `Cmd+V` (`kVK_ANSI_V` with `.maskCommand` down + up) via `CGEvent(keyboardEventSource:virtualKey:keyDown:)` posted at `.cghidEventTap`.
   - Schedule clipboard restoration after **~200 ms**: only restore the saved snapshot if `pasteboard.changeCount == writtenChangeCount` (preventing race conditions if the user manually copied something else in the meantime).
4. **Clipboard fallback**:
   - Write `finalText` to `NSPasteboard.general` (without transient marker and without restoring), and instruct the HUD to show a compact **"Copied"** confirmation pill for ~1.2 s before fading out.

### 6.2 Privacy Guarantees
- **Zero disk persistence**: No SQLite, JSON, CoreData, or log file ever stores recognized text or audio buffers.
- **No crash/diagnostic text leaks**: OSLog calls redact all transcript strings (`\(text, privacy: .private)` or log character count only).
- **Single-item ephemeral memory**: Only `lastTranscript: String?` exists in RAM for the menu bar's **Copy Last** command and is wiped automatically when hark quits.

---

## 7. User Interface & macOS 26 Liquid Glass Design

### 7.1 Floating Live-Preview HUD (`FloatingHUDController`)
- **Window class**: Custom `NSPanel` subclass with:
  - Style mask: `[.borderless, .nonactivatingPanel]` (never steals keyboard focus or dismisses popovers in the target app).
  - `level = .floating` (or `.statusBar` if needed above full-screen overlays), `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]`.
  - `isOpaque = false`, `backgroundColor = .clear`, hosting a SwiftUI view styled with **macOS 26 Liquid Glass** (`glassEffect(.regular, in: .rect(cornerRadius: 16))` / system glass material).
- **Positioning**:
  1. Primary: Query focused `AXUIElement` → `kAXSelectedTextRangeAttribute` → `AXBoundsForRange` (converting Quartz top-left coordinates to AppKit bottom-left screen coordinates), placing the pill slightly above (or below if near the top menu bar) the active text caret.
  2. Fallback (Electron/terminal/apps without caret bounds): Anchor horizontally centered near the **bottom edge of the active window** (`kAXFocusedWindowAttribute` → position + size), or bottom-center of the active screen if unavailable.
  3. Always clamp the panel frame within the visible frame of the containing `NSScreen` with a `12 pt` margin. Position is locked when recording starts (with gentle vertical resize upward/downward as lines grow) so the pill doesn't jitter while speaking.
- **Content & Controls**:
  - Max width `~420 pt`, auto-scrolling vertical text area showing up to **3 lines** of live streaming preview (latest words always visible at bottom).
  - Compact left/top status strip: subtle animated **audio level indicator** driven by RMS, plus tiny mode cue (`PTT` / `Hands-free` or active language badge like `中` / `EN`).
  - Hover affordances: revealing subtle **Stop** (in hands-free mode) and **Cancel (`✕`)** icon buttons on pointer hover without stealing focus.
  - States: Listening → Finalizing (brief spinner/shimmer) → Clean dismiss / `"Copied"` toast / brief Error notice.

### 7.2 Menu Bar (`NSStatusItem` / SwiftUI `MenuBarExtra`)
Static monochrome SF Symbol template icon (no animation). Clicking opens a clean menu:
- **Start Dictation** / **Stop Dictation** (also serves as degraded trigger when Accessibility isn't granted)
- **Copy Last Transcript** (disabled when `lastTranscript == nil`; shows truncated preview tooltip or submenu label)
- Divider
- **Language** submenu: `Auto (tinylid)` + installed languages (`Chinese`, `English`, …)
- **Settings…** (`⌘,`)
- **Permissions…** (shown only if Microphone or Accessibility is missing)
- Divider
- **Quit hark** (`⌘Q`)

### 7.3 Settings Window (SwiftUI `Settings` scene)
Clean 3-tab macOS 26 Settings window:
1. **General**:
   - **Hotkey Recorder**: Interactive capture field supporting both modifier-only keys (e.g., Right Option, Left Command, Fn) and standard key combos, plus a "Reset to Right Option" button and clear explanation of Hold (PTT) vs Double-tap (Hands-free).
   - **Microphone Input**: Picker listing `System Default` + all currently connected CoreAudio input devices.
2. **Language**:
   - Default language mode (`Auto (tinylid)` vs fixed language).
   - **Chinese Script**: `Simplified (简体中文)` / `Traditional (繁體中文)`.
3. **Models**:
   - Lists bundled packs (marked `Bundled`, non-removable) and downloadable `TelegramMessenger/TinyASR` packs from `models-manifest.json` with size, covered languages, download progress bar, SHA-256 verification status, and delete button for user-downloaded packs.

### 7.4 First-Run Onboarding Window
Shown once on initial launch (re-openable if permissions are later revoked):
1. **Microphone Access**: Requests `AVCaptureDevice.requestAccess(for: .audio)` with live status badge.
2. **Accessibility Access**: Explains why Accessibility is needed (global Right Option hotkey, caret positioning, auto-paste), opens System Settings → Privacy & Security → Accessibility via `AXIsProcessTrustedWithOptions`, and polls trust status automatically every 1 s while the window is open. Allows continuing in **degraded mode** (menu-bar Start + clipboard copy) if skipped.
3. **Quick Hotkey Test**: Embedded text box where the user can immediately hold Right Option (or double-tap) to verify live preview and insertion end-to-end.

---

## 8. Repository Layout, Build Pipeline & GitHub Actions CI

### 8.1 Planned Directory Structure

```text
hark/
├── .github/
│   └── workflows/
│       └── build.yml                 # macos-26 arm64 CI: build TinyASR, fetch models, test, package
├── .gitignore                        # Ignores *.xcodeproj, TinyASR.xcframework, Models/*.gz, build/
├── DESIGN.md                         # This specification
├── LICENSE                           # BSD 3-Clause
├── README.md                         # Overview, CI download, xattr -cr & TCC install instructions
├── THIRD_PARTY_NOTICES.md            # Apache 2.0 (tinyasr + models) & MIT (Silero VAD) notices
├── project.yml                       # XcodeGen specification (macOS 26, arm64, ad-hoc CI signing)
├── scripts/
│   ├── build-tinyasr.sh              # Builds vendor/tinyasr (c-api) -> TinyASR.xcframework
│   └── fetch-models.sh               # Downloads & SHA-256 verifies bundled models from Hugging Face
├── vendor/
│   └── tinyasr/                      # Pinned git submodule (dkaraush/tinyasr)
├── Packages/
│   └── TinyASRKit/
│       ├── Package.swift             # Local Swift Package wrapping TinyASR.xcframework
│       ├── Sources/
│       │   ├── CTinyASR/             # module.modulemap + headers
│       │   └── TinyASRKit/           # Safe Swift wrapper (TinyASREngine, TinyLID, TinyPar, LRU)
│       └── Tests/
│           └── TinyASRKitTests/      # C-API smoke & LRU cache unit tests
├── Sources/
│   └── Hark/
│       ├── App/                      # HarkApp, AppDelegate, AppState, PermissionsManager
│       ├── Audio/                    # AudioCaptureService, AudioDeviceManager, PCMBuffer
│       ├── Core/                     # DictationCoordinator, LanguageCoordinator, ScriptConverter
│       ├── Hotkey/                   # HotkeyMonitor (CGEventTap), HotkeyStateMachine, HotkeyBinding
│       ├── Insertion/                # TextInsertionService, PasteboardSnapshot, AccessibilityHelper
│       ├── Models/                   # ModelManager, ModelManifest, ModelDownloader
│       ├── UI/
│       │   ├── HUD/                  # FloatingHUDController, FloatingHUDView, CaretPositioner
│       │   ├── MenuBar/              # MenuBarController / MenuBarView
│       │   ├── Settings/             # SettingsView, GeneralTab, LanguageTab, ModelsTab, HotkeyRecorder
│       │   └── Onboarding/           # OnboardingView
│       └── Resources/
│           ├── Info.plist            # LSUIElement=true, NSMicrophoneUsageDescription
│           ├── models-manifest.json  # Static catalog with HF URLs & SHA-256 checksums
│           └── Models/               # Populated by scripts/fetch-models.sh (gitignored)
└── Tests/
    └── HarkTests/                    # Pure-Swift unit tests (Hotkey, Coordinator, Insertion, HUD math)
```

### 8.2 Build & GitHub Actions Pipeline (`macos-26`)

Because development occurs on Debian Linux without a local Swift/Xcode toolchain, **GitHub Actions on `macos-26` (Apple Silicon `arm64`, free on public repositories)** is the authoritative build and test environment.

#### `.github/workflows/build.yml` Pipeline
- **Triggers**: `push` to `main`, `pull_request`, manual `workflow_dispatch`, and git tags matching `v*`.
- **Runner**: `runs-on: macos-26` (native Apple Silicon `arm64`, Xcode 26 SDK).
- **Steps**:
  1. `actions/checkout@v4` with `submodules: recursive`.
  2. Cache Cargo registry & `vendor/tinyasr/target` (keyed on `vendor/tinyasr` submodule SHA + `Cargo.lock`).
  3. Cache Hugging Face models (`build/models-cache`, keyed on `hashFiles('Sources/Hark/Resources/models-manifest.json')`).
  4. Install `xcodegen` via Homebrew (`brew install xcodegen`); ensure Rust `aarch64-apple-darwin` toolchain is active.
  5. Run `./scripts/build-tinyasr.sh` → compiles `libtinyasr.a` (`--release --features c-api`) and generates `Packages/TinyASRKit/TinyASR.xcframework`.
  6. Run `./scripts/fetch-models.sh` → downloads/copies & SHA-256 verifies the 4 bundled model files into `Sources/Hark/Resources/Models/`.
  7. Run `xcodegen generate` → produces `hark.xcodeproj`.
  8. Run `xcodebuild test -project hark.xcodeproj -scheme hark -destination 'platform=macOS,arch=arm64'` → executes all unit tests and TinyASR FFI smoke tests.
  9. Run `xcodebuild build -project hark.xcodeproj -scheme hark -configuration Release -destination 'platform=macOS,arch=arm64' CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=""`.
  10. Package `hark.app` with `ditto -c -k --sequesterRsrc --keepParent build/Release/hark.app hark-macos-arm64.zip` (preserving bundle permissions and symlinks).
  11. Upload `hark-macos-arm64.zip` as a Workflow Artifact on every run; on `v*` tags, publish a GitHub Release attaching `hark-macos-arm64.zip` and SHA-256 checksums.

#### Local Mac Installation Notes (Ad-Hoc CI Artifacts)
- **Gatekeeper Quarantine**: Artifacts downloaded via browser from GitHub Actions receive `com.apple.quarantine`. Before first launch, remove quarantine:
  ```bash
  xattr -cr /Applications/hark.app
  ```
- **TCC Accessibility Identity**: Because ad-hoc signing hashes the binary on each CI build, macOS may require re-toggling hark under **System Settings → Privacy & Security → Accessibility** after updating to a new build. Users who want persistent TCC trust across updates can optionally re-sign locally with a persistent self-signed Keychain certificate (`codesign --force --deep --sign "My Local Cert" /Applications/hark.app`).

### 8.3 License & Third-Party Attribution
- **hark** is licensed under **BSD 3-Clause** (`LICENSE`).
- **`dkaraush/tinyasr`** (runtime + `.tzf.gz` / `tinylid` / `tinypar` models) is licensed under **Apache License 2.0**.
- **Silero VAD** (embedded in `tinyasr`) is licensed under the **MIT License**.
- Both licenses are compatible with BSD 3-Clause. `THIRD_PARTY_NOTICES.md` is maintained in the repository root and copied into `hark.app/Contents/Resources/` at build time.

---

## 9. Verification & Testing Plan

### Automated CI Verification (Headless on `macos-26` Runner)
1. **HotkeyStateMachineTests**: Push-to-talk hold threshold (`>250ms`), double-tap hands-free toggle (`<=300ms`), single-tap expiry, chord suppression (`⌥+key` cancellation), and `Esc` cancellation.
2. **DictationCoordinatorTests**: State transition invariants, 5-minute soft-cap auto-finalization, cancellation during recording & finalizing, and empty/silence-only dismissal.
3. **LanguageCoordinator & LRUCacheTests**: 2-pack LRU eviction order, `tinylid` filtering restricted strictly to installed packs, confidence threshold gating, buffer replay on mid-utterance pack switch, and Simplified/Traditional Chinese conversion.
4. **HUDPositionerTests**: Quartz-to-AppKit coordinate conversion, top-edge flip behavior, active-window fallback math, and multi-display screen-bounds clamping.
5. **PasteboardSnapshotTests**: Multi-representation save/restore round-trip and `changeCount` guard preventing clobbering newer clipboard items.
6. **TinyASRKit Smoke Tests**: Load real bundled `en-es-it-pt.tzf.gz`, `zh.tzf.gz`, `tinylid.bin.gz`, and `tinypar.tpar.gz` in CI, feed a short deterministic audio fixture, and verify non-crashing streaming + second-pass + LID lifecycle and clean C memory teardown.

### Manual macOS 26 Verification Checklist
- [ ] Cold launch onboarding: Microphone grant, Accessibility grant + live polling, degraded clipboard-only mode when Accessibility is skipped.
- [ ] Caret-anchored Liquid Glass HUD positioning across native apps (Notes, Xcode, Safari), Electron apps (VS Code, Slack), and terminals (Ghostty / Terminal.app).
- [ ] Bilingual Chinese ↔ English dictation in `Auto (tinylid)` mode, verifying instant switch latency and Simplified vs Traditional Chinese toggle.
- [ ] Clipboard preservation: Copy an image or rich text, dictate into an editor, confirm previous clipboard item is restored intact after ~200 ms.
- [ ] Secure field safety: Focus a password field (`AXSecureTextField` / `sudo` terminal prompt), dictate, confirm no paste occurs and HUD displays `"Copied"`.
- [ ] Bluetooth AirPods test: Play music, verify audio stays high-quality A2DP while hark is idle, switches cleanly during dictation, and returns to A2DP immediately on stop.
- [ ] Models manager: Download an additional pack from Hugging Face, verify SHA-256 check, switch to it, and delete it cleanly.
