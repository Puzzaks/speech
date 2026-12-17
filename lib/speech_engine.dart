import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:m3x/m3x.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models/speech_models.dart';
import 'services/speech_native_gateway.dart';
import 'services/tiny_asr_model_manager.dart';

/// Root `ChangeNotifier` state machine for Speech Services (`page.puzzak.speech`).
///
/// Manages M3x initialization, localized dictionary, native Android STT/TTS
/// with dynamic device language discovery, TinyASR packs, and PAIOS Mesh loopback.
class SpeechEngine with ChangeNotifier {
  static const String paiosPackageId = 'page.puzzak.paios';
  static const String localPackageId = 'page.puzzak.speech';

  static const String _prefThemeMode = 'speech_theme_mode';
  static const String _prefSttLocale = 'speech_stt_locale';
  static const String _prefTtsLocale = 'speech_tts_locale';
  static const String _prefTtsVoice = 'speech_tts_voice';
  static const String _prefAutoEcho = 'speech_auto_echo';
  static const String _prefAskPaios = 'speech_ask_paios';
  static const String _prefFallbackEn = 'speech_fallback_en';
  static const String _prefVad = 'speech_vad_sensitivity';
  static const String _prefTtsRate = 'speech_tts_rate';
  static const String _prefTtsPitch = 'speech_tts_pitch';
  static const String _prefSttBackend = 'speech_stt_backend';

  final SpeechNativeGateway _native;
  late final AnalyticsService logger;
  late final Dictionary dict;
  late final TinyAsrModelManager modelManager;
  late final M3xMeshClient mesh;

  SharedPreferences? _prefs;
  StreamSubscription<Map<String, dynamic>>? _eventsSub;
  bool _isDisposed = false;

  bool appStarted = false;
  SpeechCapabilities capabilities = const SpeechCapabilities();

  // Voice Preview / Loopback runtime state
  bool isListening = false;
  bool isTranscribing = false;
  bool _receivedFinalForSession = false;
  bool isSpeaking = false;
  bool isQueryingPaios = false;
  bool micPermissionDeniedPermanently = false;
  String livePartialText = '';
  String finalTranscript = '';
  double micRmsDb = -2.0;
  String? lastError;
  String sttBackendMode = 'auto';
  String? lastActiveEngineInfo;
  final List<String> sttTraceLog = <String>[];

  String paiosReply = '';
  String paiosStatusMessage = '';
  String? paiosError;
  bool? paiosLastPingOnline;
  String? previewingVoiceName;
  String? downloadingSttLocale;
  int? sttModelDownloadProgress;
  String? sttModelDownloadStatus;

  // Persisted user preferences
  ThemeMode themeMode = ThemeMode.system;
  String selectedSttLocale = 'auto';
  String selectedTtsLocale = 'auto';
  String selectedTtsVoiceName = '';
  bool autoEcho = true;
  bool askPaiosOnSpeech = true;
  bool fallbackToEnglish = true;
  String vadSensitivity = 'balanced';
  double ttsRate = 1.0;
  double ttsPitch = 1.0;

  final List<SpeechTranscriptEntry> history = <SpeechTranscriptEntry>[];

  SpeechEngine({
    SpeechNativeGateway? nativeGateway,
    M3xMeshClient? meshClient,
    TinyAsrModelManager? tinyAsrModelManager,
  }) : _native = nativeGateway ?? MethodChannelSpeechNativeGateway() {
    logger = AnalyticsService(notifyEngine: genericRefresh);
    modelManager = tinyAsrModelManager ??
        TinyAsrModelManager(notifyEngine: genericRefresh);
    mesh = meshClient ??
        M3xMeshClient(
          localAppId: localPackageId,
        );
  }

  void genericRefresh() => notifyListeners();

  @override
  void notifyListeners() {
    if (!_isDisposed) {
      super.notifyListeners();
    }
  }

  /// Normalized microphone volume (`0.0..1.0`) derived from Android RMS dB.
  double get normalizedRmsLevel {
    if (!isListening) return 0.0;
    return ((micRmsDb + 2.0) / 12.0).clamp(0.08, 1.0);
  }

  String _systemDefaultLocaleTag() {
    final locale = PlatformDispatcher.instance.locale;
    final tag = locale.toLanguageTag();
    if (tag.isNotEmpty && tag != 'und') return tag;
    return 'en-US';
  }

  bool _hasDownloadedTinyAsrForLang(String localeOrLang) {
    final normalized =
        localeOrLang.split(RegExp(r'[-_]')).first.toLowerCase();
    final hasEn = modelManager.findById('tinyasr-en')?.isDownloaded == true;
    final hasUk = modelManager.findById('tinyasr-uk')?.isDownloaded == true;
    if (normalized == 'en') {
      return hasEn || hasUk;
    }
    return hasUk;
  }

