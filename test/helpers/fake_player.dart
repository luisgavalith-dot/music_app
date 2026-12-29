import 'package:firebase_auth/firebase_auth.dart' show User;
import 'package:flutter/material.dart';
import 'package:music_app/models/music_models.dart';
import 'package:music_app/models/vibe.dart';
import 'package:music_app/providers/auth_provider.dart';
import 'package:music_app/providers/music_player_provider.dart';

/// Minimal fake [MusicPlayerProvider] for widget tests.
///
/// Extends [ChangeNotifier] so `Selector`/`Consumer` can addListener, and
/// implements only what the tested widgets read; everything else throws via
/// noSuchMethod.
class FakePlayer extends ChangeNotifier implements MusicPlayerProvider {
  FakePlayer({
    this.currentSong,
    bool isPlaying = false,
    bool isFastModeActive = false,
    String? activeVibeId,
    ({String vibeId, String? subCategoryId})? lastSavedVibe,
    List<Vibe>? vibes,
  })  : _isPlaying = isPlaying,
        _isFastModeActive = isFastModeActive,
        _activeVibeId = activeVibeId,
        _lastSavedVibe = lastSavedVibe,
        _vibes = vibes ?? const [];

  @override
  final Song? currentSong;
  @override
  bool get isPlaying => _isPlaying;
  final bool _isPlaying;
  @override
  bool get isFastModeActive => _isFastModeActive;
  bool _isFastModeActive;
  @override
  bool get isFetchingVibe => false;
  @override
  bool get isTransitioning => false;
  @override
  String? get genreRadioLabel => null;
  @override
  bool get isFetchingSuggestions => false;
  @override
  bool get isInitialized => true;
  @override
  String? get activeVibeId => _activeVibeId;
  final String? _activeVibeId;
  @override
  ({String vibeId, String? subCategoryId})? get lastSavedVibe => _lastSavedVibe;
  final ({String vibeId, String? subCategoryId})? _lastSavedVibe;
  @override
  List<Vibe> get vibes => _vibes;
  final List<Vibe> _vibes;

  int playSongCalls = 0;
  Song? lastPlayedSong;
  List<Song>? lastPlayedQueue;

  @override
  Future<void> playSong(Song song,
      {List<Song>? queue, Duration? seekTo, bool fromQueue = false, String? searchQuery}) async {
    playSongCalls++;
    lastPlayedSong = song;
    lastPlayedQueue = queue;
  }

  int playFastModeCalls = 0;
  String? lastVibeId;
  String? lastSubCategoryId;

  @override
  Future<void> playFastMode(
      {required String vibeId, String? subCategoryId}) async {
    playFastModeCalls++;
    lastVibeId = vibeId;
    lastSubCategoryId = subCategoryId;
  }

  List<String> searchHistory = const [];
  final List<String> savedSearches = [];

  @override
  Future<List<String>> getSearchHistory() async => searchHistory;

  @override
  Future<void> saveSearch(String query) async {
    savedSearches.add(query);
  }

  final Set<String> loadingAudioIds = {};

  @override
  bool isLoadingAudio(String songId) => loadingAudioIds.contains(songId);

  int nextSongCalls = 0;
  int previousSongCalls = 0;

  @override
  void nextSong() => nextSongCalls++;

  @override
  void previousSong() => previousSongCalls++;

  final Set<String> likedIds = {};

  @override
  Future<bool> isLiked(String songId) async => likedIds.contains(songId);

  @override
  Stream<Duration> get positionStream => const Stream<Duration>.empty();

  @override
  Duration get totalDuration => const Duration(minutes: 3);

  @override
  Duration get currentPosition => Duration.zero;

  @override
  bool get isShuffled => false;
  @override
  bool get isRepeating => false;
  @override
  bool get autoAddSuggestions => false;
  @override
  int get currentIndex => 0;
  @override
  List<Song> get queue => const [];
  @override
  List<Song> get pendingMix => const [];

  int toggleShuffleCalls = 0;
  @override
  void toggleShuffle() => toggleShuffleCalls++;

  int toggleRepeatCalls = 0;
  @override
  void toggleRepeat() => toggleRepeatCalls++;

  int toggleAutoAddCalls = 0;
  @override
  void toggleAutoAddSuggestions() => toggleAutoAddCalls++;

  int pauseCalls = 0;
  @override
  Future<void> pause() async => pauseCalls++;

  int resumeCalls = 0;
  @override
  Future<void> resume() async => resumeCalls++;

  int seekToCalls = 0;
  @override
  Future<void> seekTo(Duration position) async => seekToCalls++;

  int toggleLikeCalls = 0;
  @override
  Future<void> toggleLike(Song song) async => toggleLikeCalls++;

  int removeFromQueueCalls = 0;
  @override
  void removeFromQueue(Song song) => removeFromQueueCalls++;

  final List<String> removedFromLibraryIds = [];
  @override
  Future<bool> removeSongFromLibrary(String songId) async {
    removedFromLibraryCalls++;
    removedFromLibraryIds.add(songId);
    return true;
  }

  int removedFromLibraryCalls = 0;

  List<String> deletedPlaylistIds = [];
  Map<String, List<Song>> orphanedSongsByPlaylist = {};

  @override
  Future<List<Song>> deletePlaylist(String id) async {
    deletedPlaylistIds.add(id);
    return orphanedSongsByPlaylist[id] ?? const [];
  }

  int reorderQueueCalls = 0;
  @override
  void reorderQueue(int oldIndex, int newIndex) => reorderQueueCalls++;

  List<Song> mostLikedSongs = const [];
  List<Playlist> playlists = const [];

  @override
  Future<List<Song>> getMostLikedFromHistory() async => mostLikedSongs;

  @override
  Future<List<Playlist>> loadPlaylists() async => playlists;

  void activateFastMode() {
    _isFastModeActive = true;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Song fakeSong(String id, {String? title, String artist = 'Test Artist'}) => Song(
      id: id,
      title: title ?? 'Song $id',
      artist: artist,
      album: 'Album',
      imageUrl: '',
      originalName: title ?? 'Song $id',
      audioUrl: '',
      duration: const Duration(minutes: 3),
    );

/// Fake [AuthProvider] — the real one touches FirebaseAuth in its
/// constructor, which is unavailable in widget tests.
class FakeAuthProvider extends ChangeNotifier implements AuthProvider {
  FakeAuthProvider({this.isAdmin = false, this.isSignedIn = true});

  @override
  bool get canDownload => true;

  @override
  final bool isAdmin;

  @override
  final bool isSignedIn;

  @override
  User? get user => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
