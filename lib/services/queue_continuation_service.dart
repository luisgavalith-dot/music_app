import 'dart:math' show max, min;

import '../models/music_models.dart';
import '../utils/logger.dart';
import 'download_service.dart';
import 'music_server_service.dart';

class QueueContinuationResult {
  final List<Song> songs;
  final String source;

  const QueueContinuationResult({
    this.songs = const [],
    this.source = 'none',
  });
}

class _RankedNextSong {
  final Song song;
  final double score;
  final int order;

  const _RankedNextSong(this.song, this.score, this.order);
}

/// Builds the next-song batch using the same logic as OfflineTune's SimilarMix:
/// use the current song as the seed, filter unrelated/variant/long tracks,
/// score by artist/genre/title/year, cap each artist and avoid consecutive
/// songs by the same artist.
///
/// Online and offline are separate modes. An online request never falls back
/// to downloads, and offline mode never calls the server.
class QueueContinuationService {
  static const int defaultLimit = 15;
  static const int minDurationSeconds = 60;
  static const int maxDurationSeconds = 600;
  static const int maxPerArtist = 2;

  static final RegExp _blockedTitle = RegExp(
    r'\b(live|en vivo|concierto|directo|cover|karaoke|karaoké|reaction|reacci[oó]n|tutorial|how to|full album|[aá]lbum completo|playlist|megamix|mix\s+\d|\d+\s*(hours?|horas?|hrs?)|slowed|reverb|sped up|speed up|nightcore|8d audio|instrumental|lofi|lo-fi|bass boosted|loop|ringtone|tono de llamada|behind the scenes|making of|trailer|entrevista|interview|audiolibro|podcast|compilation|recopilaci[oó]n|top \d+|grandes [eé]xitos|greatest hits)\b',
    caseSensitive: false,
  );
  static final RegExp _variantTitle = RegExp(
    r'\b(remix|rmx|edit|bootleg|mashup|versi[oó]n)\b',
    caseSensitive: false,
  );

  static const Set<String> _stopWords = {
    'the', 'you', 'and', 'my', 'your', 'love', 'me', 'to', 'in', 'of', 'is',
    'it', 'baby', 'with', 'for', 'on', 'not', 'feel', 'we', 'this', 'that',
    'all', 'night', 'when', 'down', 'dont', "don't", 'que', 'contigo',
    'como', 'para', 'una', 'uno',
  };

  static const Map<String, List<String>> _compatibleFamilies = {
    'rock': ['rock'],
    'electronic': ['electronic', 'pop'],
    'pop': ['pop', 'electronic', 'urban', 'folk', 'jazz'],
    'urban': ['urban', 'pop', 'reggae'],
    'reggae': ['reggae', 'urban'],
    'folk': ['folk', 'pop'],
    'jazz': ['jazz', 'pop'],
  };

  final MusicServerService _server;
  final DownloadService _downloads;
  QueueContinuationService({
    MusicServerService? server,
    DownloadService? downloads,
  })  : _server = server ?? MusicServerService(),
        _downloads = downloads ?? DownloadService();

  static bool shouldSchedule({
    required bool autoAddSuggestions,
    required bool isRepeating,
    required bool isFastMode,
    required bool hasCurrentSong,
    required int currentIndex,
    required int queueLength,
  }) =>
      autoAddSuggestions &&
      !isRepeating &&
      !isFastMode &&
      hasCurrentSong &&
      queueLength > 0 &&
      currentIndex == queueLength - 1;

  static bool canApply({
    required int token,
    required int currentToken,
    required bool autoAddSuggestions,
    required bool isRepeating,
    required bool isFastMode,
    required List<Song> snapshot,
    required List<Song> currentQueue,
    required String seedId,
  }) =>
      token == currentToken &&
      autoAddSuggestions &&
      !isRepeating &&
      !isFastMode &&
      currentQueue.isNotEmpty &&
      currentQueue.length == snapshot.length &&
      currentQueue.last.id == seedId;

  /// Builds an online-only batch when [isOnline] is true, or an offline-only
  /// batch from downloads when false. The two sources are never mixed.
  Future<QueueContinuationResult> fetchNext({
    required Song seed,
    required List<Song> currentQueue,
    required bool isOnline,
    int limit = defaultLimit,
  }) async {
    if (isOnline) {
      try {
        final result = await _server.getNextSongs(
          seed.id,
          excludeIds: currentQueue.map((s) => s.id).toList(),
          limit: max(limit, 20),
          minDurationSeconds: minDurationSeconds,
          maxDurationSeconds: maxDurationSeconds,
          maxPerArtist: maxPerArtist,
          seedTitle: seed.title,
          seedArtist: seed.artist,
          seedGenres: seed.genres,
          seedReleaseYear: seed.releaseDate?.year,
        );
        final fresh = buildMix(
          result.songs,
          seed: seed,
          currentQueue: currentQueue,
          limit: limit,
        );
        return QueueContinuationResult(
          songs: fresh,
          source: fresh.isEmpty ? 'none' : 'server:${result.source}',
        );
      } catch (e) {
        rlog('[QueueContinuation] server next-songs failed: $e');
        return const QueueContinuationResult(source: 'online-error');
      }
    }

    final downloaded = await _downloads.getDownloadedSongs();
    final offline = buildMix(
      downloaded,
      seed: seed,
      currentQueue: currentQueue,
      limit: limit,
      unknownDurationAllowed: true,
    );
    return QueueContinuationResult(
      songs: offline,
      source: offline.isEmpty ? 'none' : 'offline',
    );
  }