  /// Dynamic list of STT language options driven by Android's reported
  /// `sttLanguages` plus any downloaded TinyASR neural packs.
  List<SttLanguagePack> get availableSttPacks {
    final Map<String, SttLanguagePack> byTag = <String, SttLanguagePack>{};
    for (final pack in capabilities.sttLanguages) {
      final hasTiny =
          pack.hasTinyAsrPack || _hasDownloadedTinyAsrForLang(pack.languageCode);
      byTag[pack.tag] = hasTiny == pack.hasTinyAsrPack
          ? pack
          : SttLanguagePack(
              tag: pack.tag,
              displayName: pack.displayName,
              hasSystemPack: pack.hasSystemPack,
              isInstalledOffline: pack.isInstalledOffline,
              hasTinyAsrPack: hasTiny,
            );
    }

    // Ensure downloaded TinyASR packs appear even if Android STT didn't list them.
    for (final tiny in modelManager.packs) {
      if (!tiny.isDownloaded || tiny.localeCode == 'multi') continue;
      final bool alreadyCovered = byTag.values.any(
        (p) => p.languageCode == tiny.localeCode.toLowerCase(),
      );
      if (!alreadyCovered) {
        final tag = tiny.localeCode == 'uk' ? 'uk-UA' : 'en-US';
        byTag[tag] = SttLanguagePack(
          tag: tag,
          displayName: tiny.title,
          hasSystemPack: false,
          isInstalledOffline: false,
          hasTinyAsrPack: true,
        );
      }
    }

    final list = byTag.values.toList()
      ..sort((a, b) => a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()));
    return list;
  }

  /// Dynamic list of TTS language summaries derived from Android `ttsLanguages`
  /// (falling back to grouping `ttsVoices` if `ttsLanguages` is empty).
  List<TtsLanguageSummary> get availableTtsLanguages {
    if (capabilities.ttsLanguages.isNotEmpty) {
      return capabilities.ttsLanguages;
    }
    final Map<String, List<TtsVoiceInfo>> grouped = <String, List<TtsVoiceInfo>>{};
    for (final v in capabilities.ttsVoices) {
      grouped.putIfAbsent(v.localeTag, () => <TtsVoiceInfo>[]).add(v);
    }
    final summaries = grouped.entries.map((entry) {
      final voices = entry.value;
      final offlineVoice = voices.where((v) => v.isOffline).firstOrNull;
      return TtsLanguageSummary(
        tag: entry.key,
        displayName: voices.first.displayName,
        isOfflineReady: offlineVoice != null,
        voiceCount: voices.length,
        defaultVoiceName: offlineVoice?.name ?? voices.first.name,
      );
    }).toList()
      ..sort((a, b) => a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()));
    return summaries;
  }

  /// All TTS voices matching [selectedTtsLocale] (or all installed voices when `'auto'`).
  List<TtsVoiceInfo> get availableTtsVoicesForSelection {
    if (selectedTtsLocale == 'auto') {
      return capabilities.ttsVoices;
    }
    final exact = capabilities.ttsVoices
        .where((v) => v.localeTag.toLowerCase() == selectedTtsLocale.toLowerCase())
        .toList();
    if (exact.isNotEmpty) return exact;
    final lang = selectedTtsLocale.split(RegExp(r'[-_]')).first.toLowerCase();
    return capabilities.ttsVoices
        .where((v) => v.language.toLowerCase() == lang)
        .toList();
  }

  /// Returns `true` when [voice] is a network-only voice or a generic `-language`
  /// alias when at least one concrete offline `-local` voice exists for that locale.
  static bool isNetworkOrAliasVoice(
    TtsVoiceInfo voice,
    List<TtsVoiceInfo> pool,
  ) {
    if (!voice.isOffline) return true;
    final lowerName = voice.name.toLowerCase();
    if (lowerName.endsWith('-language')) {
      final hasConcreteOffline = pool.any(
        (other) =>
            other.isOffline &&
            other.localeTag.toLowerCase() == voice.localeTag.toLowerCase() &&
            !other.name.toLowerCase().endsWith('-language'),
      );
      if (hasConcreteOffline) return true;
    }
    return false;
  }

  /// Offline (`-local`) non-alias TTS voices for the current TTS selection,
  /// preserving [selectedTtsVoiceName] if the user explicitly picked a variant.
  List<TtsVoiceInfo> get offlinePrimaryTtsVoices {
    final all = availableTtsVoicesForSelection;
    return all
        .where(
          (v) =>
              !isNetworkOrAliasVoice(v, all) ||
              (selectedTtsVoiceName.isNotEmpty &&
                  v.name == selectedTtsVoiceName),
        )
        .toList();
  }

  /// Number of redundant `-network` and `-language` alias voices hidden by default.
  int get hiddenNetworkAndAliasVoiceCount {
    final diff =
        availableTtsVoicesForSelection.length - offlinePrimaryTtsVoices.length;
    return diff > 0 ? diff : 0;
  }

  /// Active locale tag passed to Android `SpeechRecognizer`.
  String get effectiveSttLocale {
    if (selectedSttLocale != 'auto') return selectedSttLocale;
    final sysTag = _systemDefaultLocaleTag();
    final sttPacks = availableSttPacks;
    if (sttPacks.isEmpty) return sysTag;
    final exactMatch = sttPacks.where(
      (p) => p.tag.toLowerCase() == sysTag.toLowerCase(),
    );
    if (exactMatch.isNotEmpty) return exactMatch.first.tag;
    final sysLang = sysTag.split(RegExp(r'[-_]')).first.toLowerCase();
    final langMatch = sttPacks.where((p) => p.languageCode == sysLang);
    if (langMatch.isNotEmpty) return langMatch.first.tag;
    if (fallbackToEnglish) {
      final enMatch = sttPacks.where((p) => p.languageCode == 'en');
      if (enMatch.isNotEmpty) return enMatch.first.tag;
      return 'en-US';
    }
    return sysTag;
  }

  /// Active locale tag passed to Android `TextToSpeech`.
  String get effectiveTtsLocale {
    if (selectedTtsLocale != 'auto') return selectedTtsLocale;
    final sysTag = _systemDefaultLocaleTag();
    final ttsLangs = availableTtsLanguages;
    if (ttsLangs.isEmpty) return sysTag;
    final exactMatch = ttsLangs.where(
      (l) => l.tag.toLowerCase() == sysTag.toLowerCase(),
    );
    if (exactMatch.isNotEmpty) return exactMatch.first.tag;
    final sysLang = sysTag.split(RegExp(r'[-_]')).first.toLowerCase();
    final langMatch = ttsLangs.where(
      (l) => l.tag.split(RegExp(r'[-_]')).first.toLowerCase() == sysLang,
    );
    if (langMatch.isNotEmpty) return langMatch.first.tag;
    if (fallbackToEnglish) {
      final enMatch = ttsLangs.where(
        (l) => l.tag.split(RegExp(r'[-_]')).first.toLowerCase() == 'en',
      );
      if (enMatch.isNotEmpty) return enMatch.first.tag;
      return 'en-US';
    }
    return sysTag;
  }

  /// Display label for currently selected STT locale.
  String get selectedSttDisplayLabel {
    if (selectedSttLocale == 'auto') {
      return '${dict.value('locale_auto')} ($effectiveSttLocale)';
    }
    for (final p in availableSttPacks) {
      if (p.tag == selectedSttLocale) {
        return '${p.displayName} (${p.tag})';
      }
    }
    return selectedSttLocale;
  }

  /// Display label for currently selected TTS locale.
  String get selectedTtsDisplayLabel {
    if (selectedTtsLocale == 'auto') {
      return '${dict.value('locale_auto')} ($effectiveTtsLocale)';
    }
    for (final l in availableTtsLanguages) {
      if (l.tag == selectedTtsLocale) {
        return '${l.displayName} (${l.tag})';
      }
    }
    return selectedTtsLocale;
  }

  /// Whether the active [effectiveSttLocale] has an offline pack installed in Android.
  bool get isActiveSttLocaleOffline {
    final target = effectiveSttLocale.toLowerCase();
    final targetLang = target.split(RegExp(r'[-_]')).first;
    final packs = availableSttPacks;
    if (packs.isEmpty) return capabilities.onDeviceSttAvailable;

    for (final pack in packs) {
      if (pack.tag.toLowerCase() == target && pack.isInstalledOffline) {
        return true;
      }
    }
    for (final pack in packs) {
      if (pack.languageCode == targetLang && pack.isInstalledOffline) {
        return true;
      }
    }
    return false;
  }

  String _t(String key, String fallback) {
    final val = dict.value(key);
    return val == key ? fallback : val;
  }

  /// Whether native TinyASR is ready and has a downloaded pack for [effectiveSttLocale].
  bool get hasTinyAsrForActiveLocale {
    if (!capabilities.tinyAsrNativeReady) return false;
    return _hasDownloadedTinyAsrForLang(effectiveSttLocale);
  }

  /// Whether Silero VAD ONNX model is installed for TinyASR end-of-turn framing.
  bool get isSileroVadReady =>
      capabilities.sileroVadInstalled ||
      modelManager.findById('silero-vad')?.isDownloaded == true;

  /// Whether live STT will use the native offline TinyASR (Whisper Tiny) engine.
  bool get isUsingTinyAsr {
    if (!hasTinyAsrForActiveLocale) return false;
    if (sttBackendMode == 'tiny_asr') return true;
    if (sttBackendMode == 'auto' && !isActiveSttLocaleOffline) return true;
    return false;
  }

  /// Whether live STT will run offline (TinyASR or Android on-device recognizer),
  /// respecting the user's selected [sttBackendMode].
  bool get isUsingOnDeviceStt {
    return switch (sttBackendMode) {
      'online' => false,
      'tiny_asr' => hasTinyAsrForActiveLocale,
      'on_device' => capabilities.onDeviceSttAvailable,
      'default' => capabilities.onDeviceSttAvailable && isActiveSttLocaleOffline,
      _ => (capabilities.onDeviceSttAvailable && isActiveSttLocaleOffline) ||
          hasTinyAsrForActiveLocale,
    };
  }

  /// Explicit status label clarifying which recognizer runs live mic audio.
  String get activeSttEngineLabel {
    if (isUsingTinyAsr) {
      return _t(
        'stt_engine_tiny_asr',
        'Engine: TinyASR Offline (Whisper Tiny)',
      );
    }
    if (isUsingOnDeviceStt) {
      return _t(
        'stt_engine_android_on_device',
        'Engine: Android On-Device SpeechRecognizer',
      );
    }
    return _t(
      'stt_engine_android_system',
      'Engine: Android System SpeechRecognizer',
    );
  }

  /// Secondary detail line describing the active STT engine and VAD mode.
  String get activeSttEngineDetails {
    if (isUsingTinyAsr) {
      return isSileroVadReady
          ? _t(
              'stt_engine_details_tiny_asr_silero',
              'Whisper Tiny + Silero VAD (offline)',
            )
          : _t(
              'stt_engine_details_tiny_asr_energy',
              'Whisper Tiny + Energy VAD (offline)',
            );
    }
    if (isUsingOnDeviceStt) {
      return _t(
        'stt_engine_details_android_on_device',
        'Android on-device offline recognizer',
      );
    }
    return _t(
      'stt_engine_details_android_system',
      'Android system recognizer (online / fallback)',
    );
  }

  /// Inline fallback warning when the selected locale lacks an offline Android pack.
  String? get sttFallbackNotice {
    if (availableSttPacks.isEmpty ||
        isActiveSttLocaleOffline ||
        isUsingTinyAsr) {
      return null;
    }
    return 'No offline Android pack for $effectiveSttLocale — trying system recognizer';
  }

  /// Formats the live voice-test PAIOS loopback prompt for [transcript].
  static String buildPaiosLoopbackPrompt(String transcript) {
    return 'Voice recognition test input: "$transcript". Reply in 1 short '
        'sentence confirming what the user said as a live voice test '
        'acknowledgment. Do NOT offer general help or ask "How can I assist '
        'you?" follow-up questions.';
  }

  Future<void> start({
    bool skipM3xInit = false,
    SharedPreferences? sharedPreferences,
  }) async {
    try {
      _prefs = sharedPreferences ?? await SharedPreferences.getInstance();
      _loadPreferences();

      if (!skipM3xInit) {
        try {
          await M3x.init();
        } catch (e) {
          logger.log('SpeechEngine', 'warning', 'M3x.init failed: $e');
        }
      }

      dict = Dictionary(
        path: 'assets/translations',
        storage: CallbackDictionaryStorage(
          getFn: (key) => _prefs?.get(key),
          putFn: (key, val) async {
            if (val is String) {
              await _prefs?.setString(key, val);
            }
          },
          deleteFn: (key) async {
            await _prefs?.remove(key);
          },
          containsKeyFn: (key) => _prefs?.containsKey(key) ?? false,
        ),
        onRemoteUpdated: genericRefresh,
      );
      await dict.setup(backgroundRefresh: false);

      try {
        _registerMeshTools();
        await mesh.syncDeclaredTools();
        await mesh.startListening();
      } catch (e) {
        logger.log('SpeechEngine', 'warning', 'Mesh setup failed: $e');
      }

      _eventsSub?.cancel();
      _eventsSub = _native.speechEvents.listen(
        handleSpeechEvent,
        onError: (Object err) {
          logger.log('SpeechEvents', 'error', err.toString());
        },
      );

      try {
        await refreshCapabilities();
      } catch (e) {
        lastError = 'Failed to check device speech capabilities: $e';
        logger.log('SpeechEngine', 'error', lastError!);
      }
    } catch (e) {
      lastError = 'Speech Services initialization error: $e';
      logger.log('SpeechEngine', 'error', lastError!);
    } finally {
      appStarted = true;
      logger.log('SpeechEngine', 'info', 'Speech Services initialized');
      notifyListeners();
    }
  }

  void _loadPreferences() {
    final prefs = _prefs;
    if (prefs == null) return;

    final themeRaw = prefs.getString(_prefThemeMode) ?? 'system';
    themeMode = switch (themeRaw) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };

    selectedSttLocale = prefs.getString(_prefSttLocale) ?? 'auto';
    selectedTtsLocale = prefs.getString(_prefTtsLocale) ?? 'auto';
    selectedTtsVoiceName = prefs.getString(_prefTtsVoice) ?? '';
    autoEcho = prefs.getBool(_prefAutoEcho) ?? true;
    askPaiosOnSpeech = prefs.getBool(_prefAskPaios) ?? true;
    fallbackToEnglish = prefs.getBool(_prefFallbackEn) ?? true;
    vadSensitivity = prefs.getString(_prefVad) ?? 'balanced';
    ttsRate = (prefs.getDouble(_prefTtsRate) ?? 1.0).clamp(0.5, 2.0);
    ttsPitch = (prefs.getDouble(_prefTtsPitch) ?? 1.0).clamp(0.6, 1.6);
    sttBackendMode = prefs.getString(_prefSttBackend) ?? 'auto';
  }

  void _registerMeshTools() {
    mesh.registerLocalTool(
      M3xTool(
        name: 'get_speech_capabilities',
        app: 'speech',
        packageName: localPackageId,
        description:
            'Returns microphone, on-device STT, dynamic offline TTS/STT locales, and TinyASR pack status.',
        parameters: const <String, dynamic>{
          'type': 'object',
          'properties': <String, dynamic>{},
        },
        handler: (_) async {
          await refreshCapabilities();
          return <String, dynamic>{
            ...capabilities.toJson(),
            'sttLocales': availableSttPacks.map((e) => e.tag).toList(),
            'ttsLocales': availableTtsLanguages.map((e) => e.tag).toList(),
            'tinyAsrDownloadedPacks': modelManager.packs
                .where((p) => p.isDownloaded)
                .map((p) => p.id)
                .toList(),
            'targetSttLocale': selectedSttLocale,
            'targetTtsLocale': selectedTtsLocale,
            'vadSensitivity': vadSensitivity,
          };
        },
      ),
    );

    mesh.registerLocalTool(
      M3xTool(
        name: 'speak_text',
        app: 'speech',
        packageName: localPackageId,
        description: 'Speaks text aloud via Speech Services offline TTS engine.',
        parameters: const <String, dynamic>{
          'type': 'object',
          'properties': <String, dynamic>{
            'text': <String, dynamic>{'type': 'string'},
            'locale': <String, dynamic>{'type': 'string'},
            'voiceName': <String, dynamic>{'type': 'string'},
            'rate': <String, dynamic>{'type': 'number'},
            'pitch': <String, dynamic>{'type': 'number'},
            'queueFlush': <String, dynamic>{'type': 'boolean'},
            'queueMode': <String, dynamic>{
              'type': 'string',
              'enum': <String>['flush', 'add'],
            },
          },
          'required': <String>['text'],
        },
        handler: (args) async {
          final text = (args['text'] ?? '').toString();
          final locale = (args['locale'] ?? effectiveTtsLocale).toString();
          final rawVoiceName = args['voiceName']?.toString().trim();
          final effectiveVoice = (rawVoiceName != null && rawVoiceName.isNotEmpty)
              ? rawVoiceName
              : (args['locale'] == null ? selectedTtsVoiceName : null);
          final rate = (args['rate'] as num?)?.toDouble() ?? ttsRate;
          final pitch = (args['pitch'] as num?)?.toDouble() ?? ttsPitch;
          final rawQueueMode = args['queueMode']?.toString().trim().toLowerCase();
          final queueFlush = (rawQueueMode != null && rawQueueMode.isNotEmpty)
              ? rawQueueMode != 'add'
              : args['queueFlush'] != false;
          final ok = await _native.speak(
            text: text,
            locale: locale,
            voiceName: effectiveVoice,
            rate: rate,
            pitch: pitch,
            queueFlush: queueFlush,
          );
          return <String, dynamic>{
            'spoken': ok,
            'locale': locale,
            'queueMode': queueFlush ? 'flush' : 'add',
          };
        },
      ),
    );

    mesh.registerLocalTool(
      M3xTool(
        name: 'stop_speaking',
        app: 'speech',
        packageName: localPackageId,
        description: 'Stops active Speech Services TTS playback.',
        parameters: const <String, dynamic>{
          'type': 'object',
          'properties': <String, dynamic>{},
        },
        handler: (_) async {
          final stopped = await _native.stopSpeaking();
          isSpeaking = false;
          notifyListeners();
          return <String, dynamic>{'stopped': stopped};
        },
      ),
    );
  }

  Future<void> refreshCapabilities() async {
    capabilities = await _native.checkCapabilities();
    if (_isDisposed) return;
    if (capabilities.micPermissionGranted) {
      micPermissionDeniedPermanently = false;
    }
    if (capabilities.tinyAsrDir.isNotEmpty) {
      await modelManager.setModelsDirectory(capabilities.tinyAsrDir);
    } else {
      final dir = await _native.getTinyAsrModelsDir();
      if (_isDisposed) return;
      await modelManager.setModelsDirectory(dir);
    }
    notifyListeners();
  }

  Future<bool> requestMicPermission() async {
    final granted = await _native.requestMicPermission();
    await refreshCapabilities();
    if (granted || capabilities.micPermissionGranted) {
      micPermissionDeniedPermanently = false;
    } else {
      micPermissionDeniedPermanently = true;
    }
    notifyListeners();
    return granted;
  }

  Future<bool> openAppSettings() => _native.openAppSettings();

  /// Deletes a downloaded TinyASR / Silero pack on disk and unloads any cached
  /// native model weights so RAM is reclaimed immediately.
  Future<void> deleteTinyAsrPack(String packId) async {
    await modelManager.deletePack(packId);
    await _native.unloadTinyAsrModel();
    await refreshCapabilities();
  }

  void setSttBackendMode(String mode) {
    if (sttBackendMode == mode) return;
    sttBackendMode = mode;
    unawaited(_prefs?.setString(_prefSttBackend, mode));
    notifyListeners();
  }

  Future<void> startListening() async {
    lastError = null;
    sttTraceLog.clear();
    if (!capabilities.micPermissionGranted) {
      final granted = await requestMicPermission();
      if (!granted) {
        lastError = 'Microphone permission was denied.';
        notifyListeners();
        return;
      }
    }

    livePartialText = '';
    _receivedFinalForSession = false;
    isTranscribing = false;
    final locale = effectiveSttLocale;
    final String backend = switch (sttBackendMode) {
      'online' => 'auto',
      'tiny_asr' => 'tiny_asr',
      'auto' => isUsingTinyAsr ? 'tiny_asr' : 'auto',
      _ => sttBackendMode,
    };
    final bool preferOffline = switch (sttBackendMode) {
      'online' => false,
      'on_device' => true,
      'tiny_asr' => true,
      _ => isUsingOnDeviceStt,
    };
    isListening = true;
    notifyListeners();

    var started = false;
    try {
      started = await _native.startListening(
        locale: locale,
        preferOffline: preferOffline,
        partialResults: true,
        backend: backend,
        vadSensitivity: vadSensitivity,
      );
    } catch (e) {
      started = false;
      lastError ??= 'Unable to start speech recognition: $e';
    }
    if (!started) {
      isListening = false;
      isTranscribing = false;
      lastError ??= 'Unable to start speech recognition on this device.';
    }
    logger.log(
      'STT',
      started ? 'info' : 'warning',
      started ? 'Listening started ($locale, $sttBackendMode)' : 'Start failed',
    );
    notifyListeners();
  }

  Future<void> stopListening() async {
    await _native.stopListening();
    isListening = false;
    notifyListeners();
  }

  Future<void> cancelListening() async {
    await _native.cancelListening();
    isListening = false;
    isTranscribing = false;
    livePartialText = '';
    notifyListeners();
  }

  Future<bool> speak(
    String text, {
    String? localeOverride,
    String? voiceNameOverride,
    bool queueFlush = true,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return false;
    isSpeaking = true;
    notifyListeners();

    final targetLocale = localeOverride ?? effectiveTtsLocale;
    String? effectiveVoice = voiceNameOverride;
    if (effectiveVoice == null && selectedTtsVoiceName.isNotEmpty) {
      if (localeOverride == null) {
        effectiveVoice = selectedTtsVoiceName;
      } else {
        final overrideLang =
            localeOverride.split(RegExp(r'[-_]')).first.toLowerCase();
        final selectedVoice = capabilities.ttsVoices
            .where((v) => v.name == selectedTtsVoiceName)
            .firstOrNull;
        final activeLang = (selectedVoice?.language ??
                effectiveTtsLocale.split(RegExp(r'[-_]')).first)
            .toLowerCase();
        if (overrideLang == activeLang) {
          effectiveVoice = selectedTtsVoiceName;
        }
      }
    }
    final ok = await _native.speak(
      text: trimmed,
      locale: targetLocale,
      voiceName: effectiveVoice,
      rate: ttsRate,
      pitch: ttsPitch,
      queueFlush: queueFlush,
    );
    if (!ok) {
      isSpeaking = false;
      previewingVoiceName = null;
      notifyListeners();
    }
    logger.log('TTS', ok ? 'info' : 'warning', 'Speak ($targetLocale): $trimmed');
    return ok;
  }

  /// Speaks a natural sample phrase directly using [voice] without altering
  /// the user's pronouncer text input.
  Future<bool> previewVoice(TtsVoiceInfo voice) async {
    previewingVoiceName = voice.name;
    final sample = samplePhraseForLanguage(voice.language);
    return speak(
      sample,
      localeOverride: voice.localeTag,
      voiceNameOverride: voice.name,
    );
  }

  /// Returns a natural audition phrase for [languageCode].
  static String samplePhraseForLanguage(String languageCode) {
    switch (languageCode.toLowerCase()) {
      case 'uk':
        return 'Привіт! Це перевірка локального синтезу мовлення.';
      case 'hu':
        return 'Szia! Ez a helyi beszédszintézis hangpróbája.';
      case 'pl':
        return 'Cześć! To jest test lokalnej syntezy mowy.';
      case 'de':
        return 'Hallo! Dies ist ein Test der lokalen Sprachausgabe.';
      case 'fr':
        return 'Bonjour ! Ceci est un test de synthèse vocale locale.';
      case 'es':
        return '¡Hola! Esta es una prueba de síntesis de voz local.';
      case 'tr':
        return 'Merhaba! Bu yerel konuşma sentezi testidir.';
      case 'ja':
        return 'こんにちは。音声合成のテストです。';
      case 'zh':
        return '你好！这是本地语音合成测试。';
      default:
        return 'Hello! This is a Speech Services voice preview.';
    }
  }

  Future<void> stopSpeaking() async {
    await _native.stopSpeaking();
    isSpeaking = false;
    previewingVoiceName = null;
    notifyListeners();
  }

  Future<void> echoLastTranscript() async {
    if (finalTranscript.trim().isEmpty) return;
    await speak(finalTranscript);
  }

  /// Processes native STT & TTS events and triggers Auto-Echo / PAIOS loopback.
  Future<void> handleSpeechEvent(Map<String, dynamic> event) async {
    final type = (event['type'] ?? '').toString();
    switch (type) {
      case 'trace':
        final detail = (event['detail'] ?? '').toString().trim();
        if (detail.isNotEmpty) {
          sttTraceLog.add(detail);
          if (sttTraceLog.length > 8) {
            sttTraceLog.removeRange(0, sttTraceLog.length - 8);
          }
          notifyListeners();
        }
        return;
      case 'ready':
        isListening = true;
        isTranscribing = false;
        _receivedFinalForSession = false;
        lastError = null;
        final runtimeEngine = (event['engine'] ?? '').toString().trim();
        if (runtimeEngine.isNotEmpty) {
          lastActiveEngineInfo = runtimeEngine;
        }
        notifyListeners();
        return;
      case 'speech_start':
        isListening = true;
        notifyListeners();
        return;
      case 'rms':
        micRmsDb = (event['rms'] as num?)?.toDouble() ?? -2.0;
        notifyListeners();
        return;
      case 'partial':
        final partial = (event['text'] ?? '').toString();
        if (partial.isNotEmpty) {
          livePartialText = partial;
          notifyListeners();
        }
        return;
      case 'final':
        final text = (event['text'] ?? '').toString().trim();
        _receivedFinalForSession = true;
        isListening = false;
        isTranscribing = false;
        livePartialText = '';
        if (text.isNotEmpty) {
          finalTranscript = text;
          await _processFinalTranscript(text);
        } else {
          notifyListeners();
        }
        return;
      case 'end':
        isListening = false;
        if (!_receivedFinalForSession) {
          isTranscribing = true;
        }
        notifyListeners();
        return;
      case 'error':
        isListening = false;
        isTranscribing = false;
        lastError = (event['message'] ?? 'Speech recognition error').toString();
        logger.log('STT', 'warning', lastError!);
        notifyListeners();
        return;
      case 'tts_start':
        isSpeaking = true;
        notifyListeners();
        return;
      case 'tts_done':
      case 'tts_error':
        isSpeaking = false;
        previewingVoiceName = null;
        if (type == 'tts_error') {
          lastError = (event['message'] ?? 'TTS error').toString();
        }
        notifyListeners();
        return;
      case 'stt_model_download':
        final dlLocale = (event['locale'] ?? '').toString();
        final status = (event['status'] ?? '').toString();
        switch (status) {
          case 'progress':
            downloadingSttLocale = dlLocale;
            sttModelDownloadProgress =
                (event['progress'] as num?)?.toInt() ?? 0;
            sttModelDownloadStatus =
                'Downloading Android offline pack ($dlLocale): $sttModelDownloadProgress%';
            break;
          case 'scheduled':
            downloadingSttLocale = null;
            sttModelDownloadProgress = null;
            sttModelDownloadStatus =
                'Offline pack download scheduled in Android Speech Services ($dlLocale)';
            break;
          case 'success':
            downloadingSttLocale = null;
            sttModelDownloadProgress = null;
            sttModelDownloadStatus =
                'Offline Android STT pack installed ($dlLocale)';
            await refreshCapabilities();
            break;
          case 'error':
            downloadingSttLocale = null;
            sttModelDownloadProgress = null;
            final code = event['code'];
            sttModelDownloadStatus =
                'System STT download failed ($dlLocale, code: $code)';
            break;
        }
        logger.log('STTModel', 'info', sttModelDownloadStatus ?? status);
        notifyListeners();
        return;
    }
  }

  Future<void> _processFinalTranscript(String transcript) async {
    final entry = SpeechTranscriptEntry(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      timestamp: DateTime.now(),
      transcript: transcript,
      locale: effectiveSttLocale,
    );
    history.insert(0, entry);
    if (history.length > 25) {
      history.removeRange(25, history.length);
    }
    notifyListeners();

    final bool canReachPaios =
        capabilities.paiosInstalled || mesh.isSimulationMode;
    if (askPaiosOnSpeech && canReachPaios) {
      await askPaiosForReply(transcript, entryId: entry.id);
    } else if (askPaiosOnSpeech && !canReachPaios) {
      paiosError = 'PAIOS ($paiosPackageId) is not installed on this device.';
      paiosStatusMessage = 'Not installed';
      if (autoEcho) {
        await speak(transcript);
        _markEntrySpoken(entry.id);
      }
      notifyListeners();
    } else if (autoEcho) {
      await speak(transcript);
      _markEntrySpoken(entry.id);
    }
  }

  void _markEntrySpoken(String entryId) {
    final idx = history.indexWhere((e) => e.id == entryId);
    if (idx != -1) {
      history[idx] = history[idx].copyWith(ttsSpoken: true);
    }
  }

  /// Sends [transcript] to PAIOS (`query_local_ai`) over M3x Mesh, stores the
  /// reply, and speaks it aloud via TTS.
  Future<void> askPaiosForReply(String transcript, {String? entryId}) async {
    final clean = transcript.trim();
    if (clean.isEmpty) return;

    isQueryingPaios = true;
    paiosError = null;
    paiosStatusMessage = 'Waiting for PAIOS...';
    notifyListeners();

    final sw = Stopwatch()..start();
    try {
      final res = await mesh
          .callTool(
            paiosPackageId,
            'query_local_ai',
            <String, dynamic>{
              'prompt': buildPaiosLoopbackPrompt(clean),
            },
          )
          .timeout(const Duration(seconds: 18));
      sw.stop();

      if (res.isSuccess && res.result != null) {
        final map = res.result!;
        final reply = (map['response'] ??
                map['reply'] ??
                map['text'] ??
                map['message'] ??
                '')
            .toString()
            .trim();
        if (reply.isNotEmpty) {
          paiosReply = reply;
          paiosError = null;
          paiosStatusMessage = 'Replied in ${sw.elapsedMilliseconds}ms';
          paiosLastPingOnline = true;
          if (entryId != null) {
            final idx = history.indexWhere((e) => e.id == entryId);
            if (idx != -1) {
              history[idx] = history[idx].copyWith(
                paiosReply: reply,
                paiosLatencyMs: sw.elapsedMilliseconds,
                ttsSpoken: true,
              );
            }
          }
          notifyListeners();
          await speak(reply);
          return;
        }
      }

      final errMsg = res.error?.message ?? 'PAIOS returned an empty reply.';
      paiosError = _friendlyPaiosError(errMsg);
      paiosStatusMessage = 'PAIOS error';
      logger.log('PAIOSMesh', 'warning', paiosError!);
    } on TimeoutException {
      paiosError = 'PAIOS mesh request timed out (busy or offline).';
      paiosStatusMessage = 'Timed out';
      logger.log('PAIOSMesh', 'warning', paiosError!);
    } catch (e) {
      paiosError = _friendlyPaiosError(e.toString());
      paiosStatusMessage = 'Error';
      logger.log('PAIOSMesh', 'error', paiosError!);
    } finally {
      isQueryingPaios = false;
      notifyListeners();
    }
  }

  String _friendlyPaiosError(String raw) {
    final lower = raw.toLowerCase();
    if (lower.contains('busy')) {
      return 'PAIOS is currently busy with another request.';
    }
    if (lower.contains('not found') || lower.contains('not installed')) {
      return 'PAIOS ($paiosPackageId) is not installed or unavailable.';
    }
    return raw;
  }

  Future<Map<String, dynamic>> testPaiosConnection() async {
    paiosStatusMessage = 'Checking PAIOS...';
    paiosError = null;
    notifyListeners();

    final status = await mesh.checkAppStatus(paiosPackageId);
    final online = status['online'] == true;
    paiosLastPingOnline = online;
    paiosStatusMessage = online
        ? (status['status']?.toString() ?? 'Online')
        : (status['error']?.toString() ?? 'Offline');
    if (!online) {
      paiosError = paiosStatusMessage;
    }
    logger.log('PAIOSMesh', online ? 'info' : 'warning', paiosStatusMessage);
    notifyListeners();
    return status;
  }

  Future<bool> openPaios() => _native.openPaios();

  Future<bool> openSystemTtsInstall() => _native.openSystemTtsInstall();

  Future<bool> openSystemTtsSettings() => _native.openSystemTtsSettings();

  Future<bool> openSystemSttSettings({String? locale}) =>
      _native.openSystemSttSettings(locale: locale ?? effectiveSttLocale);

  /// Whether the device supports Android 13+ native `SpeechRecognizer.triggerModelDownload`.
  bool get supportsNativeSttModelDownload =>
      capabilities.androidSdkInt == 0 || capabilities.androidSdkInt >= 33;

  /// Returns the matching [SttLanguagePack] for [effectiveSttLocale], if any.
  SttLanguagePack? get selectedSttPack {
    final target = effectiveSttLocale.toLowerCase();
    for (final p in availableSttPacks) {
      if (p.tag.toLowerCase() == target) return p;
    }
    return null;
  }

  /// Triggers Android 13+ `SpeechRecognizer.triggerModelDownload` for [locale].
  Future<bool> triggerSttModelDownload(String locale) async {
    downloadingSttLocale = locale;
    sttModelDownloadProgress = null;
    sttModelDownloadStatus =
        'Requesting Android offline STT pack for $locale...';
    notifyListeners();

    final ok = await _native.triggerSttModelDownload(locale);
    if (!ok) {
      downloadingSttLocale = null;
      sttModelDownloadStatus =
          'System model download unavailable for $locale on this device.';
      notifyListeners();
    }
    logger.log(
      'STTModel',
      ok ? 'info' : 'warning',
      'triggerSttModelDownload($locale) -> $ok',
    );
    return ok;
  }

  // Preference setters
  Future<void> setThemeMode(ThemeMode mode) async {
    themeMode = mode;
    final raw = switch (mode) {
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
      ThemeMode.system => 'system',
    };
    await _prefs?.setString(_prefThemeMode, raw);
    notifyListeners();
  }

  Future<void> setSttLocale(String locale) async {
    selectedSttLocale = locale;
    await _prefs?.setString(_prefSttLocale, locale);
    notifyListeners();
  }

  Future<void> setTtsLocale(String locale) async {
    selectedTtsLocale = locale;
    selectedTtsVoiceName = '';
    await _prefs?.setString(_prefTtsLocale, locale);
    await _prefs?.remove(_prefTtsVoice);
    notifyListeners();
  }

  Future<void> setTtsVoiceName(String voiceName) async {
    selectedTtsVoiceName = voiceName;
    await _prefs?.setString(_prefTtsVoice, voiceName);
    notifyListeners();
  }

  Future<void> setAutoEcho(bool value) async {
    autoEcho = value;
    await _prefs?.setBool(_prefAutoEcho, value);
    notifyListeners();
  }

  Future<void> setAskPaiosOnSpeech(bool value) async {
    askPaiosOnSpeech = value;
    await _prefs?.setBool(_prefAskPaios, value);
    notifyListeners();
  }

  Future<void> setFallbackToEnglish(bool value) async {
    fallbackToEnglish = value;
    await _prefs?.setBool(_prefFallbackEn, value);
    notifyListeners();
  }

  Future<void> setVadSensitivity(String value) async {
    vadSensitivity = value;
    await _prefs?.setString(_prefVad, value);
    notifyListeners();
  }

  Future<void> setTtsRate(double value) async {
    ttsRate = value.clamp(0.5, 2.0);
    await _prefs?.setDouble(_prefTtsRate, ttsRate);
    notifyListeners();
  }

  Future<void> setTtsPitch(double value) async {
    ttsPitch = value.clamp(0.6, 1.6);
    await _prefs?.setDouble(_prefTtsPitch, ttsPitch);
    notifyListeners();
  }

  Future<void> setAppLanguage(String code) async {
    await dict.setLanguage(code);
    notifyListeners();
  }

  Future<void> resetAppLanguage() async {
    await dict.setSystemLanguage();
    notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _eventsSub?.cancel();
    super.dispose();
  }
}
