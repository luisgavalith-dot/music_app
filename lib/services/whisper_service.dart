import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../models/music_models.dart';
import '../models/transcription_segment.dart';
import '../utils/logger.dart';
import 'whisper_ffi.dart';

enum WhisperEventType { ready, progress, segment, complete, error }

class WhisperEvent {
  final WhisperEventType type;
  final TranscriptionSegment? segment;
  final String? message;
  final double? progress;

  WhisperEvent({
    required this.type,
    this.segment,
    this.message,
    this.progress,
  });
}

class _TranscribeIsolateParams {
  final String audioPath;
  final String modelPath;
  final String language;
  final int threads;
  final SendPort sendPort;

  _TranscribeIsolateParams({
    required this.audioPath,
    required this.modelPath,
    required this.language,
    required this.threads,
    required this.sendPort,
  });
}

class WhisperService {
  WhisperService._();
  static final WhisperService instance = WhisperService._();

  static const _modelDirName = 'whisper';
  static const _modelFileName = 'ggml-base.bin';
  static const _cacheDirName = 'whisper_cache';

  String? _modelPath;
  bool _modelReady = false;

  bool get isModelReady => _modelReady;
  String? get modelPath => _modelPath;

  Future<Directory> _docDir() async => getApplicationDocumentsDirectory();

  Future<String> _modelDirPath() async {
    final d = await _docDir();
    final modelDir = Directory('${d.path}/$_modelDirName/models');
    await modelDir.create(recursive: true);
    return modelDir.path;
  }

  Future<String> _cacheDirPath() async {
    final d = await _docDir();
    final cacheDir = Directory('${d.path}/$_cacheDirName');
    await cacheDir.create(recursive: true);
    return cacheDir.path;
  }

  Future<String> _modelFullPath() async => '${await _modelDirPath()}/$_modelFileName';

  Future<bool> _fileSha256Matches(File file, String expectedSha256) async {
    if (!await file.exists()) return false;
    final bytes = await file.readAsBytes();
    final digest = sha256.convert(bytes).toString();
    return digest == expectedSha256;
  }

  Future<bool> ensureModel({
    required String modelUrl,
    required String expectedSha256,
  }) async {
    final modelPath = await _modelFullPath();
    final file = File(modelPath);

    if (await _fileSha256Matches(file, expectedSha256)) {
      _modelPath = modelPath;
      _modelReady = true;
      rlog('[Whisper] model already present and verified');
      return true;
    }

    final dir = Directory(await _modelDirPath());
    await dir.create(recursive: true);

    final tmp = File('$modelPath.part');
    final raf = tmp.openSync(mode: FileMode.write);
    try {
      final request = http.Request('GET', Uri.parse(modelUrl));
      final client = http.Client();
      try {
        final streamed = await client.send(request);
        if (streamed.statusCode != 200) {
          rlog('[Whisper] model download failed: ${streamed.statusCode}');
          return false;
        }
        await streamed.stream.forEach((chunk) {
          raf.writeFromSync(chunk, 0, chunk.length);
        });
      } finally {
        await raf.close();
        client.close();
      }
    } catch (e) {
      rlog('[Whisper] model download exception: $e');
      return false;
    }

    final shaOk = await _fileSha256Matches(tmp, expectedSha256);
    if (!shaOk) {
      rlog('[Whisper] model sha256 mismatch');
      await tmp.delete();
      return false;
    }

    await tmp.rename(modelPath);
    _modelPath = modelPath;
    _modelReady = true;
    rlog('[Whisper] model downloaded and verified');
    return true;
  }

  Future<bool> clearModel() async {
    final path = await _modelFullPath();
    final file = File(path);
    if (await file.exists()) await file.delete();
    _modelPath = null;
    _modelReady = false;
    return true;
  }

  String _cacheKeyForSong(Song song) {
    final input = '${song.id}|${song.audioUrl}|${song.title}|${song.artist}';
    return sha256.convert(utf8.encode(input)).toString();
  }

