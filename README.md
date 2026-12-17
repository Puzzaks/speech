<div align="center">

<h1>Speech Services</h1>
<h3>On-Device Speech Recognition, TTS &amp; M3x Mesh Hub for Android</h3>

Offline-first Speech-to-Text, Text-to-Speech, and TinyASR companion hub for **PAIOS** and the **M3x** ecosystem.

<img src="https://img.shields.io/badge/Flutter-3.x-02569B?style=flat-square&logo=flutter&logoColor=white" height="20" alt="Flutter" />
<img src="https://img.shields.io/badge/Android-SDK%2026%2B-3DDC84?style=flat-square&logo=android&logoColor=white" height="20" alt="Android" />
<img src="https://img.shields.io/badge/License-MIT-blue?style=flat-square" height="20" alt="License: MIT" />
<img src="https://img.shields.io/badge/Ecosystem-M3x%20Mesh-6750A4?style=flat-square" height="20" alt="M3x Mesh" />

</div>

---

### Features
 - **TinyASR Offline Engine (whisper.cpp JNI)**: Fully offline on-device speech-to-text powered by quantized Whisper Tiny models (`ggml-tiny.en-q5_1`, `ggml-tiny-q5_1`), 16 kHz PCM capture, and Silero VAD (`silero_vad.onnx`) with adaptive RMS fallback.
 - **Android On-Device STT & System RecognitionService**: Exports `TinyAsrRecognitionService` so PAIOS and other Android apps can use Speech Services as a system voice recognizer, with seamless Android On-Device / System SpeechRecognizer fallback.
 - **Offline Text-to-Speech (TTS)**: Full Android TTS engine control with local-voice filtering, voice auditioning, speech rate/pitch controls, and searchable language picker.
 - **Headless M3x Mesh Integration**: Exposes `get_speech_capabilities`, `speak_text`, and `stop_speaking` via `M3xMeshContentProvider` and supports live voice loopback with PAIOS (`query_local_ai`).
 - **Material 3 Expressive (`m3x`) UI**: Adaptive navigation, dynamic color theming, EN/UK localization, and built-in diagnostics.

### Permissions & Privacy
 - **`RECORD_AUDIO`**: Used exclusively for live speech recognition, voice activity detection, and RMS metering. Audio is processed locally on-device and never stored or uploaded by Speech Services.
 - **`INTERNET` & `ACCESS_NETWORK_STATE`**: Used only when you explicitly download optional TinyASR or Silero VAD model packs, or if you choose Android's online system SpeechRecognizer fallback.

Read the full [Privacy Policy](PRIVACY.md) for details.

### Resources
 - [Full history](CHANGELOG.md)
 - [Future plans](ROADMAP.md)
 - [Privacy Policy](PRIVACY.md)

---

### Credits
 - Built with [Google Antigravity](https://antigravity.google/).
 - Powered by [whisper.cpp](https://github.com/ggml-org/whisper.cpp) and [Silero VAD](https://github.com/snakers4/silero-vad).
 - And to Armed forces of Ukraine for keeping me safe. [Stand with Ukraine](https://war.ukraine.ua/support-ukraine/)!
