import 'package:flutter_test/flutter_test.dart';
import 'package:music_app/services/api_service.dart';
import 'package:music_app/services/music_server_service.dart';

class _FakeApiService extends ApiService {
  String? lastPath;
  Map<String, dynamic>? lastBody;
  Duration? lastTimeout;
  dynamic response;

  _FakeApiService(this.response);

  @override
  Future<dynamic> post(
    String path, {
    Map<String, dynamic>? body,
    bool requiresAuth = true,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    lastPath = path;
    lastBody = body;
    lastTimeout = timeout;
    return response;
  }
}

void main() {
  test('getNextSongs posts filters and parses the server response', () async {
    final api = _FakeApiService({
      'source': 'related',
      'songs': [
        {
          'id': 'doc-1',
          'youtubeId': 'dQw4w9WgXcQ',
          'title': 'Next Song',
          'artistName': 'Artist',
          'duration': 180,
          'thumbnailUrl': '',
          'genres': ['pop'],
        },
      ],
    });
    final service = MusicServerService(api: api);

    final result = await service.getNextSongs(
      'seed',
      excludeIds: ['a', 'b'],
      limit: 7,
      maxDurationSeconds: 600,
      maxPerArtist: 3,
      seedTitle: 'Seed Song',
      seedArtist: 'Seed Artist',
      seedGenres: ['pop', 'rock'],
      seedReleaseYear: 2020,
    );

    expect(api.lastPath, '/songs/seed/next');
    expect(api.lastBody?['excludeIds'], ['a', 'b']);
    expect(api.lastBody?['limit'], 7);
    expect(api.lastBody?['maxDurationSeconds'], 600);
    expect(api.lastBody?['maxPerArtist'], 3);
    expect(api.lastBody?['seedTitle'], 'Seed Song');
    expect(api.lastBody?['seedArtist'], 'Seed Artist');
    expect(api.lastBody?['seedGenres'], ['pop', 'rock']);
    expect(api.lastBody?['seedReleaseYear'], 2020);
    expect(api.lastTimeout, const Duration(seconds: 40));
    expect(result.source, 'related');
    expect(result.songs.single.id, 'dQw4w9WgXcQ');
    expect(result.songs.single.title, 'Next Song');
  });

  test('getNextSongs propagates request failures', () async {
    final api = _FailingApiService();
    final service = MusicServerService(api: api);

    await expectLater(
        service.getNextSongs('seed'), throwsA(isA<ApiException>()));
  });
}

class _FailingApiService extends ApiService {
  @override
  Future<dynamic> post(
    String path, {
    Map<String, dynamic>? body,
    bool requiresAuth = true,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    throw ApiException(503, 'server unavailable');
  }
}
