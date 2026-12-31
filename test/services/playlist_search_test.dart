import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_app/models/music_models.dart';
import 'package:music_app/services/api_service.dart';
import 'package:music_app/services/music_server_service.dart';

class _MockApi implements ApiService {
  final Map<String, dynamic> responses;
  final List<String> paths = [];
  _MockApi(this.responses);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<dynamic> get(String path,
      {bool requiresAuth = true,
      Duration timeout = const Duration(seconds: 15)}) async {
    paths.add(path);
    final key = responses.keys.firstWhere(
      (k) => path.startsWith(k),
      orElse: () => '',
    );
    if (key.isEmpty) throw Exception('no stub for $path');
    return responses[key];
  }
}

void main() {
  group('searchSongs playlist parsing', () {
    test('parses playlists array from server response', () async {
      final api = _MockApi({
        '/songs/search-youtube': {
          'songs': [
            {
              'id': 's1',
              'title': 'Song A',
              'artistName': 'Artist',
              'youtubeId': 'abc123',
              'thumbnailUrl': '',
              'duration': 180,
              'rank': 1,
              'genres': ['pop'],
              'tags': [],
            }
          ],
          'mixes': [],
          'videos': [],
          'artists': [],
          'playlists': [
            {
              'playlistId': 'PL123',
              'title': 'Top Latin Hits',
              'channelTitle': 'HitsChannel',
              'thumbnailUrl': 'https://img/cover.jpg',
              'rank': 1,
            },
          ],
        },
      });
      final service = MusicServerService(api: api as ApiService);
      final result = await service.searchSongs('latin');

      expect(result.playlists, hasLength(1));
      expect(result.playlists.first.playlistId, 'PL123');
      expect(result.playlists.first.title, 'Top Latin Hits');
      expect(result.playlists.first.channelTitle, 'HitsChannel');
      expect(result.playlists.first.thumbnailUrl, 'https://img/cover.jpg');
      expect(result.songs, hasLength(1));
    });

    test('missing playlists array yields empty list (backwards compatible)',
        () async {
      final api = _MockApi({
        '/songs/search-youtube': {
          'songs': [],
          'mixes': [],
          'videos': [],
          'artists': [],
        },
      });
      final service = MusicServerService(api: api as ApiService);
      final result = await service.searchSongs('anything');
      expect(result.playlists, isEmpty);
      expect(result.isEmpty, isTrue);
    });
  });

  group('getPlaylistTracks', () {
    test('requests tracks endpoint and maps songs', () async {
      final api = _MockApi({
        '/songs/playlists/PL123/tracks': [
          {
            'id': 'doc-1',
            'title': 'Known Song',
            'artistName': 'Artist',
            'youtubeId': 'vid1',
            'thumbnailUrl': 'https://img/1.jpg',
            'duration': 200,
            'rank': 1,
            'genres': ['pop'],
            'tags': [],
          },
          {
            // Unknown video: empty title/artist, still playable
            'title': '',
            'artistName': '',
            'youtubeId': 'vid2',
            'duration': 0,
            'thumbnailUrl': '',
            'genres': [],
            'tags': [],
            'rank': 2,
          },
        ],
      });
      final service = MusicServerService(api: api as ApiService);
      final tracks = await service.getPlaylistTracks('PL123');

      expect(api.paths.first, '/songs/playlists/PL123/tracks?limit=50');
      expect(tracks, hasLength(2));
      expect(tracks.first.serverId, 'doc-1');
      expect(tracks.first.title, 'Known Song');
      expect(tracks.last.id, 'vid2');
      expect(tracks.last.title, isEmpty);
    });

    test('returns empty list on error', () async {
      final api = _MockApi({});
      final service = MusicServerService(api: api as ApiService);
      final tracks = await service.getPlaylistTracks('PL404');
      expect(tracks, isEmpty);
    });
  });

  group('SearchPlaylist.fromJson', () {
    test('handles missing optional fields', () {
      final p = SearchPlaylist.fromJson({'playlistId': 'PL9', 'title': 'X'});
      expect(p.playlistId, 'PL9');
      expect(p.channelTitle, isEmpty);
      expect(p.thumbnailUrl, isEmpty);
      expect(p.rank, 0);
    });
  });
}
