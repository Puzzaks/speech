/// Descriptor for an Android Speech-to-Text language pack.
class SttLanguagePack {
  final String tag;
  final String displayName;
  final bool hasSystemPack;
  final bool isInstalledOffline;
  final bool hasTinyAsrPack;

  const SttLanguagePack({
    required this.tag,
    required this.displayName,
    this.hasSystemPack = false,
    this.isInstalledOffline = false,
    this.hasTinyAsrPack = false,
  });

  factory SttLanguagePack.fromMap(Map<dynamic, dynamic> map) {
    final tag = (map['tag'] ?? '').toString();
    final display = (map['displayName'] ?? tag).toString();
    return SttLanguagePack(
      tag: tag,
      displayName: display.isNotEmpty ? display : tag,
      hasSystemPack: map['hasSystemPack'] == true,
      isInstalledOffline: map['isInstalledOffline'] == true,
      hasTinyAsrPack: map['hasTinyAsrPack'] == true,
    );
  }

  String get languageCode => tag.split(RegExp(r'[-_]')).first.toLowerCase();
}

/// Descriptor for an available Android TextToSpeech voice.
class TtsVoiceInfo {
  final String name;
  final String localeTag;
  final String displayName;
  final String language;
  final bool isOffline;
  final int quality;

  const TtsVoiceInfo({
    required this.name,
    required this.localeTag,
    required this.displayName,
    required this.language,
    required this.isOffline,
    required this.quality,
  });

