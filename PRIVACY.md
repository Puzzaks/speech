# Privacy Policy — Speech Services (`page.puzzak.speech`)

**Effective Date:** December 17, 2026  
**Developer:** Puzzak  
**Package Name:** `page.puzzak.speech`

Speech Services is an offline-first Speech-to-Text (STT), Text-to-Speech (TTS), and M3x Mesh companion application for Android. Your privacy is fundamental to its design.

---

## 1. Data Collection Summary (Google Play Data Safety)

- **Personal Data Collected:** None.
- **Data Shared with Third Parties:** None.
- **Analytics, Telemetry & Crash Reporting Servers:** None. Diagnostic counters shown inside the app remain strictly local to your device.
- **Advertising & Tracking SDKs:** None.
- **Account / Sign-In Required:** None.

---

## 2. Microphone Permission (`RECORD_AUDIO`)

Speech Services requests microphone access solely to perform real-time speech recognition, voice activity detection (VAD), and live audio level (RMS) metering when you actively start a recognition session or invoke Speech Services through Android's `RecognitionService`.

- **TinyASR (whisper.cpp) & Android On-Device STT:** Audio is captured and processed entirely on your device in memory. Audio recordings are **never** saved to disk, logged, or uploaded to any server by Speech Services.
- **Optional System Online Fallback:** If you explicitly select or fall back to Android's system online `SpeechRecognizer` (when no offline model is installed for the chosen language), audio is handled directly by your device's configured system speech provider (such as Google Speech Services) under that provider's own privacy policy.

---

## 3. Network Access (`INTERNET` & `ACCESS_NETWORK_STATE`)

Speech Services operates completely offline once models are installed. Network access is used **only** when:

1. You explicitly tap to download optional TinyASR (`whisper.cpp` GGML) or Silero VAD (`silero_vad.onnx`) model packs from public hosting (Hugging Face / GitHub).
2. You explicitly use Android's system online speech recognition fallback.

Speech Services does not run background telemetry, phone-home requests, or ad network connections.

---

## 4. Local Inter-App Communication (M3x Mesh & `RecognitionService`)

Speech Services communicates locally on your device with installed Puzzak ecosystem apps (such as **PAIOS**, `page.puzzak.paios`) via Android's `ContentProvider` (`M3xMeshContentProvider`) and `RecognitionService` (`TinyAsrRecognitionService`).

- All M3x Mesh calls (`get_speech_capabilities`, `speak_text`, `stop_speaking`, and voice loopback queries to PAIOS) occur strictly via local on-device Android IPC and never leave your device through Speech Services.
- App preferences (such as selected language, TTS voice, speech rate, pitch, and theme) are stored locally in Android `SharedPreferences`.

---

## 5. Children's Privacy

Because Speech Services collects no personal information from any user, it does not knowingly collect personal data from children under 13 (or the applicable age of digital consent in your jurisdiction).

---

## 6. Changes to This Policy

If future updates change how Speech Services handles permissions or data, this policy will be updated in the repository and reflected in the app's Play Store listing with a revised effective date.

---

## 7. Contact

If you have questions or privacy concerns regarding Speech Services, please open an issue on the project's GitHub repository:

- **GitHub:** [https://github.com/Puzzaks/speech](https://github.com/Puzzaks/speech)
