import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:m3x/m3x.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech/models/speech_models.dart';
import 'package:speech/pages/settings_page.dart';
import 'package:speech/pages/stt_page.dart';
import 'package:speech/pages/tts_page.dart';
import 'package:speech/services/speech_native_gateway.dart';
import 'package:speech/services/tiny_asr_model_manager.dart';
import 'package:speech/speech_engine.dart';
import 'package:speech/widgets/language_picker_dialog.dart';

class FakeSpeechNativeGateway implements SpeechNativeGateway {
  final StreamController<Map<String, dynamic>> _eventsCtrl =
      StreamController<Map<String, dynamic>>.broadcast();

  SpeechCapabilities capabilities;
  final List<String> spokenTexts = <String>[];
  final List<String> spokenLocales = <String>[];
  final List<String?> spokenVoiceNames = <String?>[];
  final List<bool> spokenQueueFlushes = <bool>[];
  final List<bool> preferOfflineHistory = <bool>[];
  final List<String> backendHistory = <String>[];
  final List<String> downloadedSttLocales = <String>[];
  String? lastVadSensitivity;
  bool grantMicPermissionResult = true;
  int openAppSettingsCalls = 0;
  int unloadTinyAsrCalls = 0;
  bool stopSpeakingCalled = false;
  bool stopListeningCalled = false;
  bool openPaiosCalled = false;
  bool openTtsInstallCalled = false;
  bool openTtsSettingsCalled = false;
  bool openSttSettingsCalled = false;

  FakeSpeechNativeGateway({required this.capabilities});

  void emit(Map<String, dynamic> event) => _eventsCtrl.add(event);

  @override
  Stream<Map<String, dynamic>> get speechEvents => _eventsCtrl.stream;

  @override
  Future<SpeechCapabilities> checkCapabilities() async => capabilities;

  @override
  Future<String> getTinyAsrModelsDir() async => capabilities.tinyAsrDir;

  @override
  Future<bool> openPaios() async {
    openPaiosCalled = true;
    return true;
  }

  @override
  Future<bool> openSystemTtsInstall() async {
    openTtsInstallCalled = true;
    return true;
  }

  @override
  Future<bool> openSystemTtsSettings() async {
    openTtsSettingsCalled = true;
    return true;
  }

  @override
  Future<bool> openSystemSttSettings({String? locale}) async {
    openSttSettingsCalled = true;
    return true;
  }

  @override
  Future<bool> triggerSttModelDownload(String locale) async {
    downloadedSttLocales.add(locale);
    return true;
  }

  @override
  Future<bool> openAppSettings() async {
    openAppSettingsCalls++;
    return true;
  }

  @override
  Future<void> unloadTinyAsrModel() async {
    unloadTinyAsrCalls++;
  }

  @override
  Future<bool> requestMicPermission() async {
    if (!grantMicPermissionResult) {
      return false;
    }
    capabilities = SpeechCapabilities(
      micPermissionGranted: true,
      hasMicrophone: capabilities.hasMicrophone,
      sttAvailable: capabilities.sttAvailable,
      onDeviceSttAvailable: capabilities.onDeviceSttAvailable,
      sttLanguages: capabilities.sttLanguages,
      ttsReady: capabilities.ttsReady,
      ttsOfflineLocales: capabilities.ttsOfflineLocales,
      ttsVoices: capabilities.ttsVoices,
      ttsLanguages: capabilities.ttsLanguages,
      paiosInstalled: capabilities.paiosInstalled,
      tinyAsrDir: capabilities.tinyAsrDir,
      tinyAsrFiles: capabilities.tinyAsrFiles,
      androidSdkInt: capabilities.androidSdkInt,
      tinyAsrNativeReady: capabilities.tinyAsrNativeReady,
      sileroVadInstalled: capabilities.sileroVadInstalled,
    );
    return true;
  }

  @override
  Future<bool> speak({
    required String text,
    required String locale,
    String? voiceName,
    required double rate,
    required double pitch,
    required bool queueFlush,
  }) async {
    spokenTexts.add(text);
    spokenLocales.add(locale);
    spokenVoiceNames.add(voiceName);
    spokenQueueFlushes.add(queueFlush);
    return true;
  }

