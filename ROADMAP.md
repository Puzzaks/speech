# Project Roadmap
  - [ ] Planned/ indev change
  - [x] Implemented change
  - `~version` Upstream version of this change
  - `version` Downstream version of this change

---
## Phase 1 `Core Speech Services & M3x Mesh` 4/4
 - [x] **M3x App Shell, Voice Preview & Offline TTS Controls** `0.1.0`
    - Built the Flutter companion app (`page.puzzak.speech`) on `m3x`, with Voice Preview loopback, PAIOS Mesh AI reply testing, TTS pronunciation tester, and adaptive navigation.
 - [x] **Android On-Device STT & System Settings Deep-Linking** `0.1.2`
    - Added Android 13+ `triggerModelDownload` support, automatic online/offline fallback detection, and resilient OEM/Google offline speech settings intents.
 - [x] **Headless M3x Mesh Coordinator** `0.2.0`
    - Refactored `TextToSpeech` and capability inspection into `SpeechCoreManager` so PAIOS and sibling M3x apps can invoke `get_speech_capabilities`, `speak_text`, and `stop_speaking` without launching the UI.
 - [x] **External `TinyAsrRecognitionService`** `0.2.0`
    - Exposed an Android `RecognitionService` entry point honoring persisted locale/fallback preferences and atomic session guards.

## Phase 2 `TinyASR Native Engine & Release Readiness` 4/4
 - [x] **Native `whisper.cpp` JNI Engine & Silero VAD** `1.0.0`
    - Integrated native `whisper.cpp` JNI inference for quantized Whisper Tiny models (`ggml-tiny.en-q5_1`, `ggml-tiny-q5_1`), 16 kHz `AudioRecord` PCM capture, and `silero_vad.onnx` with adaptive RMS fallback.
 - [x] **Release Signing & R8/ProGuard Hardening** `1.0.0`
    - Configured Android release build signing, shrinker/R8 keep rules for JNI bridges, `RecognitionService`, and `M3xMeshContentProvider`.
 - [x] **Full EN/UK Localization & UX Polish** `1.0.0`
    - Completed English and Ukrainian translations across all pages, engine status banners, model pack controls, and diagnostics.
 - [x] **Play Store Privacy Policy, License & CI Pipeline** `1.0.0`
    - Added Google Play Data Safety compliant `PRIVACY.md`, MIT `LICENSE`, updated project documentation, and GitHub Actions CI for Flutter and Android unit tests.

## Phase 3 `Post-1.0 Enhancements` 0/4
 - [ ] **Optional Larger Whisper Model Packs (`base` / `small`)**
    - Allow power users on higher-RAM devices to download and run quantized Whisper `base` and `small` models for improved multilingual accuracy.
 - [ ] **Streaming Partial Transcript Refinement**
    - Add sliding-window partial decoding during long utterances to reduce perceived latency in live Voice Preview and `TinyAsrRecognitionService` sessions.
 - [ ] **Custom On-Device TTS Engine Support**
    - Explore pluggable neural offline TTS engines (e.g., Piper / Sherpa-ONNX) alongside Android's built-in `TextToSpeech` providers.
 - [ ] **Automated Play Store Release Deployment**
    - Add tag-triggered GitHub Actions workflows for signed AAB builds and Play Console internal track publishing.
