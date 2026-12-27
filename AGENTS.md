# AGENTS.md

This file provides guidance to Codex (Codex.ai/code) when working with code in this repository.

## Build Commands

```bash
# Debug build (CLI)
xcodebuild -project App/ttaccessible.xcodeproj -scheme ttaccessible -configuration Debug build

# Run the unit-test suite (ttaccessibleTests target)
xcodebuild test -project App/ttaccessible.xcodeproj -scheme ttaccessible -destination 'platform=macOS'

# Launch built app (Debug)
open ~/Library/Developer/Xcode/DerivedData/ttaccessible-*/Build/Products/Debug/ttaccessible.app

# Release build + zip artifact (staged for Sparkle appcast)
./build.sh

# Release + Developer ID sign + notarize + staple
./build.sh --notarize

# Same as --notarize, plus push a draft GitHub release
./build.sh --release

# Beta-channel release: appcast item tagged <sparkle:channel>beta</sparkle:channel>
# (only delivered to users who enabled "Include beta versions") + GitHub prerelease
./build.sh --release --beta

# Regenerate the Apple Help Book after editing Help/Source/**.md
./scripts/build-help-book.sh <marketing-version> <build-number>
./scripts/build-help-book.sh --dev     # timestamp version, defeats the helpd cache

# Fetch the embedded Python, yt-dlp and CA bundle into Vendor/Python/ (git-ignored; the app links it)
./scripts/download-python.sh
```

`build.sh` re-signs the Xcode-built .app with the `Developer ID Application` cert (the project itself still builds with Apple Development for convenience). Requires the notarytool keychain profile `ttaccessible-notary` to be stored (see notarization setup memory).

The development team comes from `App/Signing.xcconfig`, the base configuration of the project's Debug and Release. To sign with your own Apple Development certificate, put `DEVELOPMENT_TEAM = YOURTEAMID` in `App/Signing.local.xcconfig` (git-ignored, included by `Signing.xcconfig`), never in `project.pbxproj`. No target sets a team: a target-level setting would win over the xcconfig.

An XCTest unit-test target (`ttaccessibleTests`, file-system synchronized group) covers
mostly pure/deterministic logic, for example the gain dB↔% and user-volume↔% curves,
`clampGainDB`, Codable migrations of preference structs, the stream-source selection
(`DeviceStreamCaptureSpec`, `StreamSourceCatalog`) and `StreamMixer`. Run via the
`xcodebuild test` command above.

The tests do not drive the running UI: AppKit is touched only to build one control and read
what it reports (`PressActionTextFieldTests`, `AudioGainControlViewTests`,
`MicrophoneMenuKeyTests`, `MixerOverlayAccessibilityTests`). `HotkeyMenuOwnershipTests` and
`MicrophoneMenuKeyTests` read the Mac's current keyboard layout (`KeyCodeResolver`) and build
their chords from it, so they hold on any layout. `DeviceStreamSourceTests` is a live check: it
opens a real input device and runs the SDK's media probe on the loopback stream, and skips when no
input opens. `ProcessTapUpdateTests` creates a real private process tap in the test host (macOS
14.2+), and is off unless `TEST_RUNNER_TTAC_LIVE_TAP_TEST=1`: writing a tap's description makes
coreaudiod wait on the audio-capture permission, so an unanswered prompt silences the whole Mac.
`EmbeddedPythonTests` and `YtDlpUpdaterTests` are live too: they start the embedded Python inside
the test host and need the network (a YouTube page; yt-dlp's latest release, downloaded into a
temporary folder).
Verify the UI, the audio path and the SDK in a real session by building and running the app.

## Language

The user speaks French. Respond in French when communicating. Code, comments, and commit messages stay in English.

## Architecture

**macOS AppKit app** with SwiftUI preference panes. Built for accessibility (VoiceOver). Localized in English, French, Turkish and Russian.

### TeamTalk SDK

The app wraps the TeamTalk 5 C library (`Vendor/TeamTalk/libTeamTalk5.dylib`) via a bridging header. The SDK instance is a raw `UnsafeMutableRawPointer` managed by `TeamTalkConnectionController`. All SDK calls (`TT_*` functions) must happen on the serial dispatch queue `com.math65.ttaccessible.teamtalk`.

