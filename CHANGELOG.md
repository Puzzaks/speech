# Changelog

## Update 1.1.0 `FEATURE`
#### Changes
- Integrated `m3x_geofence` runtime regional policy guard (`M3xGeofenceGuard` with `strictLocaleCountry: true`, `RU` blocklist, UA-themed blocked screen, and `geofence_blocked` logging) alongside `en`/`uk` `geofence_blocked_*` localizations and `url_launcher`.

## Update 1.0.4 `BUGFIX`
#### Fixes
- Upgraded `com.microsoft.onnxruntime:onnxruntime-android` to `1.22.0` so `libonnxruntime4j_jni.so` (alongside all other native `.so` binaries) is 16 KB ELF page-aligned for Google Play 16 KB memory page size compliance.

## Update 1.0.3 `BUGFIX`
#### Fixes
- Prioritized Android On-Device `SpeechRecognizer` first in default `Auto` mode whenever an Android offline pack is available (providing high-accuracy default English recognition), keeping TinyASR (`whisper.cpp` JNI + Silero VAD) available via Settings and as automatic offline fallback when Android lacks a pack.

## Update 1.0.2 `BUGFIX`
#### Fixes
- Fixed Silero VAD v5 16 kHz inference in `TinyAsrEngine` by prepending the required 64-sample context window (`[1, 576]`), tuned VAD speech thresholds for Pixel `VOICE_RECOGNITION` audio levels, and added a 10-second rolling capture buffer so manual Stop always transcribes spoken audio even if VAD has not triggered yet.
- Updated `TinyAsrEngine.resolveModelFile` so `auto` locale prefers the multilingual `ggml-tiny-q5_1.bin` model (enabling automatic English/Ukrainian language detection) instead of locking to the English-only `ggml-tiny.en-q5_1.bin` pack.
- Surfaced the live native runtime engine string (e.g., `whisper.cpp (ggml-tiny-q5_1.bin, Silero VAD)`) on the STT banner and added `TinyAsrEngine` logcat diagnostics.

## Update 1.0.1 `BUGFIX`
#### Fixes
- Routed `auto` STT mode directly to `tiny_asr` whenever `isUsingTinyAsr` is active (and prioritized TinyASR over Android On-Device in `SpeechNativeBridge` when Android lacks an offline pack or locale is `auto`), eliminating the unnecessary Android SpeechRecognizer double-beep and fallback delay.
- Persisted `sttBackendMode` (`speech_stt_backend`) in `SharedPreferences` across app restarts.

## Update 1.0.0 `RELEASE`
#### Changes
- **TinyASR Native Engine (`whisper.cpp` JNI + Silero VAD)**: Added fully offline on-device speech-to-text powered by native `whisper.cpp` JNI bindings, quantized Whisper Tiny packs (`ggml-tiny.en-q5_1`, `ggml-tiny-q5_1`), 16 kHz `AudioRecord` PCM capture, and `silero_vad.onnx` voice activity detection with adaptive RMS fallback.
- **Release Signing & R8/ProGuard**: Configured Android release build signing and R8/ProGuard keep rules for native JNI entry points, `TinyAsrRecognitionService`, and `M3xMeshContentProvider`.
- **Localization & UX Polish**: Completed full English (`en`) and Ukrainian (`uk`) localization coverage and refined engine selection, model management, and diagnostics UX.
- **Play Store & Open-Source Prep**: Added `PRIVACY.md` (Google Play Data Safety compliant), MIT `LICENSE`, `ROADMAP.md`, refreshed `README.md`, and GitHub Actions CI (`.github/workflows/ci.yml`).
#### Fixes
- Hardened audio session lifecycle, recognizer teardown, and offline/online fallback transitions across `SpeechNativeBridge` and `TinyAsrRecognitionService`.
- Resolved localization key mismatches and layout edge cases across compact and expanded viewports.

## 0.2.0 (Nov 20, 2026)

