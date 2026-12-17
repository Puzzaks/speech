import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/speech_models.dart';

/// Manages TinyASR & Silero VAD model packs inside `filesDir/models/tinyasr/`.
class TinyAsrModelManager {
  final VoidCallback notifyEngine;
  final http.Client Function()? clientFactory;

  String _modelsDirPath = '';
  final Map<String, http.Client> _activeClients = <String, http.Client>{};
  final Set<String> _cancelledPackIds = <String>{};

  final List<TinyAsrModelPack> packs = <TinyAsrModelPack>[
    TinyAsrModelPack(
      id: 'tinyasr-en',
      title: 'English TinyASR (en)',
      localeCode: 'en',
      description: 'Quantized English speech recognition weights (ggml-tiny.en-q5_1)',
      filename: 'ggml-tiny.en-q5_1.bin',
      downloadUrl:
          'https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-tiny.en-q5_1.bin',
      expectedSizeBytes: 32177920,
      expectedMinBytes: 1024 * 1024,
    ),
    TinyAsrModelPack(
      id: 'tinyasr-uk',
      title: 'Ukrainian TinyASR (uk)',
      localeCode: 'uk',
      description:
          'Multilingual quantized weights with Ukrainian support (ggml-tiny-q5_1)',
      filename: 'ggml-tiny-q5_1.bin',
      downloadUrl:
          'https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-tiny-q5_1.bin',
      expectedSizeBytes: 32177920,
      expectedMinBytes: 1024 * 1024,
    ),
    TinyAsrModelPack(
      id: 'silero-vad',
      title: 'Multilingual Silero VAD',
      localeCode: 'multi',
      description: 'Lightweight ONNX voice activity detector for end-of-turn framing',
      filename: 'silero_vad.onnx',
      downloadUrl:
          'https://raw.githubusercontent.com/snakers4/silero-vad/master/src/silero_vad/data/silero_vad.onnx',
      expectedSizeBytes: 2327524,
      expectedMinBytes: 500 * 1024,
    ),
  ];

  TinyAsrModelManager({
    required this.notifyEngine,
    this.clientFactory,
    String initialDirPath = '',
  }) : _modelsDirPath = initialDirPath;

  String get modelsDirPath => _modelsDirPath;

  int get downloadedCount => packs.where((p) => p.isDownloaded).length;

  int get totalDownloadedBytes =>
      packs.fold<int>(0, (sum, p) => sum + (p.isDownloaded ? p.localSizeBytes : 0));

  Future<void> setModelsDirectory(String path) async {
    _modelsDirPath = path.trim();
    if (_modelsDirPath.isEmpty && !kIsWeb) {
      _modelsDirPath = '${Directory.systemTemp.path}${Platform.pathSeparator}tinyasr';
    }
    await scanInstalledPacks();
  }

  /// Scans [modelsDirPath] on disk and updates [TinyAsrModelPack.isDownloaded]
  /// and [TinyAsrModelPack.localSizeBytes].
  Future<void> scanInstalledPacks() async {
    if (_modelsDirPath.isEmpty || kIsWeb) {
      for (final pack in packs) {
        pack.isDownloaded = false;
        pack.localSizeBytes = 0;
      }
      notifyEngine();
      return;
    }

    final dir = Directory(_modelsDirPath);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }

