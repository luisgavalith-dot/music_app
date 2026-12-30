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
import 'api_service.dart';
import 'audio_decoder_service.dart';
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
  final int sampleRate;
  final int channels;
  final String language;
  final int threads;
  final SendPort sendPort;

  _TranscribeIsolateParams({
    required this.audioPath,
    required this.modelPath,
    required this.sampleRate,
    required this.channels,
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

  static const _defaultModelSha256 =
      '422f1ae452ade6f30a004d7e5c6a43195e4433bc370bf23fac9cc591f01a8898';

  String? _modelPath;
  bool _modelReady = false;
  Future<bool>? _defaultModelFuture;

  /// Ensures the Whisper model is present using the app's model URL.
  ///
  /// Called on demand from the Transcribe action — never at app startup
  /// (hashing/downloading the ~60 MB model there blocked the first frame).
  /// Concurrent callers share one in-flight future, and a failed attempt is
  /// retried on the next call.
  Future<bool> ensureDefaultModel() {
    if (_modelReady) return Future.value(true);
    final inFlight = _defaultModelFuture;
    if (inFlight != null) return inFlight;
    final future = ensureModel(
      modelUrl: '${ApiService.baseUrl}/model/whisper',
      expectedSha256: _defaultModelSha256,
    ).whenComplete(() => _defaultModelFuture = null);
    _defaultModelFuture = future;
    return future;
  }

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
    final digest = await sha256OfFile(file.path);
    return digest == expectedSha256;
  }

  /// Hashes a file on a background isolate. Reading + sha256 of the ~60 MB
  /// model on the UI isolate froze the app for several seconds (white
  /// splash at startup, ANR when the background download completed).
  static Future<String> sha256OfFile(String path) {
    return Isolate.run(() {
      final bytes = File(path).readAsBytesSync();
      return sha256.convert(bytes).toString();
    });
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

    // The stored audio is compressed (.mp4/.m4a AAC). Decode it to raw s16le
    // PCM on the platform side first — the isolate reads raw samples only.
    final decodeInfo = await AudioDecoderService().decodeToPcm(
      inputPath: audioFile.path,
      outputPath: '${await _cacheDirPath()}/${_cacheKeyForSong(song)}.pcm',
    );

    final receivePort = ReceivePort();
    await Isolate.spawn(
      _transcribeIsolate,
      _TranscribeIsolateParams(
        audioPath: decodeInfo.path,
        modelPath: _modelPath!,
        sampleRate: decodeInfo.sampleRate,
        channels: decodeInfo.channels,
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

  /// Linear resample of mono f32 samples from [sourceRate] to 16 kHz
  /// (whisper's expected rate). Returns the input unchanged when already 16k.
  static Float32List _resampleTo16kHz(Float32List input, int sourceRate) {
    const targetRate = 16000;
    if (sourceRate <= 0 || sourceRate == targetRate) return input;
    final ratio = targetRate / sourceRate;
    final outLength = (input.length * ratio).floor();
    final output = Float32List(outLength);
    for (var i = 0; i < outLength; i++) {
      final srcPos = i / ratio;
      final i0 = srcPos.floor();
      final i1 = (i0 + 1).clamp(0, input.length - 1);
      final frac = srcPos - i0;
      output[i] = input[i0] * (1 - frac) + input[i1] * frac;
    }
    return output;
  }

  static void _transcribeIsolate(_TranscribeIsolateParams p) async {
    final send = p.sendPort;
    final segments = <TranscriptionSegment>[];

    void sendEvent(WhisperEvent e) {
      send.send(e);
    }

    try {
      final pcmBytes = await File(p.audioPath).readAsBytes();
      if (pcmBytes.length < 2) {
        sendEvent(WhisperEvent(type: WhisperEventType.error, message: 'Audio file is empty'));
        return;
      }

      // Raw s16le PCM (from the platform decoder) -> mono f32 at 16 kHz.
      final int16 = Int8List.view(pcmBytes.buffer, pcmBytes.offsetInBytes, pcmBytes.length)
          .buffer
          .asInt16List(pcmBytes.offsetInBytes, pcmBytes.length ~/ 2);
      final channelCount = p.channels > 0 ? p.channels : 1;
      final frames = int16.length ~/ channelCount;
      final mono = Float32List(frames);
      for (var frame = 0; frame < frames; frame++) {
        var sum = 0;
        for (var ch = 0; ch < channelCount; ch++) {
          sum += int16[frame * channelCount + ch];
        }
        mono[frame] = sum / channelCount / 32768.0;
      }
      final float32 = _resampleTo16kHz(mono, p.sampleRate);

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
