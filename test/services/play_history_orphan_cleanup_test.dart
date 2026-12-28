import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_app/models/music_models.dart';
import 'package:music_app/services/play_history_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

Song _song(String id) => Song(
      id: id,
      title: 'Title $id',
      artist: 'Artist-$id',
      album: 'Album',
      imageUrl: '',
      originalName: 'Title $id',
      audioUrl: '',
      duration: const Duration(seconds: 180),
    );

Future<void> _seedPlaylists(List<Playlist> playlists) async {
  final encoded = jsonEncode(playlists
      .map((p) => {
            'id': p.id,
            'name': p.name,
            'imageUrl': p.imageUrl,
            'songs': p.songs
                .map((s) => {
                      'id': s.id,
                      'serverId': '',
                      'title': s.title,
                      'artist': s.artist,
                      'album': s.album,
                      'imageUrl': '',
                      'originalName': s.originalName,
                      'audioUrl': '',
                      'duration': s.duration.inSeconds,
                      'genres': s.genres,
                      'type': 'song',
                    })
                .toList(),
          })
      .toList());
  SharedPreferences.setMockInitialValues({
    'saved_playlists': encoded,
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('deletePlaylist removes orphan songs from known_songs and history', () async {
    await _seedPlaylists([
      Playlist(id: 'p1', name: 'P1', imageUrl: '', songs: [_song('orphan'), _song('shared')]),
      Playlist(id: 'p2', name: 'P2', imageUrl: '', songs: [_song('shared')]),
    ]);
    // Seed known_songs + history for both songs.
    final prefs = SharedPreferences.getInstance();
    final songsMap = {
      'orphan': {'id': 'orphan', 'title': 'Orphan'},
      'shared': {'id': 'shared', 'title': 'Shared'},
    };
    final historyData = {
      'orphan': {'playCount': 3, 'likedCount': 1},
      'shared': {'playCount': 2, 'likedCount': 0},
    };
    // ignore: invalid_use_of_visible_for_testing_member
    (await prefs).setString('known_songs', jsonEncode(songsMap));
    // ignore: invalid_use_of_visible_for_testing_member
    (await prefs).setString('play_history', jsonEncode(historyData));

    final service = PlayHistoryService();
    final orphans = await service.deletePlaylist('p1');

    expect(orphans.map((s) => s.id), ['orphan']);
    final songsAfter = jsonDecode((await prefs).getString('saved_playlists')!);
    expect((songsAfter as List).length, 1);
    expect((songsAfter.first as Map)['id'], 'p2');
    final knownSongs = jsonDecode((await prefs).getString('known_songs')!);
    expect(knownSongs.containsKey('orphan'), isFalse);
    expect(knownSongs.containsKey('shared'), isTrue);
    final historyAfter = jsonDecode((await prefs).getString('play_history')!);
    expect(historyAfter.containsKey('orphan'), isFalse);
    expect(historyAfter.containsKey('shared'), isTrue);
  });

  test('deletePlaylist keeps songs that are in other playlists', () async {
    await _seedPlaylists([
      Playlist(id: 'p1', name: 'P1', imageUrl: '', songs: [_song('a')]),
      Playlist(id: 'p2', name: 'P2', imageUrl: '', songs: [_song('a')]),
    ]);
    final service = PlayHistoryService();
    final orphans = await service.deletePlaylist('p1');
    expect(orphans, isEmpty);
    final playlists = await service.loadPlaylists();
    expect(playlists.length, 1);
    expect(playlists.first.songs.map((s) => s.id), ['a']);
  });

  test('deletePlaylist returns empty for unknown id', () async {
    await _seedPlaylists([
      Playlist(id: 'p1', name: 'P1', imageUrl: '', songs: [_song('a')]),
    ]);
    final service = PlayHistoryService();
    final orphans = await service.deletePlaylist('nope');
    expect(orphans, isEmpty);
    expect(await service.loadPlaylists().then((p) => p.length), 1);
  });

  test('removeSongFromLibrary drops metadata and history', () async {
    SharedPreferences.setMockInitialValues({});
    final service = PlayHistoryService();
    final song = _song('gone');
    await service.recordPlay(song, 100);

    // Unknown id: nothing removed.
    expect(await service.removeSongFromLibrary('missing'), isFalse);

    // Known id: metadata + history dropped.
    expect(await service.removeSongFromLibrary(song.id), isTrue);

    // Second call: nothing left to remove.
    expect(await service.removeSongFromLibrary(song.id), isFalse);
  });
}