  Future<List<TranscriptionSegment>?> loadCachedSegments(Song song) async {
    final key = _cacheKeyForSong(song);
    final file = File('${await _cacheDirPath()}/$key.json');
    if (!await file.exists()) return null;
    try {
      final json = jsonDecode(await file.readAsString()) as List;
      return json.cast<Map<String, dynamic>>().map(TranscriptionSegment.fromJson).toList();
    } catch (_) {
      return null;
    }
  }

  Future<void> saveCachedSegments(Song song, List<TranscriptionSegment> segments) async {
    final key = _cacheKeyForSong(song);
    final file = File('${await _cacheDirPath()}/$key.json');
    final json = segments.map((s) => s.toJson()).toList();
    await file.writeAsString(jsonEncode(json));
  }

  Stream<WhisperEvent> transcribe({
    required Song song,
    required File audioFile,
    String language = 'auto',
    int threads = 4,
  }) async* {
    if (!_modelReady || _modelPath == null) {
      yield WhisperEvent(type: WhisperEventType.error, message: 'Whisper model not ready');
      return;
    }

    final cached = await loadCachedSegments(song);
    if (cached != null && cached.isNotEmpty) {
      for (final seg in cached) {
        yield WhisperEvent(type: WhisperEventType.segment, segment: seg);
      }
      yield WhisperEvent(type: WhisperEventType.complete);
      return;
    }

    final receivePort = ReceivePort();
    await Isolate.spawn(
      _transcribeIsolate,
      _TranscribeIsolateParams(
        audioPath: audioFile.path,
        modelPath: _modelPath!,
        language: language,
        threads: threads,
        sendPort: receivePort.sendPort,
      ),
    );

    await for (final e in receivePort.cast<WhisperEvent>()) {
      yield e;
      if (e.type == WhisperEventType.complete || e.type == WhisperEventType.error) {
        break;
      }
    }
  }

  static void _transcribeIsolate(_TranscribeIsolateParams p) async {
    final send = p.sendPort;
    final segments = <TranscriptionSegment>[];

    void sendEvent(WhisperEvent e) {
      send.send(e);
    }

    try {
      // NOTE: ffmpeg_kit_flutter dependency is required for transcoding
      // arbitrary audio formats (MP3, M4A, etc.) to 16 kHz mono PCM.
      // For now, read the file as raw s16le PCM (works for .pcm/.wav files).
      // Re-add ffmpeg_kit_flutter to pubspec.yaml and uncomment the FFmpeg
      // block below to support transcoding from other formats.
      final pcmBytes = await File(p.audioPath).readAsBytes();
      if (pcmBytes.isEmpty) {
        sendEvent(WhisperEvent(type: WhisperEventType.error, message: 'Audio file is empty'));
        return;
      }

      // If the file has a WAV header (44 bytes), skip it to get raw PCM data.
      int offset = 0;
      if (pcmBytes.length > 44 &&
          pcmBytes[0] == 0x52 && pcmBytes[1] == 0x49 && // 'RI'
          pcmBytes[2] == 0x46 && pcmBytes[3] == 0x46) { // 'FF'
        offset = 44;
      }

      final int16 = pcmBytes.buffer.asInt16List(offset, (pcmBytes.length - offset) ~/ 2);
      final float32 = Float32List(int16.length);
      for (var i = 0; i < int16.length; i++) {
        float32[i] = int16[i] / 32768.0;
      }

      final handle = WhisperFFI.init(p.modelPath);
      try {
        final segs = WhisperFFI.transcribe(handle, float32, p.threads, p.language);
        segments.addAll(segs);
        for (final seg in segs) {
          sendEvent(WhisperEvent(type: WhisperEventType.segment, segment: seg));
        }
      } finally {
        WhisperFFI.free(handle);
      }

      sendEvent(WhisperEvent(type: WhisperEventType.complete));
    } catch (e, st) {
      rlog('[Whisper] isolate error: $e\n$st');
      sendEvent(WhisperEvent(type: WhisperEventType.error, message: e.toString()));
    }
  }
}