    for (final pack in packs) {
      final file = File('${dir.path}${Platform.pathSeparator}${pack.filename}');
      if (await file.exists()) {
        final len = await file.length();
        pack.localSizeBytes = len;
        pack.isDownloaded = len >= pack.expectedMinBytes;
      } else {
        pack.localSizeBytes = 0;
        pack.isDownloaded = false;
      }
    }
    notifyEngine();
  }

  TinyAsrModelPack? findById(String id) {
    for (final p in packs) {
      if (p.id == id) return p;
    }
    return null;
  }

  Future<void> downloadPack(String packId) async {
    final pack = findById(packId);
    if (pack == null || pack.isDownloading) return;

    if (_modelsDirPath.isEmpty) {
      await setModelsDirectory(_modelsDirPath);
    }

    final dir = Directory(_modelsDirPath);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }

    _cancelledPackIds.remove(packId);
    pack.isDownloading = true;
    pack.downloadProgress = 0.0;
    pack.errorMessage = null;
    notifyEngine();

    final targetFile = File('${dir.path}${Platform.pathSeparator}${pack.filename}');
    final partFile = File('${dir.path}${Platform.pathSeparator}${pack.filename}.part');
    final client = clientFactory != null ? clientFactory!() : http.Client();
    _activeClients[packId] = client;

    IOSink? sink;
    try {
      final request = http.Request('GET', Uri.parse(pack.downloadUrl));
      final response =
          await client.send(request).timeout(const Duration(seconds: 20));

      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException('HTTP ${response.statusCode} while fetching ${pack.filename}');
      }

      if (await partFile.exists()) {
        await partFile.delete();
      }
      sink = partFile.openWrite();

      final int totalBytes = response.contentLength ?? pack.expectedSizeBytes;
      int receivedBytes = 0;
      double lastNotifiedProgress = -2.0;
      DateTime lastNotifyTime = DateTime.now();

      await for (final chunk
          in response.stream.timeout(const Duration(seconds: 25))) {
        if (_cancelledPackIds.contains(packId)) {
          throw StateError('Download cancelled');
        }
        sink.add(chunk);
        receivedBytes += chunk.length;
        if (totalBytes > 0) {
          pack.downloadProgress = (receivedBytes / totalBytes).clamp(0.0, 1.0);
        } else {
          pack.downloadProgress = -1.0;
        }
        final now = DateTime.now();
        final progress = pack.downloadProgress;
        if ((progress - lastNotifiedProgress).abs() >= 0.01 ||
            now.difference(lastNotifyTime).inMilliseconds >= 100) {
          lastNotifiedProgress = progress;
          lastNotifyTime = now;
          notifyEngine();
        }
      }

      await sink.flush();
      await sink.close();
      sink = null;

      final downloadedBytes = await partFile.length();
      if (downloadedBytes < pack.expectedMinBytes) {
        throw StateError(
          'Downloaded pack too small ($downloadedBytes bytes < ${pack.expectedMinBytes} bytes)',
        );
      }

      if (await targetFile.exists()) {
        await targetFile.delete();
      }
      await partFile.rename(targetFile.path);

      pack.isDownloaded = true;
      pack.localSizeBytes = downloadedBytes;
      pack.downloadProgress = 1.0;
      pack.errorMessage = null;
    } catch (e) {
      try {
        await sink?.close();
      } catch (_) {}
      try {
        if (await partFile.exists()) {
          await partFile.delete();
        }
      } catch (_) {}
      if (_cancelledPackIds.contains(packId)) {
        pack.errorMessage = null;
      } else {
        pack.errorMessage = _friendlyDownloadError(e);
      }
      pack.downloadProgress = 0.0;
    } finally {
      _activeClients.remove(packId);
      client.close();
      pack.isDownloading = false;
      _cancelledPackIds.remove(packId);
      notifyEngine();
    }
  }

  String _friendlyDownloadError(Object error) {
    if (error is TimeoutException) {
      return 'Connection timed out. Check your internet connection.';
    }
    if (error is SocketException) {
      return 'No internet connection.';
    }
    if (error is http.ClientException) {
      return 'Download interrupted.';
    }
    if (error is HttpException) {
      return error.message;
    }
    if (error is StateError) {
      return error.message;
    }
    return 'Download failed. Please try again.';
  }

  void cancelDownload(String packId) {
    final pack = findById(packId);
    if (pack == null || !pack.isDownloading) return;
    _cancelledPackIds.add(packId);
    _activeClients.remove(packId)?.close();
    pack.isDownloading = false;
    pack.downloadProgress = 0.0;
    notifyEngine();
  }

  Future<void> deletePack(String packId) async {
    final pack = findById(packId);
    if (pack == null || _modelsDirPath.isEmpty) return;

    final targetFile =
        File('$_modelsDirPath${Platform.pathSeparator}${pack.filename}');
    if (await targetFile.exists()) {
      await targetFile.delete();
    }
    pack.isDownloaded = false;
    pack.localSizeBytes = 0;
    pack.downloadProgress = 0.0;
    pack.errorMessage = null;
    notifyEngine();
  }
}