**PortAudio probe patch (mandatory, applied at build time)**: The vendored dylib is binary-patched by `scripts/patch-sdk-portaudio.py` so PortAudio's `IsFormatSupported()` returns immediately — this removes the ~13 s startup device probe (`TT_InitTeamTalkPoll` opening/closing a CoreAudio stream per device × per standard rate). Safe because the app only ever uses the TeamTalk virtual device, never a real PortAudio device. The patcher is symbol-driven, idempotent, and fail-loud (aborts if the prologue isn't a known-good unpatched or already-patched byte sequence). It runs in TWO places: (1) `scripts/download-sdk.sh` after a fresh download, and (2) a **`Patch TeamTalk SDK (PortAudio probe)`** run-script build phase (first in the app target, before Sources/Embed — PR #27) so no build can ship an unpatched dylib regardless of how the gitignored dylib landed on the machine. **beta.9 and earlier shipped an unpatched dylib** because the patch was only coupled to a fresh download; the build phase is the permanent fix (first shipped in beta.10). If a future SDK bump changes the `_IsFormatSupported` prologue, the patcher aborts the build — update `ORIGINAL_PROLOGUES` in the script after verifying the new bytes by hand.

**File-transfer buffer patch (same mechanism, same two places)**: `scripts/patch-sdk-filetransfer.py` turns both `teamtalk::FileNode::OnOpened` variants (plain TCP and TLS) into a bare `ret`. They only pin the file-transfer socket's `SO_SNDBUF`/`SO_RCVBUF` to 64 KiB, which disables macOS's TCP autotuning and capped every upload and download at 64 KiB per round trip (~500 kB/s to a server 130 ms away; the server throttles nothing). Measured with the SDK's exact socket options: 642 kB/s pinned vs 20 MB/s autotuned at 100 ms RTT. The patcher checks the prologue and the `0x10000` size load before writing, and aborts on anything else.

**Documented exceptions to the serial-queue rule** (both rely on the SDK's per-instance internal locking, validated in the field — not a violation):
- **Prewarm** (`+Connection`): a new instance is created on a background queue (`TT_InitTeamTalkPoll`) to hide the sound-system probe latency.
- **`AudioBlockPump`** (PR #26, beta.9): per-user voice/media audio blocks are drained via `TT_AcquireUserAudioBlock` / `TT_ReleaseUserAudioBlock` on the pump's own 10 ms user-interactive timer queue, NOT the message loop. Rationale: acquiring blocks inside the 20 ms message-loop drain shared the serial queue with channel-tree publish/history/state work, so one slow tick in a crowded channel starved every mix source at once (choppy for everyone, zero ring underflows). The muxed AEC-reference stream (pre-14.2 fallback) stays on the message loop. `stop()` is synchronous (`queue.sync`) so no acquire is in flight when the instance is torn down.

**Quitting closes the instance** (`shutDownForTermination`, `+Connection`): a disconnect keeps the instance warm in `reusableInstance`, but at quit it has to go through `TT_CloseTeamTalk`, which joins its reactor thread. Left open, the SDK's static destructors delete it inside `exit()` after ACE's logging is gone and without that join, and the thread can crash.

**Critical**: The app does NOT use `TT_InitSoundInputDevice` / `TT_EnableVoiceTransmission` for microphone capture because the SDK's direct audio path causes audio saturation/crackling. Instead, it uses a dual-path capture engine (`AdvancedMicrophoneAudioEngine`) that captures audio, applies input gain, converts to Int16 PCM, and injects chunks via `TT_InsertAudioBlock` into the TeamTalk virtual sound device (`TT_SOUNDDEVICE_ID_TEAMTALK_VIRTUAL`).

### Core Components

- **`TeamTalkConnectionController`** — Central orchestrator split across 11 extension files (`+Connection`, `+Audio`, `+Messaging`, `+ChannelManagement`, `+Administration`, `+SessionSnapshot`, `+SessionHistory`, `+SessionGuard`, `+Identity`, `+MediaStreaming`, `+Video`). Manages SDK lifecycle, event polling, session state, media file streaming, and stale-session healing during auto-reconnect. `+SessionGuard` surfaces a clean disconnect when the UI still shows a connected server but the SDK instance is gone (e.g. mid auto-reconnect). `+MediaStreaming` / `+Video` wrap `TT_StartStreamingMediaFileToChannel` and media-file probing for audio/video playback into channels.
- **`AppDelegate`** — Implements `TeamTalkConnectionControllerDelegate`. Owns the connection controller and window lifecycle. Handles global audio device change events.
- **`ConnectedServerViewController`** — Main UI (AppKit): the channel tree in a sidebar, and the output / input / sound effects / media level sliders (`AudioGainControlView`), the mixer, chat and history in the content pane (`ConnectedServerSplitView`, which VoiceOver does not see: the window still reads as one flat list, as it did before the split). Split across 7 extension files (`+ChannelActions`, `+UserActions`, `+Announcements`, `+Mixer`, `+OutlineDataSource`, `+OutlineDelegate`, `+TableViewDataDelegate`).
- **`AppPreferencesStore`** — `ObservableObject` wrapping `AppPreferences` (Codable struct in UserDefaults with 150ms debounced persistence). Mutate via `mutate { $0.property = value }`.
- **`AdvancedMicrophoneAudioEngine`** — Dual-path audio capture engine. Uses AVAudioEngine for the system default input device, and a standalone AUHAL AudioUnit for non-default devices (virtual devices, loopback, etc.). Delivers `AdvancedMicrophoneAudioChunk` via callback.

### Audio Pipeline

The audio pipeline with optional echo cancellation:
```
Microphone → [AVAudioEngine OR standalone AUHAL] → Float32 PCM → interleave → gain → ceiling limiter (when on) → Int16 PCM → [WebRTC AEC3] → TT_InsertAudioBlock → TeamTalk SDK
                                                                                                        ↑
                                                                                          TT_MUXED_USERID speaker reference (resampled to capture rate)
```

**Dual capture paths** (since beta 9):
- **System default device** → AVAudioEngine path: `inputNode → mixerNode → sinkNode` with tap on mixer. AVAudioEngine cannot reliably switch to non-default devices (it creates a `CADefaultDeviceAggregate` locked to the default device's format).
- **Non-default devices** → Standalone AUHAL path: `AudioComponentInstanceNew(kAudioUnitSubType_HALOutput)` → enable input IO on element 1 → disable output IO on element 0 → set device → set Float32 non-interleaved output format → input callback → `AudioUnitRender`. This gives full control over device selection, sample rate, and channel count without the aggregate device interference.

**AUHAL frame accumulation**: The AUHAL callback delivers small chunks (e.g. 1024 frames at 44100 Hz = ~23ms). These are accumulated in a pre-allocated buffer until ~40ms worth of frames are collected, then processed as a single batch. This ensures clean resampling in the TeamTalk SDK (1764 frames at 44100 Hz → 1920 frames at 48000 Hz = exact integer conversion). Without accumulation, fractional frame counts cause audible crackling.

**AUHAL buffer allocation**: The `AudioBufferList` for the AUHAL render callback must be allocated with `UnsafeMutableRawPointer.allocate(byteCount:)` using the exact size for N channels: `MemoryLayout<AudioBufferList>.size + max(0, N-1) * MemoryLayout<AudioBuffer>.size`. Do NOT use `UnsafeMutablePointer<AudioBufferList>.allocate(capacity: 1)` — this only allocates space for 1 AudioBuffer, and writing to additional buffers corrupts the heap.

**WebRTC AEC3 echo cancellation** (optional, toggle in Preferences > Audio):
- Uses `webrtc-audio-processing` v2.0 (WebRTC M131) from freedesktop.org, compiled as a static library (`Vendor/WebRTC/libwebrtc-audio-processing.a`, 5.4 MB).
- C++ API bridged to Swift via an Objective-C++ wrapper (`WebRTCEchoCanceller.mm` → `WebRTCEchoCanceller.h` → bridging header).
- **Reference signal** (far-end/speakers):
  - **macOS 14.2+ (default)**: `SpeakerTapCapture` (in `App/ttaccessible/Services/`) creates a Core Audio process tap via `AudioHardwareCreateProcessTap` + private aggregate device, capturing the actual mixed system output. This means VoiceOver, system sounds, media apps, and TeamTalk audio are ALL in the reference and can be cancelled. Creating the aggregate device fires `kAudioHardwarePropertyDevices`; `suppressDeviceChangeUntil` (~2 s) prevents a restart loop.
  - **Fallback** (older macOS or tap failure): `TT_EnableAudioBlockEvent(TT_MUXED_USERID)` → `CLIENTEVENT_USER_AUDIOBLOCK` → `feedReference()`. Only contains TeamTalk audio — VoiceOver and system sounds are NOT cancelled in this mode.
  - See `TeamTalkConnectionController+Audio.swift` (`startSpeakerTapForAEC`).
- **Reference signal resampling**: `feedReference()` resamples via linear interpolation when the reference rate (hardware rate from the tap, or codec rate from MUXED fallback — e.g. 48000 Hz for Opus) differs from the AEC operating rate (hardware capture rate, e.g. 44100 Hz).
- Capture signal (near-end/mic) processed via `processCapture()` in 10ms Int16 PCM frames.
- AEC3 handles delay estimation, double-talk detection, and echo suppression internally. With the speaker tap, `set_stream_delay_ms(0)` is called (near-zero delay).
- WebRTC APM noise suppression is enabled (moderate level) — helps AEC convergence.
- `renderAccumulator` is capped to ~2 seconds to prevent unbounded growth from network bursts.
- `processCapture` never allocates on the real-time thread — drops input if pre-allocated buffers are exceeded.
- Diagnostics: every 5 s, `EchoCanceller` logs config rate/channels, reference/capture rates, cumulative frame counts. Check `audio.log` for `AEC diag:` entries.

**`TT_EnableAudioBlockEventEx` does NOT work**: Tried migrating to the Ex variant with `AudioFormat` for SDK-side resampling. Failed because `effectiveSampleRate` returned the codec rate (48000) instead of the hardware rate (44100) at call time. Reverted to `TT_EnableAudioBlockEvent` for the fallback path.

**No custom DSP, no Audio Unit plugins** — gate/expander/limiter and AU chain were removed intentionally. The user preferred a clean passthrough (AEC excepted). One exception: a ceiling `PeakLimiter` right after the input gain, which does nothing below −0.1 dBFS (a fixed 2 ms delay) and only replaces the hard clip of the Int16 conversion when a gain above 0 dB, the user's or a channel's, pushes a peak past full scale. It is off by default (`microphoneLimiterEnabled`, a checkbox in Preferences > Audio) and always on in a channel that sets the gain (`microphoneLimiterIsOn`).

**App audio capture** — an application's audio, VoiceOver's, or the whole Mac's can be streamed into the channel: CoreAudio process taps (`ProcessTapCaptureBackend`, macOS 14.2+) or ScreenCaptureKit audio (`SCKAudioCaptureBackend`, macOS 13.0–14.1), feeding the ring in `AudioDeviceStreamSource`. Any mix of input devices plus the chosen applications (or the whole Mac) streams together as `DeviceStreamCaptureSpec.combined`: `MixingCaptureBackend` runs each part's backend into a ring of its own and mixes them on a 10 ms wall-clock beat, and `StreamMixer` follows each source's clock by nudging its rate (at most 0.5 %) rather than dropping or padding audio. A look-ahead `PeakLimiter` (2 ms, −0.1 dBFS) keeps the sum under full scale instead of hard-clipping it; below the ceiling it is only a delay. Sources are picked in `MediaStreamSourceViewController`, a searchable checkbox outline (Recently used, Devices, Applications; list logic in `StreamSourceCatalog`). macOS 12 can stream input devices only.

A device with more than two input channels opens in that list: `DeviceStreamCaptureSpec.channelChoices` gives one line per odd-even pair and per channel (`.deviceChannels`, each with its own token and its own capture). The device's line says which device and its channels say what of it (`devicesToStream`): with none checked it streams its first two.

### Audio Playback

Remote audio does not use the SDK's pre-mixed stream. `AudioBlockPump` drains each user's decoded blocks and `OutputAudioRenderEngine` mixes them itself on a CoreAudio render callback — which is what makes per-user volume, stereo placement, mute and solo possible (the Channel Mixer, Cmd+5). Each source gets a jitter buffer picked by `OutputSourceBufferProfile`:

| Profile | Used for | Prime | Catch-up ceiling |
|---|---|---|---|
| `lowLatency` | hear myself | 10 ms | 80 ms |
| `network` | remote voice | 25 ms | 120 ms |
| `localMedia` | our own media stream | 250 ms | 700 ms |

The `localMedia` numbers and why 90 ms was not enough are explained where they are set. Voice and media sources sit on separate buses; the media bus has its own gain (`mediaGainDB`), so every media stream can be turned down at once without touching a voice.

### Audio Device Hot-Plug

- `AudioDeviceChangeMonitor` listens to CoreAudio property changes (`kAudioHardwarePropertyDevices`, `kAudioHardwarePropertyDefaultInputDevice`, `kAudioHardwarePropertyDefaultOutputDevice`) and posts `audioDevicesDidChange` on the main thread.
- **AppDelegate** observes this notification and hands it to `TeamTalkConnectionController.handleDebouncedAudioHardwareChange` (500 ms debounce). `processAudioHardwareChangeLocked` compares an `AudioRoutingSnapshot` taken before and after (UIDs and CoreAudio object IDs of the devices in use, and whether the chosen output is plugged in, all read from CoreAudio) and `audioRouteReaction` decides:
  - **the input moved** (the open mic's device under a new object ID, a new system default input while it is used, the chosen input gone, or back while `microphoneAwaitingInputDevice` waits for it, or a sample-rate change) → `restartSoundSystem()`: stops the mic engine, closes the virtual input, calls `TT_RestartSoundSystem()` (forces PortAudio to re-enumerate; without it `TT_GetSoundDevices()` returns stale entries), re-opens the output, and restarts the mic as it was;
  - **only the output moved** → `reinitializeAudioDevicesLocked(reinitInput: false)` rebinds the render engine, as choosing an output in Preferences does, and the mic keeps running (the AEC speaker tap is rebuilt when the system default output changed); an output that isn't open gets the full restart instead;
  - **nothing that matters** (Continuity devices appearing, our own aggregates) → nothing.
- Changes arriving during a suppression window (after a restart, or our own tap aggregates) are re-checked when it ends rather than dropped; the comparison is of state, so our own churn compares equal.
- **AudioPreferencesStore** also observes the notification (with 500ms debounce) to refresh the UI device list.
- `restartSoundSystem()` has an `isRestartingSoundSystem` guard to prevent re-entrant calls from both handlers.

### Audio Pipeline Gotchas

**AVAudioEngine cannot select non-default devices**: Calling `AudioUnitSetProperty(kAudioOutputUnitProperty_CurrentDevice)` on AVAudioEngine's inputNode AUHAL is silently ignored. The engine always creates a `CADefaultDeviceAggregate` locked to the system default device's format. This is why the standalone AUHAL path exists for non-default devices.

**System default device**: Calling `AudioUnitSetProperty(kAudioOutputUnitProperty_CurrentDevice)` on the already-active system default device corrupts AVAudioEngine's internal state — the tap silently receives no buffers. Always skip this call when the target device matches the system default.

**AVAudioSinkNode required**: `installTap` alone on `inputNode` does not fire callbacks — the input node must be connected through the audio graph. An `AVAudioSinkNode` (no-op consumer) is attached and connected via a `AVAudioMixerNode` to `inputNode` to keep the graph active without claiming the output device (which TeamTalk SDK uses).

**Multi-channel USB devices**: Multi-stream USB interfaces (e.g. Komplete Audio 6 MK2) only expose the first stream's channels by default via `inputNode.outputFormat(forBus: 0)`. The AUHAL audio unit must be configured to aggregate all streams by setting `kAudioUnitProperty_StreamFormat` on output scope element 1 with the full channel count from `InputAudioDeviceResolver`.

**Sample rate mismatch**: The hardware sample rate (from `inputNode.outputFormat` or AUHAL's `kAudioUnitScope_Input` element 1) may differ from `InputAudioDeviceInfo.nominalSampleRate` (from `kAudioDevicePropertyNominalSampleRate`). The capture engine overrides `targetFormat.sampleRate` to match the actual hardware rate. Any downstream consumer (e.g. `AdvancedMicrophonePreviewController`) must read the effective rate from the capture engine after start, not from the nominal device info.

**Apple AEC/VPIO removed**: The `AppleVoiceChatAudioEngine` (Voice Processing IO for echo cancellation) was removed entirely — it didn't work well. All microphone capture now goes through `AdvancedMicrophoneAudioEngine` exclusively.

### Audio Latency Profile (measured)

The app-side audio pipeline adds **< 0.3 ms** from gain application to `TT_InsertAudioBlock`. The dominant capture latency is the tap/accumulation buffer size (~40 ms), capped by `min(txIntervalMSec, 40)`. The AUHAL path accumulates ~40ms of frames before processing. The SDK internal queue adds 0-80 ms before encoding. Any perceived latency beyond that comes from the Opus codec, network, or server-side processing — not from the app pipeline.

### User Volume Curve

User volume uses a **geometric (perceptually-uniform / dB-linear) curve** anchored on the SDK volume constants:
- 0% → silence (`SOUND_VOLUME_MIN`), 50% → `SOUND_VOLUME_DEFAULT` (unity), 100% → `SOUND_VOLUME_MAX`
- `volume = DEFAULT * (MAX/DEFAULT)^((pct-50)/50)`; inverse uses `log`. Each percent is a constant ~0.6 dB step, so the slider sounds even across its range.
- Was piecewise-linear (changed in PR #22, 1.7.0-beta.7): a plain linear-gain map made the top half brutal — at `SOUND_VOLUME_MAX`=32000 (32×), 50→51% jumped ~+4 dB while 99→100% barely moved.
- Percent and volume are both clamped to range, then rounded
- Slider range: 0–100 (matching Qt client)
- Functions: `TeamTalkConnectionController.userVolumeFromPercent()` / `percentFromUserVolume()` (in `+Audio`, `nonisolated static`)
- User volumes are persisted per-username in `UserVolumeStore` (UserDefaults) and restored on user join. A guest (anonymous login, no username) is keyed by nickname instead, marked with U+001E so it can't meet an account's entry (`UserVolumeStore.memoryName`, `ConnectedServerUser.volumeMemoryName`); before, guests' levels were never saved.

### CPU Performance

The audio pipeline in Release mode uses **< 0.2% CPU**. Debug builds are ~75x slower due to Swift runtime overhead (bounds checks, generic metadata resolution) — always profile with Release builds.

**Auto-away check** (`currentIdleSecondsLocked()`) reads `CGEventSource.secondsSinceLastEventType` for key and mouse-button presses (see Auto-Away and VoiceOver). The message loop asks every 5 seconds, and every 0.5 seconds while auto-away is active, so coming back is noticed at once — not on every polling tick.

**Profiling**: Use `sample <PID> <seconds> -file /tmp/output.txt` to capture CPU profiles.

### Auto-Away and VoiceOver

Auto-away activates when the HID idle time — `CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType:)` — reaches the threshold (configurable, default 3 minutes). Deactivation only triggers when it drops below 10 seconds, meaning real physical input (keyboard/mouse/trackpad) just happened. This fixed threshold prevents false deactivation caused by VoiceOver announcements or braille display updates briefly resetting the idle time when auto-away activates.

### Threading Model

- `TeamTalkConnectionController` uses a serial `DispatchQueue` for all SDK operations. Public methods dispatch to this queue internally.
- `@MainActor` is used for delegate callbacks and UI-facing properties.
- **AVAudioEngine tap callback** runs on AVAudioEngine's internal thread — no heap allocations, no locks beyond the state snapshot pattern.
- **AUHAL input callback** runs on CoreAudio's real-time IO thread — all buffers pre-allocated, single `stateLock` acquisition for state snapshot, accumulation into pre-allocated buffer, zero heap allocation.
- Audio chunks are dispatched from the capture thread to the TeamTalk queue via a single `queue.async` hop. This is the only thread transition in the capture path.
- `EchoCanceller.feedReference()` runs on the TeamTalk queue; `processCapture()` runs on the capture thread. They use separate buffers (renderAccumulator vs captureAccumulator). WebRTC APM handles its own internal synchronization.

### AudioLogger

`AudioLogger` writes diagnostic logs to `Library/Logs/TTAccessible/audio.log` inside the sandbox container — on disk, `~/Library/Containers/com.math65.ttaccessible/Data/Library/Logs/TTAccessible/audio.log`. The same path under `~/Library/Logs` is only ever written by an unsandboxed build, so a file there is stale. Non-default profiles write `audio-<slug>.log` alongside it. Thread-safe: captures `Date()` on calling thread, formats timestamp and writes to file on a serial dispatch queue. No `DateFormatter` used (not thread-safe) — uses `Calendar.dateComponents` instead. Log file is cleared on each app launch. Useful for debugging audio device issues, hot-plug, and engine start/stop.

### Extension File Convention

Large classes are split into `ClassName+Responsibility.swift` files. Swift does not allow `private` access across files — shared members use `internal` (no access modifier keyword).

### Localization

```swift
L10n.text("key")              // NSLocalizedString wrapper
L10n.format("key", arg1, ...) // String(format:) wrapper
```

String files: `App/ttaccessible/{en,fr,tr,ru}.lproj/Localizable.strings` — all four carry the same keys.

**Every new key goes into every catalogue in the same change.** There is no per-key fallback to English: a key missing from the active language is shown, and read by VoiceOver, as the raw key, whether the language comes from the system or from Preferences > General > Language (`L10n.configure` points a `Bundle` at that one `.lproj`).

Glossaries and the translation workflow live in `Localization/` (one file per language, outside `App/ttaccessible` so they are not bundled). Drafts follow the glossary; each language's reviewer reads them before merge, as a flat list (key, English, draft), never a `.strings` diff. Russian is reviewed by Georgy Aliabyev.

### Help Book (user guide)

The Help menu (`⌘?`) opens an **Apple Help Book** shown in the system help viewer — `Tips.app` on
macOS 26, bundle id `com.apple.helpviewer`; never hard-code a path to the old `Help Viewer.app`.

- **Sources**: Markdown in `Help/Source/{en,fr}/`, one file per topic, with a YAML front matter
  (`title`, `description`, `keywords`, `anchor`). Both languages must expose the **same file names**
  — the script fails otherwise, because the cross-language links depend on it.
  French is written natively in **vouvoiement**, never translated from the English page.
- **Generated bundle**: `Help/ttaccessible.help` is **committed**, so building the app never requires
  pandoc. Regenerate with `./scripts/build-help-book.sh <version> <build>` after editing the sources.
  The script renders with pandoc, indexes each `.lproj` with `hiutil -I corespotlight -Caf … -a`
  plus the legacy LSM index, and then checks that no internal link is dead and that every `anchor:`
  from the front matter really landed in the search index.
- **Xcode**: the bundle is referenced explicitly in the pbxproj as a folder reference
  (`explicitFileType = folder`, never `wrapper.cfbundle`) inside the *Recovered References* group, and
  copied by the app target's `Resources` phase — same pattern as `Vendor/`. It sits outside the
  file-system synchronized group so its `.lproj` structure is not flattened. **Never add a
  `_CodeSignature` inside the `.help`**: `build.sh` seals it as an ordinary resource.
- **Code**: `Services/HelpBook.swift` — a single `HelpBook.open()` that shows the book's home page.
  There is deliberately **no contextual help**: ⌘? always opens the table of contents, whatever
  window is in front. `ttaccessibleApp.swift` uses `CommandGroup(replacing: .help)` so the item
  title follows the app's language preference rather than the system language.
- **Caveat**: the help viewer picks its `.lproj` from the **system** language, which no public API can
  override — a user running the app in French on an English system gets the English guide. Each home
  page therefore carries a link to the other language.
- **helpd cache**: keyed on the help bundle's `CFBundleShortVersionString`, and there are **two**
  caches — `~/Library/Caches/com.apple.helpd/Generated/<id>*<version>` and a full private COPY of
  the book under `~/Library/Group Containers/group.com.apple.helpviewer.content/Library/Caches/`.
  Same version + changed content ⇒ the viewer serves the old pages. Bump the version on every
  content change and use `--dev` while writing.
- **"The selected content is currently unavailable"** — the one failure that costs hours. It means
  the private copy directory named `<app-id>.<book-id>*<version>.help` under
  `~/Library/Group Containers/group.com.apple.helpviewer.content/Library/Caches/` exists but is
  **empty**: an empty leftover shadows the real book and the viewer serves nothing. It happens when
  that copy is deleted (or interrupted) while helpd holds it. Neither `sudo hiutil -P`, nor a fresh
  login, nor bumping the version, nor moving the app to `/Applications` clears it. The fix is to
  delete **the directory itself**, then reopen the help:

  ```bash
  find ~/Library/Group\ Containers/group.com.apple.helpviewer.content/Library/Caches \
       -maxdepth 1 -name '*<your-app-id>*' -exec rm -rf {} +
  ```

  Diagnostic shortcut: a book that displays fine (OnyX, say) has **no** copy there at all, so an
  empty directory bearing your identifier is the smoking gun.

### App Sandbox

The app is sandboxed. File I/O goes to `~/Library/Containers/com.math65.ttaccessible/`.

### Feedback & Announcements (app backend)

The app talks to Mathieu's shared Go backend (`https://mathieumartin.ovh`, repo `~/dev/app-backend`, contract in its `docs/API.md`):

- **`AppBackendClient`** (`Services/`) — URLSession client for `POST /api/feedback/report` (multipart: JSON report + optional `audio.log`), `/api/feedback/contact` (JSON), `/api/announce/check` + `/ack`. Report sections use the backend's ordered-ARRAY form (`{title, type: "kv", rows: [{label, value}]}`) so plain `JSONSerialization` preserves order. Branch on `error_code`, never on the (French) server `message`.
- **`FeedbackWindowController`** (`AppKit/`) — "Contact the Developer" window (Help menu), SwiftUI form hosted in NSWindow. Type "Report a problem" → report endpoint with diagnostic sections (versions, macOS, audio devices/AEC/preset) + optional `audio.log`; other types → contact endpoint. Diagnostic section titles/values are intentionally French (they land in the report email, not the UI).
- **`AnnouncementService`** (`Services/`) — at launch (+2 s), checks for an active announcement (`lang` fr/en from the app UI language), shows it in an NSAlert, then acks. `once` mode is enforced client-side via `appBackendSeenAnnouncementIDs` in UserDefaults. Stable `appBackendInstallID` UUID in UserDefaults (server only stores a hash).
- **Bearer secret** — loaded from `App/ttaccessible/AppBackendSecret.plist` (key `BearerSecret`), which is **git-ignored** (public repo) and auto-bundled into Resources by the synchronized group. Without the file, `AppBackendClient.isConfigured` is false and the Help-menu item is hidden; builds still succeed. Server side: app id `ttaccessible` must be registered in app-backend `config/apps.json` with the matching secret in `/etc/app-backend/env`.
- Rate limit: 5 requests/hour per service per IP — mind it when testing sends.

### WebRTC Audio Processing (Vendor)

`Vendor/WebRTC/` contains the WebRTC AEC3 static library and headers:
- **Source**: `webrtc-audio-processing` v2.0 from [freedesktop.org](https://gitlab.freedesktop.org/pulseaudio/webrtc-audio-processing), based on WebRTC M131.
- **Build**: Meson static build for macOS arm64. Abseil-cpp 20240722 bundled as subproject. Combined into one `.a` via `libtool`.
- **Rebuild**: `brew install meson ninja`, clone v2.0, `meson setup builddir --default-library=static`, `meson compile -C builddir`, combine all `.a` with `libtool -static`, `strip -S`.
- **Headers**: vendored in `Vendor/WebRTC/include/` (WebRTC API + abseil 20240722). Do NOT use homebrew abseil headers (version mismatch).
- **Integration**: `WebRTCEchoCanceller.h` (C API, in `Vendor/WebRTC/`) + `WebRTCEchoCanceller.mm` (ObjC++ impl in `App/ttaccessible/Services/`) + bridging header. Linked with `-lc++`.

**Note**: The TeamTalk SDK also bundles WebRTC audio processing internally, but it only works with `TT_InitSoundDuplexDevices()` (real sound devices in duplex mode). It does NOT work with `TT_InsertAudioBlock` / virtual device. That's why we run our own AEC3 instance.

### Embedded Python and yt-dlp (Vendor)

Stream URL looks web pages up (YouTube and the other sites yt-dlp supports) through yt-dlp, running in a CPython embedded in the app, in-process: no helper executable for the sandbox to launch, nothing for the user to install.
- **Download**: `./scripts/download-python.sh` puts BeeWare's Python-Apple-support build of CPython 3.14 (`Python.xcframework`), a pinned yt-dlp zipapp and certifi's CA bundle in `Vendor/Python/` (git-ignored, like the TeamTalk SDK), each checked against its published SHA-256, and strips the standard library's test suite, IDLE, turtle demos, ensurepip and `config-3.14-darwin` (it only builds extensions, and its `python.o` would fail notarization unsigned). Change a version and its checksum together.
- **Xcode**: `Python.xcframework` is linked and copied by an **`Embed Python`** phase (CodeSignOnCopy); `Vendor/Python/PythonSupport` (`yt-dlp.zip`, `yt-dlp.version`, `cacert.pem`) is a folder reference in *Recovered References*, copied by `Resources` like the Help Book. No run-script phase.
- **`PythonShim.c` / `PythonShim.h`** (`Services/`) — five plain C calls (`ttac_py_start`, `ttac_py_resolve`, `ttac_py_switch_ytdlp`, `ttac_py_ytdlp_version`, `ttac_py_free`), so Swift never includes `Python.h`: only `PythonShim.h` is in the bridging header. The interpreter is isolated (no environment, no user site-packages, no bytecode written into the signed bundle), and the yt-dlp logic is a short Python bootstrap inside the shim. Each call takes the GIL itself. OpenSSL still reads `SSL_CERT_FILE` (the bundled CA list); `EmbeddedPython.prepareEnvironment()` sets it once in `applicationWillFinishLaunching`, before the SDK and audio threads exist, because `setenv` races a `getenv` on another thread.
- **`EmbeddedPython`** (`Services/`) — starts Python on first use, on its own queue, never the main thread; loads the newest downloaded yt-dlp first and the bundled one if that won't import.
- **`YtDlpUpdater`** (`Services/`, an actor) — a minute after launch, at most once a day, and when a page fails to resolve (`checkAfterFailure`: unless any check ran within the hour), asks GitHub for yt-dlp's latest release. A newer `yt-dlp` asset is checked against the release's `SHA2-256SUMS`, kept in `Application Support/ttaccessible/yt-dlp/<version>/` (one copy for every profile) and switched into the running interpreter; one that won't import is forgotten and the previous copy reloaded. Independent of the app-update (Sparkle) preference.
- **Stream URL**: `checkMediaStreamingAllowed` runs first, so a channel that won't have the stream refuses it before the lookup, not after. `AppDelegate.looksLikeWebPage` decides what is looked up — an http(s) address without an audio, video or playlist extension. Anything else goes straight to the SDK as before, and a page yt-dlp can't read is streamed as typed. An address yt-dlp's Generic extractor only hands back (an Icecast mount without an extension, `isPlainStream`) streams under the host's name, as before. "Looking up…" is spoken only if the lookup takes over a second (`resolvingAnnouncementDelay`). yt-dlp updates are verified by SHA-256 from the release's own `SHA2-256SUMS`, as yt-dlp's `-U` does; its `SHA2-256SUMS.sig` is not checked. The recent-URL list keeps the page as typed, never the media link behind it, which expires. yt-dlp's `http_headers` are not passed on (the TeamTalk streamer takes only a URL), so a site whose media needs them may still fail.
- **Release signing**: `build.sh --notarize` also signs the framework's `*.so` extension modules (shipped ad-hoc signed) and walks with `find -depth`, so a framework is signed after its contents. Not yet proven against a real Developer ID notarization.

### Original TeamTalk Reference

The original Qt/C++ TeamTalk client is at `../ttoriginal/Client/qtTeamTalk/`. Key reference files: `mainwindow.cpp` (features), `utilsound.cpp` (audio init, volume curve). The original uses `TT_InitSoundInputDevice` + `TT_EnableVoiceTransmission` (direct SDK path) — we cannot use this due to audio saturation.

### Removed Features

The following features were explicitly removed by the user and should NOT be re-added:

- **Custom DSP processing** — gate, expander, limiter were all removed from the audio engine and from `AdvancedInputAudioPreferences`. The model now only contains `preset` and `echoCancellationEnabled`. Old saved preferences decode without crashing (unknown keys are silently ignored by the Codable decoder).
- **Separate Advanced Microphone Settings window** — `AdvancedMicrophoneSettingsView` and `AdvancedMicrophoneSettingsWindowController` were deleted. All microphone controls (AEC toggle, channel preset picker, audio preview) are now inline in `PreferencesAudioView`.
- **"Advanced processing enabled" toggle** (`isEnabled`) — removed from the model and all UI. Microphone processing (channel preset, AEC) is always active.
- **Audio Unit plugin chain** — was briefly implemented then removed. No AU instantiation, no effect chain.
- **Apple Voice Processing (VPIO)** — removed, didn't work well. Replaced by WebRTC AEC3.
- **Custom NLMS echo canceller** — homemade NLMS adaptive filter was replaced by WebRTC AEC3 (much better quality, no CPU issues in Debug builds).
- **Audio diagnostics logging** — `AudioDiagnosticsLogger` and all `logAudio`/`logDiagnostics` calls removed. Was causing unnecessary CPU usage (per-chunk stats computation). Replaced by `AudioLogger` for file-based diagnostics (lightweight, no per-chunk computation).
- **Performance loggers** — `AppPerformanceLogger` and `PreferencesPerformanceLogger` removed. They used `NSLog` on hot paths (10x/sec in the polling loop), costing more CPU than what they measured.

### Recording

Two recording modes, both managed by the SDK:
- **Muxed** (`TT_StartRecordingMuxedAudioFile`) — all voices in a single file (WAV or OGG)
- **Per-user** (`TT_SetUserMediaStorageDir`) — separate file per user, including local user (`TT_LOCAL_USERID = 0`)
- Mode is a bitmask in preferences: 1=muxed, 2=separate, 3=both
- Recording folder persisted via **security-scoped bookmarks** for sandbox access. Keep `startAccessingSecurityScopedResource()` active for the entire recording duration — do NOT release immediately after start.
- Channel change during muxed recording: stop current file, start new one automatically.
- New users logging in during separate recording get `TT_SetUserMediaStorageDir` called automatically.
- `CLIENTEVENT_USER_RECORD_MEDIAFILE` handled for error/abort detection.
- **Auto-restart on channel join** — `autoRestartRecording` preference (off by default). When enabled, if recording was active (`lastRecordingWasActive`), it auto-restarts when joining a new channel, reconnecting, or relaunching the app. Toggle in Preferences > Recording.

### @Published willSet Gotcha

`@Published` emits via `willSet` — the property still holds the OLD value when subscribers receive the notification. Subscribers must either use the **closure parameter** (the new value) or insert `.receive(on: DispatchQueue.main)` to defer reading until after the assignment completes. Re-reading the source property directly inside the sink returns stale data.

Concrete cases hit:
- **`RecordingPreferencesStore.init()`** — Picker/Toggle didn't update in real-time until the subscriber switched to the closure parameter.
- **`SavedServersWindowController.observeMenuState()`** — toolbar was always one state behind (showed connected-mode items right after disconnect, and vice versa) because the sink re-read `menuState.mode`. Fixed with `.receive(on: DispatchQueue.main)`.

### AppKit / NSToolbar Gotchas

The main window has a context-aware `NSToolbar` on `SavedServersWindowController`. Pitfalls encountered while building it:

- **`titleVisibility = .hidden` + `titlebarAppearsTransparent = true` kill VoiceOver navigation** of toolbar items. The "minimal unified" look removes the standard titlebar AX container, so VO+arrows skip the entire toolbar. Keep the standard window chrome (`.titled` style mask, default title visibility) on accessibility-critical windows.
- **`NSToolbarItem` needs `isBordered = true` on macOS 11+** to render as a clickable button. Without it, items show as flat images that aren't actionable and aren't AX-focusable.
- **`NSApp.delegate as? AppDelegate` returns nil in SwiftUI apps.** `@NSApplicationDelegateAdaptor` wraps the delegate behind the `NSApplicationDelegate` protocol; the concrete-class cast fails. AppKit code that needs the AppDelegate should fall back to scanning `NSApp.windows` for a `window.delegate` of the expected type (see `SavedServersWindowController.appDelegate`).
- **`NSLog` arguments are redacted to `<private>` in unified logging.** When debugging, either run the binary directly to read stderr (`~/Library/Developer/Xcode/DerivedData/.../ttaccessible.app/Contents/MacOS/ttaccessible 2>&1 | grep TAG`) or pass `--info` to `log show`.
- **Dynamic toolbar contents**: keep all possible item identifiers in `toolbarAllowedItemIdentifiers`, return a mode-specific subset from `toolbarDefaultItemIdentifiers`, and call `toolbar.removeItem` + `toolbar.insertItem(withItemIdentifier:at:)` from the mode-change subscriber to rebuild on the fly. Disable `allowsUserCustomization` and `autosavesConfiguration` when the contents are derived from app state — saved configurations would conflict with the runtime rebuild.
- **A key equivalent that fires a menu item makes VoiceOver speak the item's title** (AppKit posts `AXMenuItemSelected`), before anything the action announces. Either let the title say what the key is about to do — the Cmd+Option+A item reads Stream Audio from This Mac, or Stop Streaming while any stream runs, and does that — or take the chord in a local `NSEvent` key monitor before the menu sees it, as `AppDelegate.installMicrophoneMenuKeyMonitor()` does for Cmd+Shift+A (Toggle microphone). That monitor matches the chord SwiftUI declares as well as whatever the item carries, because `applyMuteMenuShortcut` re-binds the item to the global hotkey's chord.
- **Taking a container out of the accessibility tree takes overrides, not setters.** A stock `NSHostingView` ignores `setAccessibilityElement(false)` and stays in the tree as an empty `AXHostingView` group, so the mixer's SwiftUI rendering sits in `MixerHostingView`, which overrides `isAccessibilityElement()` and returns no children (VoiceOver uses the overlay laid over it). An ignored `NSSplitView` still leaves its divider, which AppKit synthesises as an accessibility child; `ConnectedServerSplitView` returns `NSAccessibility.unignoredChildren(from: arrangedSubviews)` so the panes' contents rise to the window.
- **VoiceOver walks a window by `AXChildrenInNavigationOrder`, not `AXChildren`**, and AppKit fills it by sorting on screen position. Two panes side by side interleave (server name, output volume, "Connected as…", input volume…). The main window is a `ReadingOrderWindow`, which keeps AppKit's order for the title bar and toolbar and puts the content back in `AXChildren` order. The override sits in Objective-C (`NavigationOrderWindow.m`): the list holds cells and proxies that are not `NSAccessibilityElementProtocol`, and a Swift override of `accessibilityChildrenInNavigationOrder()` traps casting it.
- **A view that is the keyboard stop must keep its inner controls out of the key-view loop.** `AudioGainControlView` is the slider VoiceOver reads; its `NSSlider` is hidden from VoiceOver but, until it set `refusesFirstResponder`, still took Tab first and read "50%, slider" with no name. `AccessibleSlider.acceptsFirstResponder` honours `refusesFirstResponder`.
- **An `NSTextField` given the `AXHeading` role needs its text as its accessibility label too.** With the role alone its text is only its `AXValue`, and VoiceOver announces an empty heading (the stream-source and Move Users sheet titles set both).

### Sound Packs

Three sound packs bundled: **Default** (root of `Sounds/`), **Majorly-G**, **Old** (in subfolders with prefixed filenames to avoid Xcode resource flattening conflicts). `SoundPlayer` loads from selected pack with fallback to Default for missing sounds. Per-event enable/disable via `disabledSoundEvents: Set<NotificationSound>` in preferences. Custom packs load from each profile's `customSoundPacksDirectory`, and a built-in pack can be hidden (`deletedBuiltInPacks`).

### User Actions (Keyboard Shortcuts)

| Shortcut | Action | SDK Call |
|----------|--------|---------|
| Cmd+Shift+M | Mute/unmute selected user | `TT_SetUserMute` + `TT_PumpMessage` |
| Cmd+M | Mute/unmute master volume | `TT_SetSoundOutputMute` |
| Cmd+U | User volume + stereo balance | `TT_SetUserVolume` + `TT_SetUserStereo` |
| Cmd+I | User info | Shows user info window |
| Cmd+K | Kick from channel | `TT_DoKickUser(channelID)` |
| Cmd+Shift+K | Kick from server (admin) | `TT_DoKickUser(0)` |
| Cmd+Option+X | Move user to channel | `TT_DoMoveUser` |
| Cmd+R | Start/stop recording | `TT_StartRecordingMuxedAudioFile` / `TT_SetUserMediaStorageDir` |
| Ctrl+Cmd+O | Channel operator toggle | `TT_DoChannelOp` / `TT_DoChannelOpEx` |
| Cmd+Shift+H | Hear myself (loopback) | `TT_DoSubscribe(SUBSCRIBE_VOICE, myUserID)` |

**Skip kick confirmation**: `skipKickConfirmation` preference (off by default, Preferences > Connection). When enabled, Cmd+K and Cmd+Shift+K execute immediately without a confirmation dialog. Kick & Ban always shows confirmation regardless.

**Mute state tracking**: The outline view's `item(atRow:)` returns stale `ServerTreeNode` values after `reloadData(forRowIndexes:)` (audio runtime updates don't replace items). User mute state is tracked via `localMuteState: [Int32: Bool]` dictionary on `ConnectedServerViewController`, cleared on new session. `TT_PumpMessage(CLIENTEVENT_USER_STATECHANGE)` must be called after `TT_SetUserMute` (same pattern as Qt client).

**Transmit rights**: `canTransmitVoiceInCurrentChannelLocked` is the server's rule. `pressPushToTalk` runs it on the SDK queue, so the key never waits on the main thread; a refused press announces, plays no beep on press or release, and doesn't show us talking. `reportVoiceRightChangeLocked` compares it on each channel update, in both event loops, and reports an operator's change through the Transmission blocked and Transmission allowed events. Streams go through `canStreamMediaInCurrentChannelLocked`, the same list for `STREAMTYPE_MEDIAFILE_AUDIO`.

**Channel gain**: a channel with `audiocfg.bEnableAGC` imposes the microphone gain. `channelInputGainDB(enabled:level:)` reads `nGainLevel` on the official clients' scale (0–32000, up to `WEBRTC_GAINCONTROLLER2_FIXEDGAIN_MAX` dB) and holds it to the slider's +24 dB, the most the user's own slider can set. In such a channel the gain stage is always followed by a `PeakLimiter`, whatever the user's checkbox says (2 ms look-ahead, −0.1 dBFS), as the Qt client's fixed gain is followed by GainController2's limiter, so a loud voice at a high gain is squashed rather than clipped. `publishSessionLocked` follows it, since every way a channel can change ends in a publish. The user's value stays in the preferences; `AudioGainControlView.lockedReason` keeps the slider a keyboard stop that can't move and says why. The channel dialog has no field for it yet.

**Volume dialog**: Real-time via `VolumeSliderHandler` (NSObject target/action on slider). Uses the geometric volume curve (see User Volume Curve section). `setUserVoiceVolumeImmediate` applies to SDK without persisting to `UserVolumeStore`. Cancel reverts to original volume and stereo state.

### Preferences Organization

7 panes: **General** (identity, auto-away, relative timestamps, import toggle, language), **Connection** (auto-join, reconnect, always connect with the microphone off, how people are named — nickname, username or both — skip kick confirmation, subscriptions, intercepts), **BearWare** (BearWare.dk sign-in), **Audio** (devices, microphone mode — always on, push-to-talk or both — with the push-to-talk key, the microphone toggle hotkey and whether each works while another app is in front, per-user volume memory, AEC, preset, preview), **Sounds** (global toggle, pack selector, 26 per-event toggles), **Announcements** (background modes, TTS config, per-event announcement toggles, global mode override), **Recording** (folder, mode, format, auto-restart).

All section headings use `.accessibilityAddTraits(.isHeader)` for VoiceOver heading navigation.

### Per-Event Announcement Customization

Event announcements (foreground VoiceOver + background TTS/notifications) can be individually toggled per event type. Stored as `disabledSessionHistoryKinds: Set<SessionHistoryEntry.Kind>` in `VoiceOverAnnouncementPreferences` (empty set = all enabled). Events are grouped into 7 sections in the UI: Connection, Own Channel, User Presence, Moderation, Status, Subscriptions, Files. Message types (private, channel, broadcast) have separate dedicated toggles. Codable migration handles the legacy `sessionHistoryEnabled: Bool` key.

**Global announcement mode override** (1.3.2+): `useGlobalAnnouncementMode` + `globalAnnouncementMode` in `AppPreferences`. When the global toggle is on (default), a single picker (`BackgroundMessageAnnouncementMode`) drives background behavior for ALL message/event categories — the 4 per-event mode pickers (private/channel/broadcast/event) are hidden in the UI but their stored values are preserved for when the user turns the global toggle off.

### Channel Audio Codec Configuration

Channel create/edit dialog exposes Opus codec settings: audio channels (mono/stereo), sample rate, bitrate (kbps), and application mode (VoIP/Music). Stored as `OpusCodecSettings` in `ChannelProperties`. On create, defaults from parent channel or `OpusCodecSettings.defaultSettings`. On edit, non-exposed fields (complexity, FEC, DTX, VBR, frame size) are preserved from the existing channel via `TT_GetChannel`. Bitrate is stored in bps in the SDK, displayed in kbps in the UI.

### Clickable Links in Chat

Chat messages (channel and private) use `NSTextView` with `NSDataDetector` for automatic URL detection. Links are rendered with `.link` attributes and open in the default browser on click. `LinkTextView` subclass overrides `hitTest` and `mouseDown` to only capture clicks on links — plain text clicks pass through to the table view for row selection.

### User Account Password Visibility

Admin user accounts list shows a Password column. The SDK returns plaintext passwords via `TT_DoListUserAccounts()` — the app now reads `szPassword` instead of setting it to empty. The edit form uses `NSTextField` (not `NSSecureTextField`) matching the Qt client behavior.

### Missing Features (vs original Qt client)

- **VOX level** — configurable voice activation threshold slider
- **Mic gain hotkeys** — increase/decrease gain via keyboard shortcuts
- **Webcam capture / desktop sharing** — not implemented (low priority for accessibility). Media file streaming IS supported via `+MediaStreaming` / `+Video` (`MediaStreamingPlayerViewController`, `VideoFrameView`, `CollapsibleVideoPanelView`).
