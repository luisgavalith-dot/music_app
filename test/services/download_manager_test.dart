import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:music_app/models/music_models.dart';
import 'package:music_app/providers/download_manager.dart';
import 'package:music_app/services/audio_stream_resolver.dart';
import 'package:music_app/services/chunked_audio_downloader.dart';
import 'package:music_app/services/download_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeStorage extends DownloadService {
  final Directory dir;
  final Map<String, String> metadata = {};
  final Map<String, Song> songs = {};

  _FakeStorage(this.dir);

  @override
  Future<File> getDownloadFile(Song song) async =>
      File('${dir.path}/${song.id}.mp4');

  @override
  Future<String?> getDownloadedPathById(String videoId) async {
    final path = metadata[videoId];
    if (path == null) return null;
    final file = File(path);
    if (!await file.exists() || await file.length() < 1024) {
      metadata.remove(videoId);
      songs.remove(videoId);
      return null;
    }
    return path;
  }

  @override
  Future<List<Song>> getDownloadedSongs() async =>
      metadata.keys.map((id) => songs[id]!).toList();

  @override
  Future<void> saveDownloadedMeta(Song song, String localPath) async {
    metadata[song.id] = localPath;
    songs[song.id] = song;
  }

  @override
  Future<void> removeDownloadedMeta(String songId) async {
    metadata.remove(songId);
    songs.remove(songId);
  }

  @override
  Future<void> deleteDownload(Song song) async {
    final file = await getDownloadFile(song);
    final part = await getPartialFile(song);
    if (await file.exists()) await file.delete();
    if (await part.exists()) await part.delete();
    metadata.remove(song.id);
    songs.remove(song.id);
  }
}

class _FakeResolver implements AudioStreamResolver {
  final Future<ResolvedAudioStream> Function(String) handler;
  int calls = 0;

  _FakeResolver(this.handler);

  @override
  Future<ResolvedAudioStream> resolve(String videoId, {int maxBitrateKbps = 0}) {
    calls++;
    return handler(videoId);
  }
}

class _FakeClient extends http.BaseClient {
  final Future<http.StreamedResponse> Function(http.BaseRequest) handler;
  final void Function()? onClose;

  _FakeClient(this.handler, {this.onClose});

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      handler(request);

  @override
  void close() {
    onClose?.call();
    super.close();
  }
}

class _FakeChunkedDownloader implements ChunkedAudioDownloader {
  final Future<int> Function(
    String id,
    String url,
    String filePath,
    void Function(int received, int total)? onProgress,
  ) handler;

  int calls = 0;
  String? lastUrl;
  String? lastPath;

  _FakeChunkedDownloader(this.handler);

  @override
  Future<int> download({
    required String id,
    required String url,
    required String filePath,
    void Function(int received, int total)? onProgress,
  }) {
    calls++;
    lastUrl = url;
    lastPath = filePath;
    return handler(id, url, filePath, onProgress);
  }

  @override
  Future<void> cancel(String id) async {}
}

Song _song(String id) => Song(
      id: id,
      title: 'Song $id',
      artist: 'Artist $id',
      album: '',
      imageUrl: '',
      originalName: 'Song $id',
      audioUrl: '',
      duration: const Duration(seconds: 180),
    );

ResolvedAudioStream _stream([String url = 'https://audio.invalid/a']) =>
    ResolvedAudioStream(url: url, mimeType: 'audio/mp4');

Future<http.StreamedResponse> _ok(List<int> bytes) async =>
    http.StreamedResponse(
      Stream<List<int>>.value(bytes),
      200,
      contentLength: bytes.length,
    );

