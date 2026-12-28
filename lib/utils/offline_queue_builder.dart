/// Builds a ranked offline playback queue from downloaded songs.
///
/// Ranking signals (in priority order):
/// 1. Genre overlap with the seed song (`Song.genres`, server tags).
/// 2. Same artist as the seed.
/// 3. Playlist neighbor: appears in a playlist that also contains the seed
///    or a same-genre song (taste neighbor).
/// 4. Everything else — generic fallback, always at the tail.
///
/// The result is a ranked block, NOT a shuffle: best matches first so the
/// offline experience stays coherent with what the user was listening to.
library;

import '../models/music_models.dart';

/// Normalizes a genre tag for comparison (lowercase, trimmed).
String _normalizeGenre(String genre) => genre.toLowerCase().trim();

/// How strongly a downloaded song matches the seed song.
enum OfflineMatchLevel {
  /// Shares at least one genre tag with the seed.
  sameGenre,

  /// No shared genre, but same artist.
  sameArtist,

  /// No shared genre/artist, but appears in a playlist that also contains
  /// the seed or a same-genre song (taste neighbor).
  playlistNeighbor,

  /// No signal — generic fallback, always placed at the tail.
  fallback,
}

/// One ranked candidate with its match level.
class RankedSong {
  final Song song;
  final OfflineMatchLevel level;

  const RankedSong(this.song, this.level);
}

/// Ranks [downloaded] songs against [seed] using genre, artist and playlist
/// signals. Returns candidates ordered best-match-first. The seed itself and
/// duplicates are excluded.
List<RankedSong> rankOfflineSongs({
  required Song seed,
  required List<Song> downloaded,
  List<Playlist> playlists = const [],
}) {
  final seedGenres = seed.genres.map(_normalizeGenre).where((g) => g.isNotEmpty).toSet();
  final seedArtist = seed.artist.toLowerCase().trim();

  // Downloaded songs that share at least one genre with the seed — used to
  // detect "taste neighbors" inside playlists.
  final genreSongIds = <String>{
    for (final s in downloaded)
      if (s.id != seed.id &&
          s.genres.map(_normalizeGenre).where((g) => g.isNotEmpty).any(seedGenres.contains))
        s.id,
  };

  // Playlists that contain the seed or a same-genre song define the user's
  // current taste context; their other songs are taste neighbors.
  final playlistNeighbors = <String>{};
  for (final pl in playlists) {
    final songIds = pl.songs.map((s) => s.id).toSet();
    if (songIds.contains(seed.id) || songIds.any(genreSongIds.contains)) {
      playlistNeighbors.addAll(songIds);
    }
  }
  playlistNeighbors.remove(seed.id);

  final ranked = <RankedSong>[];
  final seen = <String>{seed.id};
  for (final s in downloaded) {
    if (seen.contains(s.id)) continue;
    seen.add(s.id);

    final songGenres = s.genres.map(_normalizeGenre).where((g) => g.isNotEmpty).toSet();
    if (seedGenres.intersection(songGenres).isNotEmpty) {
      ranked.add(RankedSong(s, OfflineMatchLevel.sameGenre));
    } else if (seedArtist.isNotEmpty && s.artist.toLowerCase().trim() == seedArtist) {
      ranked.add(RankedSong(s, OfflineMatchLevel.sameArtist));
    } else if (playlistNeighbors.contains(s.id)) {
      ranked.add(RankedSong(s, OfflineMatchLevel.playlistNeighbor));
    } else {
      ranked.add(RankedSong(s, OfflineMatchLevel.fallback));
    }
  }
  return ranked;
}

/// Expands a ranked list into a playable queue: same-genre block first
/// (shuffled for variety), then artist, then playlist neighbors, then the
/// generic fallback at the tail.
List<Song> buildOfflineQueue({
  required Song seed,
  required List<Song> downloaded,
  List<Playlist> playlists = const [],
}) {
  final ranked = rankOfflineSongs(seed: seed, downloaded: downloaded, playlists: playlists);
  Song pick(RankedSong r) => r.song;

  final sameGenre = ranked.where((r) => r.level == OfflineMatchLevel.sameGenre).map(pick).toList()
    ..shuffle();
  final sameArtist = ranked.where((r) => r.level == OfflineMatchLevel.sameArtist).map(pick).toList()
    ..shuffle();
  final neighbors = ranked.where((r) => r.level == OfflineMatchLevel.playlistNeighbor).map(pick).toList()
    ..shuffle();
  final fallback = ranked.where((r) => r.level == OfflineMatchLevel.fallback).map(pick).toList()
    ..shuffle();

  return [...sameGenre, ...sameArtist, ...neighbors, ...fallback];
}
