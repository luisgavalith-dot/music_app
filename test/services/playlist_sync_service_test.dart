import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:music_app/models/music_models.dart';
import 'package:music_app/services/api_service.dart';
import 'package:music_app/services/playlist_sync_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockApi implements http.Client {
  final List<http.Request> requests = [];
  final List<Map<String, dynamic>> postBodies = [];
  _MockApi();

  @override
  Future<http.Response> get(Uri url, {Map<String, String>? headers}) async {
    final req = http.Request('GET', url)..headers.addAll(headers ?? {});
    requests.add(req);
    return http.Response(jsonEncode([]), 200,
        headers: {'content-type': 'application/json'});
  }

  @override
  Future<http.Response> post(Uri url,
      {Map<String, String>? headers, Object? body, Encoding? encoding}) async {
    final req = http.Request('POST', url)..headers.addAll(headers ?? {});
    requests.add(req);
    postBodies.add(body is String
        ? Map<String, dynamic>.from(jsonDecode(body))
        : Map<String, dynamic>.from(body as Map));
    return http.Response(jsonEncode({'id': 'srv-1'}), 201,
        headers: {'content-type': 'application/json'});
  }

  @override
  Future<http.Response> delete(Uri url,
      {Map<String, String>? headers, Object? body, Encoding? encoding}) async {
    final req = http.Request('DELETE', url)..headers.addAll(headers ?? {});
    requests.add(req);
    return http.Response('', 204);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubUser implements User {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

final _fakeUser = _StubUser();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('PlaylistSyncService (no signed-in user)', () {
    test('pushPlaylist is a no-op', () async {
      final mockApi = _MockApi();
      final service = PlaylistSyncService(
        api: ApiService(client: mockApi, tokenProvider: () async => null),
        currentUser: () => null,
      );

      await service.pushPlaylist('Test', []);
      expect(mockApi.requests, isEmpty);
    });

    test('deletePlaylist is a no-op', () async {
      final mockApi = _MockApi();
      final service = PlaylistSyncService(
        api: ApiService(client: mockApi, tokenProvider: () async => null),
        currentUser: () => null,
      );

      await service.deletePlaylist('Test');
      expect(mockApi.requests, isEmpty);
    });

    test('pullAndMerge returns local playlists untouched', () async {
      final mockApi = _MockApi();
      final service = PlaylistSyncService(
        api: ApiService(client: mockApi, tokenProvider: () async => null),
        currentUser: () => null,
      );

      final local = [
        Playlist(id: '1', name: 'Local', imageUrl: '', songs: const []),
      ];
      final result = await service.pullAndMerge(
        () async => local,
        (p) async {},
      );
      expect(result, hasLength(1));
      expect(result.first.name, 'Local');
      expect(mockApi.requests, isEmpty);
    });
  });

  group('PlaylistSyncService (signed-in user)', () {
    test('pushPlaylist creates server playlist and adds songs', () async {
      final mockApi = _MockApi();
      final service = PlaylistSyncService(
        api: ApiService(
            client: mockApi, tokenProvider: () async => 'fake-token'),
        currentUser: () => _fakeUser,
      );

      final songs = [
        Song(
          id: 'yt-1',
          serverId: 'song-1',
          title: 'A',
          artist: 'X',
          album: '',
          imageUrl: '',
          originalName: 'A',
          audioUrl: '',
          duration: const Duration(seconds: 10),
        ),
        Song(
          id: 'yt-2',
          serverId: '',
          title: 'B',
          artist: 'Y',
          album: '',
          imageUrl: '',
          originalName: 'B',
          audioUrl: '',
          duration: const Duration(seconds: 10),
        ),
      ];

      await service.pushPlaylist('My Mix', songs);

      // POST /playlists (create) + GET songs + POST addSong per song
      final paths = mockApi.requests.map((r) => r.url.path).toList();
      expect(paths, contains('/playlists'));
      expect(
        mockApi.requests.where((r) =>
            r.url.path == '/playlists/srv-1/songs' && r.method == 'POST'),
        hasLength(2),
      );
      // Songs without a serverId fall back to the YouTube id.
      expect(mockApi.postBodies.map((b) => b['songId']),
          containsAll(['song-1', 'yt-2']));
    });

    test('deletePlaylist removes mapping and calls DELETE', () async {
      final mockApi = _MockApi();
      final service = PlaylistSyncService(
        api: ApiService(
            client: mockApi, tokenProvider: () async => 'fake-token'),
        currentUser: () => _fakeUser,
      );

      // Seed the mapping as if the playlist was pushed before.
      SharedPreferences.setMockInitialValues({
        'flutter.playlist_sync_map': jsonEncode({'My Mix': 'srv-9'}),
      });

      await service.deletePlaylist('My Mix');
      expect(mockApi.requests.map((r) => r.url.path),
          contains('/playlists/srv-9'));
      expect(mockApi.requests.last.method, 'DELETE');
    });

    test('deletePlaylist without mapping makes no call', () async {
      final mockApi = _MockApi();
      final service = PlaylistSyncService(
        api: ApiService(
            client: mockApi, tokenProvider: () async => 'fake-token'),
        currentUser: () => _fakeUser,
      );

      await service.deletePlaylist('Never pushed');
      expect(mockApi.requests, isEmpty);
    });
  });
}