  factory TtsVoiceInfo.fromMap(Map<dynamic, dynamic> map) {
    final localeTag = (map['localeTag'] ?? map['locale'] ?? '').toString();
    final displayName = (map['displayName'] ?? localeTag).toString();
    return TtsVoiceInfo(
      name: (map['name'] ?? '').toString(),
      localeTag: localeTag,
      displayName: displayName.isNotEmpty ? displayName : localeTag,
      language: (map['language'] ?? '').toString(),
      isOffline: map['isOffline'] ?? (map['offline'] == true),
      quality: (map['quality'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Aggregated per-locale summary of installed Android TTS voices.
class TtsLanguageSummary {
  final String tag;
  final String displayName;
  final bool isOfflineReady;
  final int voiceCount;
  final String defaultVoiceName;

  const TtsLanguageSummary({
    required this.tag,
    required this.displayName,
    this.isOfflineReady = false,
    this.voiceCount = 0,
    this.defaultVoiceName = '',
  });

  factory TtsLanguageSummary.fromMap(Map<dynamic, dynamic> map) {
    final tag = (map['tag'] ?? '').toString();
    final display = (map['displayName'] ?? tag).toString();
    return TtsLanguageSummary(
      tag: tag,
      displayName: display.isNotEmpty ? display : tag,
      isOfflineReady: map['isOfflineReady'] == true,
      voiceCount: (map['voiceCount'] as num?)?.toInt() ?? 0,
      defaultVoiceName: (map['defaultVoiceName'] ?? '').toString(),
    );
  }
}

/// Live hardware, OS speech service, TinyASR disk, and PAIOS Mesh capabilities.
class SpeechCapabilities {
  final bool micPermissionGranted;
  final bool hasMicrophone;
  final bool sttAvailable;
  final bool onDeviceSttAvailable;
  final String? preferredSttLocale;
  final List<SttLanguagePack> sttLanguages;
  final bool ttsReady;
  final bool ttsInitFailed;
  final List<String> ttsOfflineLocales;
  final List<TtsVoiceInfo> ttsVoices;
  final List<TtsLanguageSummary> ttsLanguages;
  final bool paiosInstalled;
  final String tinyAsrDir;
  final Map<String, int> tinyAsrFiles;
  final int androidSdkInt;
  final bool tinyAsrNativeReady;
  final bool sileroVadInstalled;

  static const SpeechCapabilities empty = SpeechCapabilities();

  const SpeechCapabilities({
    this.micPermissionGranted = false,
    this.hasMicrophone = true,
    this.sttAvailable = false,
    this.onDeviceSttAvailable = false,
    this.preferredSttLocale,
    this.sttLanguages = const <SttLanguagePack>[],
    this.ttsReady = false,
    this.ttsInitFailed = false,
    this.ttsOfflineLocales = const <String>[],
    this.ttsVoices = const <TtsVoiceInfo>[],
    this.ttsLanguages = const <TtsLanguageSummary>[],
    this.paiosInstalled = false,
    this.tinyAsrDir = '',
    this.tinyAsrFiles = const <String, int>{},
    this.androidSdkInt = 0,
    this.tinyAsrNativeReady = false,
    this.sileroVadInstalled = false,
  });

  factory SpeechCapabilities.fromMap(Map<dynamic, dynamic> map) {
    final rawSttLangs = map['sttLanguages'];
    final List<SttLanguagePack> sttLangs = rawSttLangs is List
        ? rawSttLangs.whereType<Map>().map(SttLanguagePack.fromMap).toList()
        : const <SttLanguagePack>[];

    final rawLocales = map['ttsOfflineLocales'];
    final List<String> locales = rawLocales is List
        ? rawLocales.map((e) => e.toString()).toList()
        : const <String>[];

    final rawVoices = map['ttsVoices'];
    final List<TtsVoiceInfo> voices = rawVoices is List
        ? rawVoices.whereType<Map>().map(TtsVoiceInfo.fromMap).toList()
        : const <TtsVoiceInfo>[];

    final rawTtsLangs = map['ttsLanguages'];
    final List<TtsLanguageSummary> ttsLangs = rawTtsLangs is List
        ? rawTtsLangs.whereType<Map>().map(TtsLanguageSummary.fromMap).toList()
        : const <TtsLanguageSummary>[];

    final rawFiles = map['tinyAsrFiles'];
    final Map<String, int> files = <String, int>{};
    if (rawFiles is Map) {
      rawFiles.forEach((key, value) {
        files[key.toString()] = (value as num?)?.toInt() ?? 0;
      });
    }

    return SpeechCapabilities(
      micPermissionGranted: map['micPermissionGranted'] == true,
      hasMicrophone: map['hasMicrophone'] != false,
      sttAvailable: map['sttAvailable'] == true,
      onDeviceSttAvailable: map['onDeviceSttAvailable'] == true,
      preferredSttLocale: map['preferredSttLocale']?.toString(),
      sttLanguages: sttLangs,
      ttsReady: map['ttsReady'] == true,
      ttsInitFailed: map['ttsInitFailed'] == true,
      ttsOfflineLocales: locales,
      ttsVoices: voices,
      ttsLanguages: ttsLangs,
      paiosInstalled: map['paiosInstalled'] == true,
      tinyAsrDir: (map['tinyAsrDir'] ?? '').toString(),
      tinyAsrFiles: files,
      androidSdkInt: (map['androidSdkInt'] as num?)?.toInt() ?? 0,
      tinyAsrNativeReady: map['tinyAsrNativeReady'] == true,
      sileroVadInstalled: map['sileroVadInstalled'] == true,
    );
  }

  Map<String, dynamic> toMap() => toJson();

  Map<String, dynamic> toJson() => <String, dynamic>{
        'micPermissionGranted': micPermissionGranted,
        'hasMicrophone': hasMicrophone,
        'sttAvailable': sttAvailable,
        'onDeviceSttAvailable': onDeviceSttAvailable,
        'preferredSttLocale': preferredSttLocale,
        'sttLanguageCount': sttLanguages.length,
        'ttsReady': ttsReady,
        'ttsInitFailed': ttsInitFailed,
        'ttsOfflineLocales': ttsOfflineLocales,
        'ttsVoiceCount': ttsVoices.length,
        'ttsLanguageCount': ttsLanguages.length,
        'paiosInstalled': paiosInstalled,
        'tinyAsrDir': tinyAsrDir,
        'tinyAsrFileCount': tinyAsrFiles.length,
        'androidSdkInt': androidSdkInt,
        'tinyAsrNativeReady': tinyAsrNativeReady,
        'sileroVadInstalled': sileroVadInstalled,
      };
}

/// Downloadable TinyASR / Silero VAD pack metadata & runtime status.
class TinyAsrModelPack {
  final String id;
  final String title;
  final String localeCode;
  final String description;
  final String filename;
  final String downloadUrl;
  final int expectedSizeBytes;
  final int expectedMinBytes;

  bool isDownloaded;
  int localSizeBytes;
  bool isDownloading;
  double downloadProgress;
  String? errorMessage;

  TinyAsrModelPack({
    required this.id,
    required this.title,
    required this.localeCode,
    required this.description,
    required this.filename,
    required this.downloadUrl,
    required this.expectedSizeBytes,
    required this.expectedMinBytes,
    this.isDownloaded = false,
    this.localSizeBytes = 0,
    this.isDownloading = false,
    this.downloadProgress = 0.0,
    this.errorMessage,
  });
}

/// Recorded loopback / recognition entry shown in the Voice Preview history.
class SpeechTranscriptEntry {
  final String id;
  final DateTime timestamp;
  final String transcript;
  final String locale;
  final String? paiosReply;
  final String? paiosError;
  final bool ttsSpoken;
  final int? paiosLatencyMs;

  const SpeechTranscriptEntry({
    required this.id,
    required this.timestamp,
    required this.transcript,
    required this.locale,
    this.paiosReply,
    this.paiosError,
    this.ttsSpoken = false,
    this.paiosLatencyMs,
  });

  SpeechTranscriptEntry copyWith({
    String? paiosReply,
    String? paiosError,
    bool? ttsSpoken,
    int? paiosLatencyMs,
  }) {
    return SpeechTranscriptEntry(
      id: id,
      timestamp: timestamp,
      transcript: transcript,
      locale: locale,
      paiosReply: paiosReply ?? this.paiosReply,
      paiosError: paiosError,
      ttsSpoken: ttsSpoken ?? this.ttsSpoken,
      paiosLatencyMs: paiosLatencyMs ?? this.paiosLatencyMs,
    );
  }
}
