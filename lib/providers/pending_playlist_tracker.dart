import 'dart:async';

import '../models/music_models.dart';

/// Persistence seam for [PendingPlaylistTracker], injected so the tracking
/// logic is unit-testable without SharedPreferences or platform channels.
/// The production implementation delegates to [PlayHistoryService].
abstract class PendingPlaylistStore {
  /// Persist the in-progress pending playlist (survives app restarts).
  Future<void> save(String name, List<Song> songs, int likedCount);

  /// Drop the persisted pending playlist.
  Future<void> clear();

  /// Save a finished playlist to Recently Played.
  Future<void> savePlaylist(String name, List<Song> songs);
}

/// Tracks a search-initiated "pending playlist": the seed song the user
/// played from search results, plus the auto-generated suggestions that
/// follow it. If enough suggested songs are listened to long enough
/// (>= 30% liked), the playlist is saved to Recently Played; otherwise it
/// is silently dropped.
///
/// The seed song never counts toward the threshold — only suggestions do.
class PendingPlaylistTracker {
  PendingPlaylistTracker({required this.store});

  final PendingPlaylistStore store;

  String? _name;
  List<Song>? _songs;
  int _likedCount = 0;

  String? get name => _name;
  int get likedCount => _likedCount;
  bool get isActive => _name != null && _songs != null;

  /// Unmodifiable view of the tracked songs (seed first), or null when
  /// no playlist is being tracked.
  List<Song>? get songs => _songs == null ? null : List.unmodifiable(_songs!);

  /// Start tracking a search-initiated playlist with [song] as the seed.
  void arm(String name, Song song) {
    _name = name;
    _songs = [song];
    _likedCount = 0;
    unawaited(store.save(name, _songs!, _likedCount));
  }

  /// Stop tracking without saving (a non-search playback started).
  void clear() {
    _name = null;
    _songs = null;
    _likedCount = 0;
    unawaited(store.clear());
  }

  /// Restore in-progress tracking after an app restart. Empty song lists
  /// are ignored (nothing to save later).
  void restore(String name, List<Song> songs, int likedCount) {
    if (songs.isEmpty) return;
    _name = name;
    _songs = List.of(songs);
    _likedCount = likedCount;
  }

  /// A continuation/suggested song joined the playlist (it was appended to
  /// the queue and will auto-play). Persisted immediately so a restart
  /// keeps the full song list.
  void trackSuggested(Song song) {
    if (!isActive) return;
    _songs!.add(song);
    unawaited(store.save(_name!, _songs!, _likedCount));
  }

  /// Multiple candidates arrived (e.g. a seed-query search batch); track
  /// up to [take] songs not already tracked.
  void trackSuggestedAll(Iterable<Song> candidates, {int take = 5}) {
    if (!isActive) return;
    final existing = _songs!.map((s) => s.id).toSet();
    _songs!.addAll(
      candidates.where((s) => !existing.contains(s.id)).take(take),
    );
    unawaited(store.save(_name!, _songs!, _likedCount));
  }

  /// Record that [song] finished playing for [listenedSeconds]. Only
  /// suggested songs (not the seed) count toward the like threshold.
  ///
  /// A song counts as "liked" when it was listened to for at least half
  /// its duration, or at least 3 minutes for long tracks (>= 6 min).
  void markLiked(Song song, int listenedSeconds) {
    if (!isActive) return;
    final isSuggested = _songs!.skip(1).any((s) => s.id == song.id);
    if (!isSuggested) return;
    final durationSeconds = song.duration.inSeconds;
    final isLiked = durationSeconds >= 360
        ? listenedSeconds >= 180
        : listenedSeconds >= durationSeconds * 0.5;
    if (!isLiked) return;
    _likedCount++;
    _checkThreshold();
  }

  void _checkThreshold() {
    final suggested = _songs!.skip(1).toList();
    if (suggested.isEmpty) return;
    if (_likedCount / suggested.length >= 0.3) {
      final finishedName = _name!;
      final finishedSongs = List.of(_songs!);
      // Clear first so re-entrant markLiked calls during the async save
      // see an inactive tracker, then persist both transitions.
      _name = null;
      _songs = null;
      _likedCount = 0;
      unawaited(store.savePlaylist(finishedName, finishedSongs));
      unawaited(store.clear());
    }
  }
}
