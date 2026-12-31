import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../models/music_models.dart';
import '../providers/music_player_provider.dart';
import '../providers/theme_provider.dart';
import '../services/music_server_service.dart';
import '../widgets/cached_thumb.dart';
import '../widgets/song_list_tile.dart';
import '../widgets/animated_list_item.dart';

/// Detail screen for a YouTube playlist found in search results: fetches its
/// tracks from the server and offers Play (queue) and Save (local playlist,
/// which also syncs to the server when signed in).
class PlaylistDetailScreen extends StatefulWidget {
  final SearchPlaylist playlist;
  const PlaylistDetailScreen({super.key, required this.playlist});

  @override
  State<PlaylistDetailScreen> createState() => _PlaylistDetailScreenState();
}

class _PlaylistDetailScreenState extends State<PlaylistDetailScreen> {
  final MusicServerService _server = MusicServerService();
  List<Song>? _tracks;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _loadTracks();
  }

  Future<void> _loadTracks() async {
    final tracks = await _server.getPlaylistTracks(widget.playlist.playlistId);
    if (mounted) setState(() => _tracks = tracks);
  }

  Future<void> _play() async {
    final tracks = _tracks;
    if (tracks == null || tracks.isEmpty) return;
    final player = context.read<MusicPlayerProvider>();
    await player.playSong(tracks.first, queue: tracks);
  }

  Future<void> _save() async {
    final tracks = _tracks;
    if (tracks == null || tracks.isEmpty || _saving) return;
    setState(() => _saving = true);
    try {
      await context
          .read<MusicPlayerProvider>()
          .savePlaylist(widget.playlist.title, tracks);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(AppLocalizations.of(context)!.detailPlaylistSaved),
          behavior: SnackBarBehavior.floating,
        ));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final primary = context.watch<ThemeProvider>().accentColor;
    final tracks = _tracks;

    return Scaffold(
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            expandedHeight: 220,
            pinned: true,
            flexibleSpace: FlexibleSpaceBar(
              background: Stack(
                fit: StackFit.expand,
                children: [
                  CachedThumb(
                    imageUrl: widget.playlist.thumbnailUrl,
                    fallback: Container(color: Colors.white10),
                  ),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.transparent, Colors.black87],
                      ),
                    ),
                  ),
                  SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.playlist.title,
                            style: const TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w900,
                                color: Colors.white),
                          ),
                          if (widget.playlist.channelTitle.isNotEmpty)
                            Text(
                              widget.playlist.channelTitle,
                              style: const TextStyle(
                                  color: Colors.white60, fontSize: 13),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(backgroundColor: primary),
                      onPressed:
                          (tracks == null || tracks.isEmpty) ? null : _play,
                      icon: const Icon(Icons.play_arrow),
                      label: Text(l10n.detailPlay),
                    ),
                  ),
                  const SizedBox(width: 12),
                  OutlinedButton.icon(
                    onPressed: (tracks == null || tracks.isEmpty || _saving)
                        ? null
                        : _save,
                    icon: _saving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.bookmark_add_outlined),
                    label: Text(l10n.detailSave),
                  ),
                ],
              ),
            ),
          ),
          if (tracks == null)
            const SliverFillRemaining(
              child: Center(child: CircularProgressIndicator()),
            )
          else if (tracks.isEmpty)
            SliverFillRemaining(
              child: Center(
                child: Text(l10n.searchNoArtists,
                    style: const TextStyle(color: Colors.white38)),
              ),
            )
          else
            SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, i) {
                  if (i == tracks.length) return const SizedBox(height: 120);
                  return AnimatedListItem(
                    index: i,
                    child: SongListTile(
                      song: tracks[i],
                      showDownload: false,
                      onTap: () => context
                          .read<MusicPlayerProvider>()
                          .playSong(tracks[i], queue: tracks),
                    ),
                  );
                },
                childCount: tracks.length + 1,
              ),
            ),
        ],
      ),
    );
  }
}