Future<void> _waitFor(bool Function() condition, {String? reason}) async {
  for (var i = 0; i < 300; i++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail(reason ?? 'Condition was not met in time');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late _FakeStorage storage;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    dir = await Directory.systemTemp.createTemp('music_app_download_test_');
    storage = _FakeStorage(dir);
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test('downloads, validates, renames, saves metadata, and syncs', () async {
    final song = _song('one');
    final bytes = List<int>.generate(2048, (i) => i % 251);
    final manager = DownloadManager(
      resolver: _FakeResolver((_) async => _stream()),
      storage: storage,
      clientFactory: () => _FakeClient((_) => _ok(bytes)),
      syncCallback: (s, downloaded) {},
      retryDelay: Duration.zero,
    );

    await manager.init();
    await manager.enqueue(song);
    await _waitFor(
        () => manager.statusFor(song.id) == DownloadStatus.completed);

    final finalFile = await storage.getDownloadFile(song);
    final partFile = await storage.getPartialFile(song);
    expect(await finalFile.exists(), isTrue);
    expect(await finalFile.readAsBytes(), bytes);
    expect(await partFile.exists(), isFalse);
    expect(storage.metadata[song.id], finalFile.path);
    expect(manager.isDownloaded(song.id), isTrue);
  });

  test('resumes a partial file with a Range request', () async {
    final song = _song('resume');
    final part = await storage.getPartialFile(song);
    await part.writeAsBytes(List<int>.filled(1024, 1));
    final suffix = List<int>.filled(1024, 2);
    String? sentRange;
    final manager = DownloadManager(
      resolver: _FakeResolver((_) async => _stream()),
      storage: storage,
      clientFactory: () => _FakeClient((request) async {
        sentRange = request.headers['range'];
        return http.StreamedResponse(
          Stream<List<int>>.value(suffix),
          206,
          contentLength: 1024,
          headers: {'content-range': 'bytes 1024-2047/2048'},
        );
      }),
      retryDelay: Duration.zero,
    );

    await manager.init();
    await manager.enqueue(song);
    await _waitFor(
        () => manager.statusFor(song.id) == DownloadStatus.completed);

    expect(sentRange, 'bytes=1024-');
    final bytes = await (await storage.getDownloadFile(song)).readAsBytes();
    expect(bytes.length, 2048);
    expect(bytes.sublist(0, 1024).every((b) => b == 1), isTrue);
    expect(bytes.sublist(1024).every((b) => b == 2), isTrue);
  });

  test('restarts from zero when a server ignores the Range request with 200',
      () async {
    final song = _song('restart');
    final part = await storage.getPartialFile(song);
    await part.writeAsBytes(List<int>.filled(1024, 1));
    final full = List<int>.generate(2048, (i) => i % 251);
    String? sentRange;
    final manager = DownloadManager(
      resolver: _FakeResolver((_) async => _stream()),
      storage: storage,
      clientFactory: () => _FakeClient((request) async {
        sentRange = request.headers['range'];
        return http.StreamedResponse(Stream<List<int>>.value(full), 200,
            contentLength: full.length);
      }),
      retryDelay: Duration.zero,
    );

    await manager.init();
    await manager.enqueue(song);
    await _waitFor(
        () => manager.statusFor(song.id) == DownloadStatus.completed);

    expect(sentRange, 'bytes=1024-');
    expect(await (await storage.getDownloadFile(song)).readAsBytes(), full);
  });

  test('skips a song that is already downloaded', () async {
    final song = _song('existing');
    final file = await storage.getDownloadFile(song);
    await file.writeAsBytes(List<int>.filled(2048, 1));
    await storage.saveDownloadedMeta(song, file.path);
    final resolver = _FakeResolver((_) async => _stream());
    final manager = DownloadManager(
      resolver: resolver,
      storage: storage,
      clientFactory: () => _FakeClient((_) => _ok(List<int>.filled(2048, 2))),
      retryDelay: Duration.zero,
    );

    await manager.init();
    expect(manager.statusFor(song.id), DownloadStatus.completed);
    await manager.enqueue(song);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(resolver.calls, 0);
    expect(manager.taskFor(song.id), isNull);
    expect(await file.readAsBytes(), List<int>.filled(2048, 1));
  });

  test('re-resolves after a 403 and retries', () async {
    final song = _song('expired');
    final bytes = List<int>.filled(2048, 7);
    var requests = 0;
    final resolver = _FakeResolver(
      (_) async => _stream('https://audio.invalid/${requests + 1}'),
    );
    final manager = DownloadManager(
      resolver: resolver,
      storage: storage,
      clientFactory: () => _FakeClient((_) async {
        requests++;
        if (requests == 1) {
          return http.StreamedResponse(const Stream.empty(), 403,
              contentLength: 0);
        }
        return _ok(bytes);
      }),
      retryDelay: Duration.zero,
    );

    await manager.init();
    await manager.enqueue(song);
    await _waitFor(
        () => manager.statusFor(song.id) == DownloadStatus.completed);

    expect(resolver.calls, 2);
    expect(requests, 2);
  });

  test('marks a task failed after extraction retries are exhausted', () async {
    final song = _song('failed');
    final resolver = _FakeResolver(
      (_) async => throw const AudioStreamResolutionException(
        'EXTRACTION_FAILED',
        'extractor said no',
      ),
    );
    final manager = DownloadManager(
      resolver: resolver,
      storage: storage,
      retryDelay: Duration.zero,
    );

    await manager.init();
    await manager.enqueue(song);
    await _waitFor(() => manager.statusFor(song.id) == DownloadStatus.failed);

    expect(resolver.calls, 3);
    expect(manager.failedTasks.single.error, contains('extractor said no'));
  });

  test('persists and resumes an interrupted task on the next start', () async {
    final song = _song('persisted');
    final task = DownloadTask(
      song: song,
      status: DownloadStatus.downloading,
      received: 256,
      total: 2048,
    );
    SharedPreferences.setMockInitialValues({
      'download_tasks_v1': jsonEncode([task.toJson()]),
    });
    final bytes = List<int>.filled(2048, 3);
    final manager = DownloadManager(
      resolver: _FakeResolver((_) async => _stream()),
      storage: storage,
      clientFactory: () => _FakeClient((_) => _ok(bytes)),
      retryDelay: Duration.zero,
    );

    await manager.init();
    await _waitFor(
        () => manager.statusFor(song.id) == DownloadStatus.completed);

    expect(await (await storage.getDownloadFile(song)).length(), 2048);
    expect(storage.metadata.containsKey(song.id), isTrue);
  });

  test('never runs more than three downloads at once', () async {
    final gates = List.generate(5, (_) => Completer<ResolvedAudioStream>());
    var gateIndex = 0;
    final resolver = _FakeResolver((_) => gates[gateIndex++].future);
    final bytes = List<int>.filled(2048, 5);
    final manager = DownloadManager(
      resolver: resolver,
      storage: storage,
      clientFactory: () => _FakeClient((_) => _ok(bytes)),
      retryDelay: Duration.zero,
    );
    final songs = List.generate(5, (i) => _song('parallel$i'));

    await manager.init();
    await manager.enqueueAll(songs);
    await _waitFor(() => resolver.calls == 3);
    expect(resolver.calls, 3);
    expect(
        manager.tasks
            .where((t) =>
                t.status == DownloadStatus.downloading ||
                t.status == DownloadStatus.resolving)
            .length,
        3);

    gates[0].complete(_stream());
    gates[1].complete(_stream());
    gates[2].complete(_stream());
    await _waitFor(() => resolver.calls == 5);
    gates[3].complete(_stream());
    gates[4].complete(_stream());
    await _waitFor(() => songs
        .every((s) => manager.statusFor(s.id) == DownloadStatus.completed));
    expect(manager.isDownloaded(songs.last.id), isTrue);
  });

  test('cancels an active download and removes its partial file', () async {
    final song = _song('cancel');
    StreamController<List<int>>? controller;
    final manager = DownloadManager(
      resolver: _FakeResolver((_) async => _stream()),
      storage: storage,
      clientFactory: () => _FakeClient(
        (_) async {
          controller = StreamController<List<int>>();
          return http.StreamedResponse(controller!.stream, 200,
              contentLength: 2048);
        },
        onClose: () => controller?.close(),
      ),
      retryDelay: Duration.zero,
    );

    await manager.init();
    await manager.enqueue(song);
    await _waitFor(
        () => manager.statusFor(song.id) == DownloadStatus.downloading);
    controller!.add(List<int>.filled(100, 1));
    await _waitFor(() => (manager.taskFor(song.id)?.received ?? 0) > 0);
    await manager.cancel(song.id);
    await _waitFor(
        () => manager.statusFor(song.id) == DownloadStatus.cancelled);

    expect(await (await storage.getPartialFile(song)).exists(), isFalse);
    expect(manager.isDownloaded(song.id), isFalse);
  });

  test('deletes a completed download and syncs the removal', () async {
    final song = _song('delete');
    final syncs = <bool>[];
    final manager = DownloadManager(
      resolver: _FakeResolver((_) async => _stream()),
      storage: storage,
      clientFactory: () => _FakeClient((_) => _ok(List<int>.filled(2048, 9))),
      syncCallback: (_, downloaded) => syncs.add(downloaded),
      retryDelay: Duration.zero,
    );

    await manager.init();
    await manager.enqueue(song);
    await _waitFor(
        () => manager.statusFor(song.id) == DownloadStatus.completed);
    final file = await storage.getDownloadFile(song);
    await manager.delete(song);

    expect(await file.exists(), isFalse);
    expect(storage.metadata.containsKey(song.id), isFalse);
    expect(manager.taskFor(song.id), isNull);
    expect(syncs, [true, false]);
  });

  test('concurrent metadata saves keep every completed song', () async {
    final service = DownloadService();
    final songs = List.generate(3, (i) => _song('meta$i'));
    await Future.wait(
        songs.map((s) => service.saveDownloadedMeta(s, '/tmp/${s.id}.mp4')));

    final saved = await service.getDownloadedSongs();
    expect(saved.map((s) => s.id).toSet(), songs.map((s) => s.id).toSet());

    await Future.wait(songs.map((s) => service.removeDownloadedMeta(s.id)));
    expect(await service.getDownloadedSongs(), isEmpty);
  });

  test('uses the chunked native downloader when provided', () async {
    final song = _song('chunked');
    final bytes = List<int>.generate(4096, (i) => i % 251);
    final downloads = <String>[];
    final downloader = _FakeChunkedDownloader(
      (id, url, path, onProgress) async {
        downloads.add('$id $url');
        await File(path).writeAsBytes(bytes);
        onProgress?.call(2048, bytes.length);
        onProgress?.call(bytes.length, bytes.length);
        return bytes.length;
      },
    );
    final manager = DownloadManager(
      resolver: _FakeResolver((_) async => _stream('https://audio.invalid/chunked')),
      chunkedDownloader: downloader,
      storage: storage,
      clientFactory: () => throw StateError('Dart http should not be used'),
      retryDelay: Duration.zero,
    );

    await manager.init();
    await manager.enqueue(song);
    await _waitFor(
        () => manager.statusFor(song.id) == DownloadStatus.completed);

    expect(downloader.calls, 1);
    expect(downloader.lastUrl, 'https://audio.invalid/chunked');
    expect(downloads.single, contains(song.id));
    expect(await (await storage.getDownloadFile(song)).readAsBytes(), bytes);
    expect(manager.taskFor(song.id)?.received, bytes.length);
    expect(manager.taskFor(song.id)?.total, bytes.length);
  });

  test('falls back to the Dart transfer when range download is unsupported',
      () async {
    final song = _song('norange');
    final bytes = List<int>.filled(2048, 8);
    final downloader = _FakeChunkedDownloader(
      (id, url, path, onProgress) async {
        throw PlatformException(
          code: 'RANGE_UNSUPPORTED',
          message: 'Server ignores Range',
        );
      },
    );
    final manager = DownloadManager(
      resolver: _FakeResolver((_) async => _stream()),
      chunkedDownloader: downloader,
      storage: storage,
      clientFactory: () => _FakeClient((_) => _ok(bytes)),
      retryDelay: Duration.zero,
    );

    await manager.init();
    await manager.enqueue(song);
    await _waitFor(
        () => manager.statusFor(song.id) == DownloadStatus.completed);

    expect(downloader.calls, 1);
    expect(await (await storage.getDownloadFile(song)).readAsBytes(), bytes);
  });

  test('cancel() also cancels the native chunked download', () async {
    final song = _song('nativecancel');
    final gate = Completer<int>();
    final downloader = _FakeChunkedDownloader(
      (id, url, path, onProgress) {
        onProgress?.call(10, 100);
        return gate.future;
      },
    );
    final manager = DownloadManager(
      resolver: _FakeResolver((_) async => _stream()),
      chunkedDownloader: downloader,
      storage: storage,
      clientFactory: () => _FakeClient((_) => _ok(List<int>.filled(2048, 1))),
      retryDelay: Duration.zero,
    );

    await manager.init();
    await manager.enqueue(song);
    await _waitFor(
        () => manager.statusFor(song.id) == DownloadStatus.downloading);
    await manager.cancel(song.id);
    gate.completeError(
      PlatformException(code: 'CANCELLED', message: 'Download cancelled'),
    );
    await _waitFor(
        () => manager.statusFor(song.id) == DownloadStatus.cancelled);

    expect(downloader.calls, 1);
    expect(await (await storage.getPartialFile(song)).exists(), isFalse);
    expect(manager.isDownloaded(song.id), isFalse);
  });
}