### Added & Upgraded
- **Headless M3x Mesh Speech Coordinator (`SpeechCoreManager.kt` + `SpeechApplication.kt`)**: Refactored `TextToSpeech` (with 2.5s cold-boot wait), `FlutterSharedPreferences` persistence reading, and speech capability inspection into a process-wide singleton usable without an active Flutter `Activity`. Registered `M3xMeshContentProvider.headlessHandler` at app/service startup so PAIOS can invoke `get_speech_capabilities`, `speak_text` (honoring `queueFlush`, voice, rate, and pitch), and `stop_speaking` while Speech Services is closed in the background.
- **Upgraded External `TinyAsrRecognitionService.kt`**: Reads `FlutterSharedPreferences` (`speech_stt_locale` / `speech_fallback_en`) when callers omit `EXTRA_LANGUAGE`, checks offline installation via `SpeechCoreManager`, selects `createOnDeviceSpeechRecognizer` vs system `createSpeechRecognizer`, and guards `RecognitionListener` streaming with atomic session tracking.
- **Mesh Schema & JVM Unit Tests**: Added `voiceName` to `assets/mesh_tools.json` and JVM tests in `SpeechCoreManagerTest.kt`.

## 0.1.2 (Nov 20, 2026)

### Fixed & Added
- **Android System STT Settings Launcher (`SpeechNativeBridge.kt`)**: Removed bare-component launch of `DownloadActivity` (which failed with `DownloadActivityPeer: Wrong action`) and prioritized explicit action intents (`com.google.android.speech.embedded.MANAGE_LANGUAGES`, `com.google.android.apps.gsa.settingsui.VoiceSearchPreferences`, `com.google.recognition.action.DOWNLOAD_LANGUAGE`) with `resolveActivity` checks before falling back to `RecognitionService` `settingsActivity` and OS input/locale settings.
- **Android 13+ Native Offline STT Model Download**: Added `triggerSttModelDownload(locale)` using `SpeechRecognizer.triggerModelDownload(...)` (with `ModelDownloadListener` progress/completion refresh on API 34+) and one-tap **Download Pack** actions in `SttPage` and the searchable STT language picker.

## 0.1.1 (Nov 20, 2026)

### Changed & Fixed
- **SttPage**: Added explicit Active STT Engine status banner (`Android On-Device SpeechRecognizer` vs `Android System SpeechRecognizer` with inline fallback notice) and clarified TinyASR section as **TinyASR Model Checkpoints (Preview Storage — Native Rust JNI Coming in v0.2)**.
- **Android STT Bridge (`SpeechNativeBridge.kt`)**: Automatically switches to `preferOffline = false` when a selected STT locale is not installed offline in Android, and dynamically inspects exported `com.google.android.tts`, `com.google.android.googlequicksearchbox`, and `com.google.android.as` activities to open Android's real Offline Speech Recognition settings instead of Digital Assistant.
- **TTS Voices & Sample Chips**: Preserved `selectedTtsVoiceName` when sample chips share the active voice's language, and filtered out `-network` and `-language` alias voices by default with a `"Show network & alias voices (+N)"` toggle chip.
- **PAIOS Loopback Prompt**: Updated `buildPaiosLoopbackPrompt` to give concise live voice test acknowledgments without generic `"How can I assist you?"` follow-ups.

## 0.1.0 (Nov 20, 2026)

### Added
- Initial **Speech Services (`page.puzzak.speech`)** companion application built on `m3x` (`m3x_ui`, `m3x_dict`, `m3x_core`, `m3x_mesh`).
- Android native bridge (`SpeechNativeBridge.kt`) with real-time `SpeechRecognizer` (on-device API 31+ when available), `TextToSpeech` with offline neural voice selection, runtime microphone permission flow, and system TTS voice installer launch.
- Registered `TinyAsrRecognitionService` (`android.speech.RecognitionService`) entry point and `M3xMeshContentProvider` tools (`get_speech_capabilities`, `speak_text`, `stop_speaking`).
- **Voice Preview** landing tab with live RMS meter, streaming partial/final transcript, Auto-Echo loopback, PAIOS Mesh AI reply & TTS playback, and TTS Pronunciation Tester.
- **TinyASR Models & Offline Packs** tab with disk pack manager (`filesDir/models/tinyasr/`), streaming HTTP download/cancel/delete, and offline system TTS voice inspector (`EN`, `UK`, `ZH`, `DE`, `TR`).
- **Settings & PAIOS Integration** tab with `SettingsBentoHeader`, localization (`en`, `uk`), `ThemeModeSwitchCard`, VAD sensitivity, TTS rate/pitch sliders, and live Mesh/Analytics diagnostics.

---
> Template for later updates
```Markdown
## Update 1.0.0 `TAG`
#### Changes
#### Fixes
#### Known Issues
#### Miscellaneous
```