  @override
  Future<bool> startListening({
    required String locale,
    required bool preferOffline,
    required bool partialResults,
    String backend = 'auto',
    String vadSensitivity = 'balanced',
  }) async {
    preferOfflineHistory.add(preferOffline);
    backendHistory.add(backend);
    lastVadSensitivity = vadSensitivity;
    return capabilities.micPermissionGranted;
  }

  @override
  Future<bool> stopListening() async {
    stopListeningCalled = true;
    return true;
  }

  @override
  Future<bool> cancelListening() async => true;

  @override
  Future<bool> stopSpeaking() async {
    stopSpeakingCalled = true;
    return true;
  }

  Future<void> dispose() => _eventsCtrl.close();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempModelsDir;
  late FakeSpeechNativeGateway gateway;
  late SpeechEngine engine;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tempModelsDir =
        await Directory.systemTemp.createTemp('speech_tinyasr_test_');
    gateway = FakeSpeechNativeGateway(
      capabilities: SpeechCapabilities(
        micPermissionGranted: true,
        hasMicrophone: true,
        sttAvailable: true,
        onDeviceSttAvailable: true,
        sttLanguages: const [
          SttLanguagePack(
            tag: 'en-US',
            displayName: 'English',
            hasSystemPack: true,
            isInstalledOffline: true,
          ),
          SttLanguagePack(
            tag: 'fr-FR',
            displayName: 'French — Français',
            hasSystemPack: true,
            isInstalledOffline: true,
          ),
          SttLanguagePack(
            tag: 'ja-JP',
            displayName: 'Japanese — 日本語',
            hasSystemPack: true,
            isInstalledOffline: false,
          ),
          SttLanguagePack(
            tag: 'uk-UA',
            displayName: 'Ukrainian — Українська',
            hasSystemPack: true,
            isInstalledOffline: false,
          ),
        ],
        ttsReady: true,
        ttsOfflineLocales: const ['en-US', 'fr-FR', 'uk-UA'],
        ttsVoices: const [
          TtsVoiceInfo(
            name: 'en-us-x-tpf-local',
            localeTag: 'en-US',
            displayName: 'English',
            language: 'en',
            isOffline: true,
            quality: 400,
          ),
          TtsVoiceInfo(
            name: 'en-us-x-tpf-network',
            localeTag: 'en-US',
            displayName: 'English',
            language: 'en',
            isOffline: false,
            quality: 400,
          ),
          TtsVoiceInfo(
            name: 'en-US-language',
            localeTag: 'en-US',
            displayName: 'English',
            language: 'en',
            isOffline: true,
            quality: 300,
          ),
          TtsVoiceInfo(
            name: 'fr-fr-x-fra-local',
            localeTag: 'fr-FR',
            displayName: 'French — Français',
            language: 'fr',
            isOffline: true,
            quality: 400,
          ),
          TtsVoiceInfo(
            name: 'uk-ua-x-ukr-local',
            localeTag: 'uk-UA',
            displayName: 'Ukrainian — Українська',
            language: 'uk',
            isOffline: true,
            quality: 400,
          ),
        ],
        ttsLanguages: const [
          TtsLanguageSummary(
            tag: 'en-US',
            displayName: 'English',
            isOfflineReady: true,
            voiceCount: 3,
            defaultVoiceName: 'en-us-x-tpf-local',
          ),
          TtsLanguageSummary(
            tag: 'fr-FR',
            displayName: 'French — Français',
            isOfflineReady: true,
            voiceCount: 1,
            defaultVoiceName: 'fr-fr-x-fra-local',
          ),
          TtsLanguageSummary(
            tag: 'uk-UA',
            displayName: 'Ukrainian — Українська',
            isOfflineReady: true,
            voiceCount: 1,
            defaultVoiceName: 'uk-ua-x-ukr-local',
          ),
        ],
        paiosInstalled: true,
        tinyAsrDir: tempModelsDir.path,
        androidSdkInt: 35,
      ),
    );
    final mesh = M3xMeshClient(
      localAppId: SpeechEngine.localPackageId,
      enableSimulation: true,
    );
    engine = SpeechEngine(
      nativeGateway: gateway,
      meshClient: mesh,
    );
    await engine.start(skipM3xInit: true);
  });

  tearDown(() async {
    engine.dispose();
    await gateway.dispose();
    if (await tempModelsDir.exists()) {
      await tempModelsDir.delete(recursive: true);
    }
  });

  test('SpeechEngine handles STT partial -> final -> PAIOS loopback -> TTS',
      () async {
    await engine.startListening();
    expect(engine.isListening, isTrue);

    await engine.handleSpeechEvent(<String, dynamic>{
      'type': 'rms',
      'rms': 6.0,
    });
    expect(engine.normalizedRmsLevel, greaterThan(0.5));

    await engine.handleSpeechEvent(<String, dynamic>{
      'type': 'partial',
      'text': 'Hello PAIOS',
    });
    expect(engine.livePartialText, 'Hello PAIOS');

    await engine.handleSpeechEvent(<String, dynamic>{
      'type': 'final',
      'text': 'What time is it?',
    });

    expect(engine.isListening, isFalse);
    expect(engine.livePartialText, isEmpty);
    expect(engine.finalTranscript, 'What time is it?');
    expect(engine.paiosReply, contains('What time is it?'));
    expect(gateway.spokenTexts, isNotEmpty);
    expect(gateway.spokenTexts.last, engine.paiosReply);
    expect(engine.history.length, 1);
  });

  test('buildPaiosLoopbackPrompt confirms live voice test without follow-ups',
      () {
    final prompt = SpeechEngine.buildPaiosLoopbackPrompt('Mic check');
    expect(prompt, startsWith('Voice recognition test input: "Mic check".'));
    expect(prompt, contains('live voice test acknowledgment'));
    expect(prompt, contains('Do NOT offer general help'));
    expect(prompt.toLowerCase(), isNot(contains('hearing you loud and clear')));
  });

  test('Active STT engine reflects offline vs system fallback cleanly', () async {
    await engine.setSttLocale('en-US');
    expect(engine.isUsingOnDeviceStt, isTrue);
    expect(
      engine.activeSttEngineLabel,
      'Engine: Android On-Device SpeechRecognizer',
    );
    expect(engine.sttFallbackNotice, isNull);
    await engine.startListening();
    expect(gateway.preferOfflineHistory.last, isTrue);

    await engine.setSttLocale('uk-UA');
    expect(engine.isUsingOnDeviceStt, isFalse);
    expect(
      engine.activeSttEngineLabel,
      'Engine: Android System SpeechRecognizer',
    );
    expect(
      engine.sttFallbackNotice,
      'No offline Android pack for uk-UA — trying system recognizer',
    );
    await engine.startListening();
    expect(gateway.preferOfflineHistory.last, isFalse);

    // Backend mode overrides and trace log handling
    engine.setSttBackendMode('on_device');
    await engine.startListening();
    expect(gateway.backendHistory.last, 'on_device');
    expect(gateway.preferOfflineHistory.last, isTrue);

    engine.setSttBackendMode('default');
    await engine.startListening();
    expect(gateway.backendHistory.last, 'default');

    engine.setSttBackendMode('online');
    await engine.startListening();
    expect(gateway.backendHistory.last, 'auto');
    expect(gateway.preferOfflineHistory.last, isFalse);

    for (var i = 1; i <= 10; i++) {
      await engine.handleSpeechEvent(<String, dynamic>{
        'type': 'trace',
        'detail': 'ev$i',
      });
    }
    expect(engine.sttTraceLog.length, 8);
    expect(engine.sttTraceLog.first, 'ev3');
    expect(engine.sttTraceLog.last, 'ev10');

    await engine.startListening();
    expect(engine.sttTraceLog, isEmpty);
  });

  test(
      'speak() preserves selectedTtsVoiceName for same-language sample chips and filters network/alias voices',
      () async {
    // 5 total voices -> 2 hidden ('en-us-x-tpf-network' + 'en-US-language')
    expect(engine.availableTtsVoicesForSelection.length, 5);
    expect(engine.offlinePrimaryTtsVoices.length, 3);
    expect(engine.hiddenNetworkAndAliasVoiceCount, 2);

    await engine.setTtsLocale('en-US');
    await engine.setTtsVoiceName('en-us-x-tpf-local');

    // Same-language sample chip preserves selectedTtsVoiceName
    await engine.speak(
      'Testing Speech Services, one two three!',
      localeOverride: 'en-US',
    );
    expect(gateway.spokenVoiceNames.last, 'en-us-x-tpf-local');

    // Cross-language sample chip does NOT force English speaker on Ukrainian
    await engine.speak(
      'Привіт!',
      localeOverride: 'uk-UA',
    );
    expect(gateway.spokenVoiceNames.last, isNull);
  });

  test('triggerSttModelDownload invokes native bridge and updates download status',
      () async {
    await engine.setSttLocale('uk-UA');
    expect(engine.selectedSttPack?.isInstalledOffline, isFalse);

    final ok = await engine.triggerSttModelDownload('uk-UA');
    expect(ok, isTrue);
    expect(gateway.downloadedSttLocales, ['uk-UA']);

    await engine.handleSpeechEvent(<String, dynamic>{
      'type': 'stt_model_download',
      'locale': 'uk-UA',
      'status': 'progress',
      'progress': 60,
    });
    expect(engine.sttModelDownloadProgress, 60);
    expect(engine.sttModelDownloadStatus, contains('60%'));

    await engine.handleSpeechEvent(<String, dynamic>{
      'type': 'stt_model_download',
      'locale': 'uk-UA',
      'status': 'success',
    });
    expect(engine.downloadingSttLocale, isNull);
    expect(engine.sttModelDownloadStatus, contains('installed'));
  });

  test('SpeechEngine Auto-Echo speaks transcript directly when Ask PAIOS is off',
      () async {
    await engine.setAskPaiosOnSpeech(false);
    await engine.setAutoEcho(true);

    await engine.handleSpeechEvent(<String, dynamic>{
      'type': 'final',
      'text': 'Testing auto echo',
    });

    expect(gateway.spokenTexts, ['Testing auto echo']);
  });

  test('Local M3xMesh tools expose capabilities, speak_text, and stop_speaking',
      () async {
    final tools = await engine.mesh.queryTools(SpeechEngine.localPackageId);
    expect(
      tools.map((t) => t.name),
      containsAll(<String>[
        'get_speech_capabilities',
        'speak_text',
        'stop_speaking',
      ]),
    );

    final capsRes = await engine.mesh.callTool(
      SpeechEngine.localPackageId,
      'get_speech_capabilities',
      const <String, dynamic>{},
    );
    expect(capsRes.isSuccess, isTrue);
    expect(capsRes.result?['sttLocales'], contains('fr-FR'));
    expect(capsRes.result?['ttsLocales'], contains('fr-FR'));

    final speakRes = await engine.mesh.callTool(
      SpeechEngine.localPackageId,
      'speak_text',
      <String, dynamic>{
        'text': 'Mesh speak test',
        'locale': 'fr-FR',
        'voiceName': 'fr-fr-x-fra-local',
        'queueMode': 'add',
      },
    );
    expect(speakRes.isSuccess, isTrue);
    expect(speakRes.result?['queueMode'], 'add');
    expect(gateway.spokenTexts, contains('Mesh speak test'));
    expect(gateway.spokenVoiceNames.last, 'fr-fr-x-fra-local');
    expect(gateway.spokenQueueFlushes.last, isFalse);

    final flushRes = await engine.mesh.callTool(
      SpeechEngine.localPackageId,
      'speak_text',
      <String, dynamic>{
        'text': 'Mesh flush test',
        'locale': 'en-US',
        'queueMode': 'flush',
      },
    );
    expect(flushRes.isSuccess, isTrue);
    expect(flushRes.result?['queueMode'], 'flush');
    expect(gateway.spokenQueueFlushes.last, isTrue);

    final stopRes = await engine.mesh.callTool(
      SpeechEngine.localPackageId,
      'stop_speaking',
      const <String, dynamic>{},
    );
    expect(stopRes.isSuccess, isTrue);
    expect(gateway.stopSpeakingCalled, isTrue);
  });

  test('SpeechCapabilities parses tinyAsrNativeReady and sileroVadInstalled',
      () {
    final caps = SpeechCapabilities.fromMap(<String, dynamic>{
      'micPermissionGranted': true,
      'tinyAsrNativeReady': true,
      'sileroVadInstalled': true,
    });
    expect(caps.tinyAsrNativeReady, isTrue);
    expect(caps.sileroVadInstalled, isTrue);

    final json = caps.toJson();
    expect(json['tinyAsrNativeReady'], isTrue);
    expect(json['sileroVadInstalled'], isTrue);
  });

  test(
      'TinyASR pack sets hasTinyAsrPack without faking Android offline and routes across sttBackendMode',
      () async {
    final ukPack = engine.modelManager.findById('tinyasr-uk')!;
    final ukFile = File(
      '${tempModelsDir.path}${Platform.pathSeparator}${ukPack.filename}',
    );
    await ukFile.writeAsBytes(List<int>.filled(ukPack.expectedMinBytes + 16, 3));

    gateway.capabilities = SpeechCapabilities(
      micPermissionGranted: true,
      hasMicrophone: true,
      sttAvailable: true,
      onDeviceSttAvailable: true,
      sttLanguages: gateway.capabilities.sttLanguages,
      ttsReady: true,
      ttsOfflineLocales: gateway.capabilities.ttsOfflineLocales,
      ttsVoices: gateway.capabilities.ttsVoices,
      ttsLanguages: gateway.capabilities.ttsLanguages,
      paiosInstalled: true,
      tinyAsrDir: tempModelsDir.path,
      androidSdkInt: 35,
      tinyAsrNativeReady: true,
      sileroVadInstalled: true,
    );
    await engine.refreshCapabilities();

    // Downloaded TinyASR pack must NOT falsely mark Android isInstalledOffline
    final ukSttPack =
        engine.availableSttPacks.firstWhere((p) => p.tag == 'uk-UA');
    expect(ukSttPack.hasTinyAsrPack, isTrue);
    expect(ukSttPack.isInstalledOffline, isFalse);

    // Locale without Android offline pack (uk-UA) routes to TinyASR in auto & tiny_asr
    await engine.setSttLocale('uk-UA');
    expect(engine.hasTinyAsrForActiveLocale, isTrue);
    expect(engine.isSileroVadReady, isTrue);

    engine.setSttBackendMode('auto');
    expect(engine.isUsingTinyAsr, isTrue);
    expect(engine.isUsingOnDeviceStt, isTrue);
    expect(engine.sttFallbackNotice, isNull);
    expect(engine.activeSttEngineLabel, contains('TinyASR'));
    expect(engine.activeSttEngineDetails, contains('Silero VAD'));

    engine.setSttBackendMode('tiny_asr');
    expect(engine.isUsingTinyAsr, isTrue);
    expect(engine.isUsingOnDeviceStt, isTrue);
    await engine.startListening();
    expect(gateway.backendHistory.last, 'tiny_asr');
    expect(gateway.preferOfflineHistory.last, isTrue);

    engine.setSttBackendMode('on_device');
    expect(engine.isUsingTinyAsr, isFalse);
    expect(engine.isUsingOnDeviceStt, isTrue);

    engine.setSttBackendMode('online');
    expect(engine.isUsingTinyAsr, isFalse);
    expect(engine.isUsingOnDeviceStt, isFalse);

    // Locale with Android offline pack (en-US): auto prefers Android on-device,
    // tiny_asr forces TinyASR, on_device uses Android, online disables offline.
    await engine.setSttLocale('en-US');
    engine.setSttBackendMode('auto');
    expect(engine.isUsingTinyAsr, isFalse);
    expect(engine.isUsingOnDeviceStt, isTrue);

    engine.setSttBackendMode('tiny_asr');
    expect(engine.isUsingTinyAsr, isTrue);
    expect(engine.isUsingOnDeviceStt, isTrue);

    engine.setSttBackendMode('on_device');
    expect(engine.isUsingTinyAsr, isFalse);
    expect(engine.isUsingOnDeviceStt, isTrue);

    engine.setSttBackendMode('online');
    expect(engine.isUsingTinyAsr, isFalse);
    expect(engine.isUsingOnDeviceStt, isFalse);
  });

  test(
      'isTranscribing toggles true on end event and resets on final, error, and cancelListening',
      () async {
    await engine.setAskPaiosOnSpeech(false);
    await engine.setAutoEcho(false);

    // end -> final
    await engine.startListening();
    expect(engine.isListening, isTrue);
    expect(engine.isTranscribing, isFalse);

    await engine.handleSpeechEvent(<String, dynamic>{'type': 'end'});
    expect(engine.isListening, isFalse);
    expect(engine.isTranscribing, isTrue);

    await engine.handleSpeechEvent(<String, dynamic>{
      'type': 'final',
      'text': 'Transcribed utterance',
    });
    expect(engine.isTranscribing, isFalse);
    expect(engine.isListening, isFalse);

    // end -> error
    await engine.startListening();
    await engine.handleSpeechEvent(<String, dynamic>{'type': 'end'});
    expect(engine.isTranscribing, isTrue);

    await engine.handleSpeechEvent(<String, dynamic>{
      'type': 'error',
      'message': 'Recognition error',
    });
    expect(engine.isTranscribing, isFalse);
    expect(engine.isListening, isFalse);

    // end -> cancelListening
    await engine.startListening();
    await engine.handleSpeechEvent(<String, dynamic>{'type': 'end'});
    expect(engine.isTranscribing, isTrue);

    await engine.cancelListening();
    expect(engine.isTranscribing, isFalse);
    expect(engine.isListening, isFalse);
  });

  test('vadSensitivity is forwarded to nativeGateway.startListening', () async {
    await engine.startListening();
    expect(gateway.lastVadSensitivity, 'balanced');

    await engine.setVadSensitivity('high');
    await engine.startListening();
    expect(gateway.lastVadSensitivity, 'high');

    await engine.setVadSensitivity('low');
    await engine.startListening();
    expect(gateway.lastVadSensitivity, 'low');
  });

  test('deleteTinyAsrPack removes pack on disk and unloads native model',
      () async {
    final enPack = engine.modelManager.findById('tinyasr-en')!;
    final enFile = File(
      '${tempModelsDir.path}${Platform.pathSeparator}${enPack.filename}',
    );
    await enFile.writeAsBytes(List<int>.filled(enPack.expectedMinBytes + 16, 5));

    await engine.refreshCapabilities();
    expect(enPack.isDownloaded, isTrue);
    expect(await enFile.exists(), isTrue);

    await engine.deleteTinyAsrPack('tinyasr-en');
    expect(enPack.isDownloaded, isFalse);
    expect(await enFile.exists(), isFalse);
    expect(gateway.unloadTinyAsrCalls, 1);
  });

  test('micPermissionDeniedPermanently tracks denial and openAppSettings delegates',
      () async {
    gateway.capabilities = SpeechCapabilities(
      micPermissionGranted: false,
      hasMicrophone: true,
      sttAvailable: true,
      onDeviceSttAvailable: true,
      tinyAsrDir: tempModelsDir.path,
    );
    gateway.grantMicPermissionResult = false;
    await engine.refreshCapabilities();

    final denied = await engine.requestMicPermission();
    expect(denied, isFalse);
    expect(engine.micPermissionDeniedPermanently, isTrue);

    final opened = await engine.openAppSettings();
    expect(opened, isTrue);
    expect(gateway.openAppSettingsCalls, 1);

    gateway.grantMicPermissionResult = true;
    final granted = await engine.requestMicPermission();
    expect(granted, isTrue);
    expect(engine.micPermissionDeniedPermanently, isFalse);
  });

  test('Translation files en.json and uk.json have identical key sets', () async {
    final enRaw = await File('assets/translations/en.json').readAsString();
    final ukRaw = await File('assets/translations/uk.json').readAsString();

    final enDecoded = jsonDecode(enRaw);
    final ukDecoded = jsonDecode(ukRaw);
    expect(enDecoded, isA<Map<String, dynamic>>());
    expect(ukDecoded, isA<Map<String, dynamic>>());

    final enKeys = (enDecoded as Map<String, dynamic>).keys.toSet();
    final ukKeys = (ukDecoded as Map<String, dynamic>).keys.toSet();
    expect(enKeys, isNotEmpty);
    expect(ukKeys, equals(enKeys));
  });

  test('TinyAsrModelManager scans and deletes downloaded packs on disk',
      () async {
    int notifications = 0;
    final manager = TinyAsrModelManager(
      notifyEngine: () => notifications++,
      initialDirPath: tempModelsDir.path,
    );

    await manager.scanInstalledPacks();
    expect(manager.downloadedCount, 0);

    final vadPack = manager.findById('silero-vad')!;
    final vadFile = File(
      '${tempModelsDir.path}${Platform.pathSeparator}${vadPack.filename}',
    );
    await vadFile
        .writeAsBytes(List<int>.filled(vadPack.expectedMinBytes + 16, 7));

    await manager.scanInstalledPacks();
    expect(manager.downloadedCount, 1);
    expect(vadPack.isDownloaded, isTrue);
    expect(notifications, greaterThan(0));

    await manager.deletePack('silero-vad');
    expect(manager.downloadedCount, 0);
    expect(await vadFile.exists(), isFalse);
  });

  testWidgets(
      'STT engine banner, TinyASR offline models section, TTS voice filtering & audition, and Settings render cleanly',
      (WidgetTester tester) async {
    Widget wrapPage(Widget page) {
      return ChangeNotifierProvider<SpeechEngine>.value(
        value: engine,
        child: MaterialApp(
          theme: M3xTheme.buildTheme(brightness: Brightness.light),
          home: page,
        ),
      );
    }

    // 1. STT Tab
    await tester.pumpWidget(wrapPage(const SttPage()));
    await tester.pumpAndSettle();
    expect(
      find.text(engine.activeSttEngineLabel),
      findsOneWidget,
    );
    expect(
      find.text('Preview Storage Only (v0.2 JNI Coming Soon)'),
      findsNothing,
    );
    expect(
      find.text(engine.dict.value('models_tinyasr_header')),
      findsOneWidget,
    );
    expect(find.text('English TinyASR (en)'), findsOneWidget);
    expect(
      find.byTooltip(engine.dict.value('stt_start_tooltip')),
      findsOneWidget,
    );

    // 2. TTS Tab: hides network/alias voices by default, shows toggle chip
    await tester.pumpWidget(wrapPage(const TtsPage()));
    await tester.pumpAndSettle();
    expect(find.textContaining('en-us-x-tpf-local'), findsOneWidget);
    expect(find.textContaining('en-us-x-tpf-network'), findsNothing);
    expect(find.textContaining('en-US-language'), findsNothing);
    expect(find.text('Show network & alias voices (+2)'), findsOneWidget);

    // Toggle network & alias voices on
    await tester.ensureVisible(find.text('Show network & alias voices (+2)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show network & alias voices (+2)'));
    await tester.pumpAndSettle();
    expect(find.textContaining('en-us-x-tpf-network'), findsOneWidget);
    expect(find.textContaining('en-US-language'), findsOneWidget);

    // Audition French voice directly via Play button
    final auditionBtns = find.byTooltip(engine.dict.value('tts_audition_tooltip'));
    expect(auditionBtns, findsNWidgets(5));
    await tester.ensureVisible(auditionBtns.at(3));
    await tester.pumpAndSettle();
    await tester.tap(auditionBtns.at(3));
    await tester.pump();
    expect(gateway.spokenVoiceNames.last, 'fr-fr-x-fra-local');
    expect(gateway.spokenLocales.last, 'fr-FR');

    // 3. Settings Tab
    await tester.pumpWidget(wrapPage(const SettingsPage()));
    await tester.pumpAndSettle();
    expect(find.text(engine.dict.value('tab_settings')), findsWidgets);
    expect(find.text(engine.dict.value('settings_behavior')), findsOneWidget);
    expect(find.text(engine.dict.value('settings_fallback_en')), findsOneWidget);
  });

  testWidgets('SearchableLanguagePickerDialog groups and filters entries live',
      (WidgetTester tester) async {
    String? picked;
    await tester.pumpWidget(
      MaterialApp(
        theme: M3xTheme.buildTheme(brightness: Brightness.light),
        home: Builder(
          builder: (ctx) => Scaffold(
            body: ElevatedButton(
              onPressed: () async {
                picked = await SearchableLanguagePickerDialog.show(
                  context: ctx,
                  title: 'Pick Language',
                  currentValue: 'auto',
                  autoEntry: const LanguagePickerEntry(
                    value: 'auto',
                    title: 'Auto / System Default',
                  ),
                  entries: const [
                    LanguagePickerEntry(
                      value: 'uk-UA',
                      title: 'Ukrainian — Українська (uk-UA)',
                      subtitle: 'Offline Ready',
                      group: 'Installed / Offline Ready',
                    ),
                    LanguagePickerEntry(
                      value: 'ja-JP',
                      title: 'Japanese — 日本語 (ja-JP)',
                      subtitle: 'Android STT',
                      group: 'Downloadable / Network',
                    ),
                  ],
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Installed / Offline Ready (1)'), findsOneWidget);
    expect(find.text('Downloadable / Network (1)'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'ja-JP');
    await tester.pumpAndSettle();
    expect(find.text('Ukrainian — Українська (uk-UA)'), findsNothing);
    expect(find.text('Japanese — 日本語 (ja-JP)'), findsOneWidget);

    await tester.tap(find.text('Japanese — 日本語 (ja-JP)'));
    await tester.pumpAndSettle();
    expect(picked, 'ja-JP');
  });
}