  static String normalizeMixText(String value) {
    var text = value.toLowerCase();
    const accents = {
      'á': 'a', 'à': 'a', 'ä': 'a', 'â': 'a',
      'é': 'e', 'è': 'e', 'ë': 'e', 'ê': 'e',
      'í': 'i', 'ì': 'i', 'ï': 'i', 'î': 'i',
      'ó': 'o', 'ò': 'o', 'ö': 'o', 'ô': 'o',
      'ú': 'u', 'ù': 'u', 'ü': 'u', 'û': 'u',
      'ñ': 'n', 'ç': 'c',
    };
    for (final entry in accents.entries) {
      text = text.replaceAll(entry.key, entry.value);
    }
    return text
        .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static String normalizeMixArtist(String value) {
    return normalizeMixText(value)
        .replaceAll(RegExp(r'\b(topic|vevo|official|music|tv)\b'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static String? mixGenreFamily(String value) {
    final genre = normalizeMixText(value);
    if (RegExp(r'(metal|rock|punk|grunge|alternat|indie|hardcore)').hasMatch(genre)) {
      return 'rock';
    }
    if (RegExp(r'(electronic|electronica|edm|dance|house|techno|trance|disco|dubstep|synth)')
        .hasMatch(genre)) {
      return 'electronic';
    }
    if (RegExp(r'(hip hop|hiphop|rap|trap|urban|reggaeton|r b|rnb|soul|funk)')
        .hasMatch(genre)) {
      return 'urban';
    }
    if (RegExp(r'(reggae|dancehall|ska)').hasMatch(genre)) return 'reggae';
    if (RegExp(r'(jazz|blues|classical|clasica|opera|soundtrack|banda sonora|orchestra|ambient)')
        .hasMatch(genre)) {
      return 'jazz';
    }
    if (RegExp(
      r'(folk|country|acoustic|acustic|flamenco|bolero|ranchera|regional|norteno|banda|cumbia|salsa|bachata|merengue|vallenato)',
    ).hasMatch(genre)) {
      return 'folk';
    }
    if (RegExp(r'(pop|latin|latino|k pop|j pop)').hasMatch(genre)) return 'pop';
    return null;
  }

  static int _genreMatch(Song seed, Song candidate) {
    if (seed.genres.isEmpty || candidate.genres.isEmpty) return 0;
    final seedNormalized =
        seed.genres.map(normalizeMixText).where((g) => g.isNotEmpty).toSet();
    if (candidate.genres
        .map(normalizeMixText)
        .any((g) => seedNormalized.contains(g))) {
      return 2;
    }

    final seedFamilies =
        seed.genres.map(mixGenreFamily).whereType<String>().toSet();
    final candidateFamilies =
        candidate.genres.map(mixGenreFamily).whereType<String>().toSet();
    for (final seedFamily in seedFamilies) {
      for (final candidateFamily in candidateFamilies) {
        if ((_compatibleFamilies[seedFamily] ?? const []).contains(candidateFamily)) {
          return 1;
        }
      }
    }
    return 0;
  }

  static bool isRelevantNextMixCandidate(Song seed, Song candidate) {
    final seedArtist = normalizeMixArtist(seed.artist);
    final candidateArtist = normalizeMixArtist(candidate.artist);
    if (seedArtist.isNotEmpty && seedArtist == candidateArtist) return true;
    return _genreMatch(seed, candidate) > 0;
  }

  static bool _isBlockedTitle(String title, String seedTitle) {
    final normalized = normalizeMixText(title);
    if (normalized.isEmpty || normalized == normalizeMixText(seedTitle)) return true;
    return _blockedTitle.hasMatch(title) || _variantTitle.hasMatch(title);
  }

  static List<String> _titleTokens(String title) => normalizeMixText(title)
      .split(' ')
      .where((token) => token.length > 2 && !_stopWords.contains(token))
      .toList();

  static double _score(Song seed, Song candidate) {
    var score = 0.0;
    final seedArtist = normalizeMixArtist(seed.artist);
    if (seedArtist.isNotEmpty && seedArtist == normalizeMixArtist(candidate.artist)) {
      score += 4;
    }

    final genreMatch = _genreMatch(seed, candidate);
    score += genreMatch == 2 ? 3 : genreMatch == 1 ? 1.5 : 0;

    final seedTokens = _titleTokens(seed.title).toSet();
    final sharedTokens =
        _titleTokens(candidate.title).where(seedTokens.contains).length;
    score += min(2.0, sharedTokens * 0.5);

    if (seed.releaseDate != null && candidate.releaseDate != null) {
      final difference =
          (seed.releaseDate!.year - candidate.releaseDate!.year).abs();
      if (difference <= 20) score += max(0.0, 1 - difference / 20);
    }
    return score;
  }

  /// Applies the OfflineTune-like SimilarMix analysis to [candidates].
  ///
  /// Candidates must be the same artist as [seed] or share a genre family.
  static List<Song> buildMix(
    Iterable<Song> candidates, {
    required Song seed,
    required List<Song> currentQueue,
    int limit = defaultLimit,
    bool unknownDurationAllowed = false,
  }) {
    final excludedIds = <String>{
      seed.id,
      ...currentQueue.map((song) => song.id),
    };
    final seenCandidateIds = <String>{};
    final ranked = <_RankedNextSong>[];
    var order = 0;

    for (final candidate in candidates) {
      if (candidate.id.isEmpty ||
          excludedIds.contains(candidate.id) ||
          seenCandidateIds.contains(candidate.id)) {
        continue;
      }
      final duration = candidate.duration.inSeconds;
      if (duration > 0 &&
          (duration < minDurationSeconds || duration > maxDurationSeconds)) {
        continue;
      }
      if (duration <= 0 && !unknownDurationAllowed) continue;
      if (_isBlockedTitle(candidate.title, seed.title)) continue;
      if (!isRelevantNextMixCandidate(seed, candidate)) continue;

      seenCandidateIds.add(candidate.id);
      ranked.add(_RankedNextSong(candidate, _score(seed, candidate), order++));
    }

    ranked.sort((a, b) {
      final scoreCompare = b.score.compareTo(a.score);
      return scoreCompare != 0 ? scoreCompare : a.order.compareTo(b.order);
    });

    final picked = <Song>[];
    final pickedTitleKeys = <String>{};
    final artistCounts = <String, int>{};

    for (var index = 0; index < ranked.length; index++) {
      if (picked.length >= limit) break;
      final song = ranked[index].song;
      final titleKey = normalizeMixText(song.title);
      if (pickedTitleKeys.contains(titleKey)) continue;

      final artist = normalizeMixArtist(song.artist);
      final count = artistCounts[artist] ?? 0;
      if (artist.isNotEmpty && count >= maxPerArtist) continue;

      picked.add(song);
      pickedTitleKeys.add(titleKey);
      if (artist.isNotEmpty) artistCounts[artist] = count + 1;
    }

    // Prefer not to play two songs by the same artist back to back when the
    // selected batch contains a valid alternative artist.
    for (var i = 1; i < picked.length; i++) {
      final previousArtist = normalizeMixArtist(picked[i - 1].artist);
      final currentArtist = normalizeMixArtist(picked[i].artist);
      if (previousArtist.isEmpty || previousArtist != currentArtist) continue;
      final swapIndex = picked.indexWhere(
        (song) => normalizeMixArtist(song.artist) != currentArtist,
        i + 1,
      );
      if (swapIndex > i) {
        final swap = picked[swapIndex];
        picked[swapIndex] = picked[i];
        picked[i] = swap;
      }
    }
    return picked;
  }

  /// Kept for callers/tests that want only the defensive filtering step.
  ///
  /// Prefer [buildMix], which applies artist/genre relevance and scoring.
  static List<Song> filterCandidates(
    List<Song> candidates, {
    required List<Song> currentQueue,
    int limit = defaultLimit,
  }) {
    final excludeIds = currentQueue.map((s) => s.id).toSet();
    final seenIds = <String>{};
    final seenKeys = <String>{};
    final artistCounts = <String, int>{};
    final result = <Song>[];

    for (final song in candidates) {
      if (result.length >= limit) break;
      if (song.id.isEmpty || excludeIds.contains(song.id) || seenIds.contains(song.id)) {
        continue;
      }
      final title = song.title.trim().toLowerCase();
      final artist = song.artist.trim().toLowerCase();
      final key = title.isNotEmpty && artist.isNotEmpty
          ? '$title::$artist'
          : 'orig::${(song.originalName.isNotEmpty ? song.originalName : song.id).toLowerCase()}';
      if (seenKeys.contains(key)) continue;

      final seconds = song.duration.inSeconds;
      if (seconds > 0 && (seconds < minDurationSeconds || seconds > maxDurationSeconds)) {
        continue;
      }
      final count = artistCounts[artist] ?? 0;
      if (artist.isNotEmpty && count >= maxPerArtist) continue;

      seenIds.add(song.id);
      seenKeys.add(key);
      if (artist.isNotEmpty) artistCounts[artist] = count + 1;
      result.add(song);
    }
    return result;
  }
}
