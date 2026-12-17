import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/speech_models.dart';

/// Abstraction over the Android native bridge (`page.puzzak.speech/native`
/// and `page.puzzak.speech/stt_events`) so tests can run cleanly offline.
abstract class SpeechNativeGateway {
  Stream<Map<String, dynamic>> get speechEvents;

  Future<SpeechCapabilities> checkCapabilities();
  Future<bool> requestMicPermission();
  Future<bool> startListening({
    required String locale,
    required bool preferOffline,
    required bool partialResults,
    String backend = 'auto',
    String vadSensitivity = 'balanced',
  });
  Future<bool> stopListening();
  Future<bool> cancelListening();
  Future<bool> speak({
    required String text,
    required String locale,
    String? voiceName,
    required double rate,
    required double pitch,
    required bool queueFlush,
  });
  Future<bool> stopSpeaking();
  Future<bool> openSystemTtsInstall();
  Future<bool> openSystemTtsSettings();
  Future<bool> openSystemSttSettings({String? locale});
  Future<bool> triggerSttModelDownload(String locale);
  Future<bool> openPaios();
  Future<bool> openAppSettings();
  Future<void> unloadTinyAsrModel();
  Future<String> getTinyAsrModelsDir();
}

/// Production Android platform channel implementation of [SpeechNativeGateway].
class MethodChannelSpeechNativeGateway implements SpeechNativeGateway {
  static const MethodChannel _method = MethodChannel('page.puzzak.speech/native');
  static const EventChannel _events = EventChannel('page.puzzak.speech/stt_events');

  Stream<Map<String, dynamic>>? _cachedStream;

  bool get _isAndroid => !kIsWeb && Platform.isAndroid;

  @override
  Stream<Map<String, dynamic>> get speechEvents {
    if (!_isAndroid) {
      return const Stream<Map<String, dynamic>>.empty();
    }
    _cachedStream ??= _events
        .receiveBroadcastStream()
        .where((event) => event is Map)
        .map((event) => Map<String, dynamic>.from(event as Map));
    return _cachedStream!;
  }

  @override
  Future<SpeechCapabilities> checkCapabilities() async {
    if (!_isAndroid) {
      return const SpeechCapabilities(
        micPermissionGranted: false,
        hasMicrophone: false,
        sttAvailable: false,
        onDeviceSttAvailable: false,
        ttsReady: false,
      );
    }
    try {
      final raw = await _method.invokeMethod<dynamic>('checkCapabilities');
      if (raw is Map) {
        return SpeechCapabilities.fromMap(raw);
      }
    } catch (_) {
      // Return conservative fallback if channel is unavailable.
    }
    return const SpeechCapabilities();
  }

  @override
  Future<bool> requestMicPermission() async {
    if (!_isAndroid) return false;
    try {
      return await _method.invokeMethod<bool>('requestMicPermission') ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> startListening({
    required String locale,
    required bool preferOffline,
    required bool partialResults,
    String backend = 'auto',
    String vadSensitivity = 'balanced',
  }) async {
    if (!_isAndroid) return false;
    try {
      return await _method.invokeMethod<bool>('startListening', <String, dynamic>{
            'locale': locale,
            'preferOffline': preferOffline,
            'partialResults': partialResults,
            'backend': backend,
            'vadSensitivity': vadSensitivity,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> stopListening() async {
    if (!_isAndroid) return false;
    try {
      return await _method.invokeMethod<bool>('stopListening') ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> cancelListening() async {
    if (!_isAndroid) return false;
    try {
      return await _method.invokeMethod<bool>('cancelListening') ?? false;
    } catch (_) {
      return false;
    }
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
    if (!_isAndroid) return false;
    try {
      return await _method.invokeMethod<bool>('speak', <String, dynamic>{
            'text': text,
            'locale': locale,
            if (voiceName != null && voiceName.isNotEmpty) 'voiceName': voiceName,
            'rate': rate,
            'pitch': pitch,
            'queueFlush': queueFlush,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> stopSpeaking() async {
    if (!_isAndroid) return false;
    try {
      return await _method.invokeMethod<bool>('stopSpeaking') ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> openSystemTtsInstall() async {
    if (!_isAndroid) return false;
    try {
      return await _method.invokeMethod<bool>('openSystemTtsInstall') ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> openSystemTtsSettings() async {
    if (!_isAndroid) return false;
    try {
      return await _method.invokeMethod<bool>('openSystemTtsSettings') ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> openSystemSttSettings({String? locale}) async {
    if (!_isAndroid) return false;
    try {
      return await _method.invokeMethod<bool>(
            'openSystemSttSettings',
            <String, dynamic>{
              if (locale != null && locale.isNotEmpty) 'locale': locale,
            },
          ) ??
          false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> triggerSttModelDownload(String locale) async {
    if (!_isAndroid) return false;
    try {
      return await _method.invokeMethod<bool>(
            'triggerSttModelDownload',
            <String, dynamic>{'locale': locale},
          ) ??
          false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> openPaios() async {
    if (!_isAndroid) return false;
    try {
      return await _method.invokeMethod<bool>('openPaios') ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> openAppSettings() async {
    if (!_isAndroid) return false;
    try {
      return await _method.invokeMethod<bool>('openAppSettings') ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> unloadTinyAsrModel() async {
    if (!_isAndroid) return;
    try {
      await _method.invokeMethod<void>('unloadTinyAsrModel');
    } catch (_) {
      // Ignore if native channel is unavailable.
    }
  }

  @override
  Future<String> getTinyAsrModelsDir() async {
    if (!_isAndroid) return '';
    try {
      return await _method.invokeMethod<String>('getTinyAsrModelsDir') ?? '';
    } catch (_) {
      return '';
    }
  }
}
