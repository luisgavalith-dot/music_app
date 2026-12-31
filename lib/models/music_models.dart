enum SongType { song, mix, video }

class Song {
  final String id; // YouTube video ID
  final String serverId; // Firestore document ID (empty if not from server)
  final String title;
  final String artist;
  final String album;
  final String imageUrl;
  final String
      originalName; // raw/uncleaned name (e.g. YouTube video title before cleaning)
  final DateTime?
      releaseDate; // release date from metadata APIs (Apple Music, Deezer, MusicBrainz)
  String audioUrl;
  final Duration duration;
  final List<String> genres; // genre tags from server
  String? streamUrl;
  DateTime? streamUrlExpiresAt;
  final SongType type;

  Song({
    required this.id,
    this.serverId = '',
    required this.title,
    required this.artist,
    required this.album,
    required this.imageUrl,
    required this.originalName,
    required this.audioUrl,
    required this.duration,
    this.genres = const [],
    this.streamUrl,
    this.streamUrlExpiresAt,
    this.type = SongType.song,
    this.releaseDate,
  });

  bool get hasValidStreamUrl =>
      streamUrl != null &&
      streamUrl!.isNotEmpty &&
      (streamUrlExpiresAt == null ||
          streamUrlExpiresAt!.isAfter(DateTime.now()));

  factory Song.fromJson(Map<String, dynamic> json) {
    return Song(
      id: json['id'],
      serverId: json['serverId'] ?? '',
      title: json['title'],
      artist: json['artist'],
      album: json['album'] ?? '',
      imageUrl: json['imageUrl'] ?? '',
      originalName: json['originalName'] ?? json['title'] ?? '',
      audioUrl: json['audioUrl'] ?? '',
      duration: Duration(seconds: json['duration'] ?? 0),
      genres: List<String>.from(json['genres'] ?? []),
      streamUrl: json['streamUrl'] as String?,
      streamUrlExpiresAt: json['streamUrlExpiresAt'] != null
          ? DateTime.tryParse(json['streamUrlExpiresAt'])
          : null,
      type: SongType.values.firstWhere(
        (e) => e.name == (json['type'] ?? 'song'),
        orElse: () => SongType.song,
      ),
      releaseDate: json['releaseDate'] != null
          ? DateTime.tryParse(json['releaseDate'])
          : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'serverId': serverId,
        'title': title,
        'artist': artist,
        'album': album,
        'imageUrl': imageUrl,
        'originalName': originalName,
        'audioUrl': audioUrl,
        'duration': duration.inSeconds,
        'genres': genres,
        'type': type.name,
        if (releaseDate != null) 'releaseDate': releaseDate!.toIso8601String(),
        if (streamUrl != null) 'streamUrl': streamUrl,
        if (streamUrlExpiresAt != null)
          'streamUrlExpiresAt': streamUrlExpiresAt!.toIso8601String(),
      };

  Song copyWith({
    String? id,
    String? serverId,
    String? title,
    String? artist,
    String? album,
    String? imageUrl,
    String? originalName,
    String? audioUrl,
    Duration? duration,
    List<String>? genres,
    String? streamUrl,
    DateTime? streamUrlExpiresAt,
    DateTime? releaseDate,
    SongType? type,
  }) {
    return Song(
      id: id ?? this.id,
      serverId: serverId ?? this.serverId,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      album: album ?? this.album,
      imageUrl: imageUrl ?? this.imageUrl,
      originalName: originalName ?? this.originalName,
      audioUrl: audioUrl ?? this.audioUrl,
      duration: duration ?? this.duration,
      genres: genres ?? this.genres,
      streamUrl: streamUrl ?? this.streamUrl,
      streamUrlExpiresAt: streamUrlExpiresAt ?? this.streamUrlExpiresAt,
      type: type ?? this.type,
      releaseDate: releaseDate ?? this.releaseDate,
    );
  }
}

/// A YouTube playlist found in search results (not yet resolved to tracks).
class SearchPlaylist {
  final String playlistId;
  final String title;
  final String channelTitle;
  final String thumbnailUrl;
  final int rank;
  const SearchPlaylist({
    required this.playlistId,
    required this.title,
    this.channelTitle = '',
    this.thumbnailUrl = '',
    this.rank = 0,
  });

  factory SearchPlaylist.fromJson(Map<String, dynamic> json) => SearchPlaylist(
        playlistId: (json['playlistId'] ?? '') as String,
        title: (json['title'] ?? '') as String,
        channelTitle: (json['channelTitle'] ?? '') as String,
        thumbnailUrl: (json['thumbnailUrl'] ?? '') as String,
        rank: (json['rank'] as num?)?.toInt() ?? 0,
      );
}

class MusicSearchResult {
  final List<Song> songs;
  final List<Song> mixes;
  final List<Song> videos;
  final List<String> artists; // artist names for now, expand later
  final List<SearchPlaylist> playlists;
  final bool hasMoreSongs;
  const MusicSearchResult({
    this.songs = const [],
    this.mixes = const [],
    this.videos = const [],
    this.artists = const [],
    this.playlists = const [],
    this.hasMoreSongs = false,
  });
  bool get isEmpty =>
      songs.isEmpty &&
      mixes.isEmpty &&
      videos.isEmpty &&
      artists.isEmpty &&
      playlists.isEmpty;
}

class Playlist {
  final String id;
  final String name;
  final String imageUrl;
  final List<Song> songs;

  Playlist({
    required this.id,
    required this.name,
    required this.imageUrl,
    required this.songs,
  });
}

class Album {
  final String id;
  final String name;
  final String artist;
  final String imageUrl;
  final List<Song> songs;

  Album({
    required this.id,
    required this.name,
    required this.artist,
    required this.imageUrl,
    required this.songs,
  });
}
