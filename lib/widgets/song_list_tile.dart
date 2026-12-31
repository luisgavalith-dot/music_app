import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import '../l10n/app_localizations.dart';
import '../models/music_models.dart';
import '../providers/music_player_provider.dart';
import '../providers/auth_provider.dart';
import '../providers/download_manager.dart';
import '../services/native_file_share.dart';
import '../screens/player_screen.dart';
import 'cached_thumb.dart';

class SongListTile extends StatefulWidget {
  final Song song;
  final bool isLoading;
  final VoidCallback? onRemove;
  final List<Song>? queue;
  final VoidCallback? onTap;
  final bool showDownload;
  final bool isDownloading;

  const SongListTile({
    super.key,
    required this.song,
    this.isLoading = false,
    this.onRemove,
    this.queue,
    this.onTap,
    this.showDownload = true,
    this.isDownloading = false,
  });

  @override
  State<SongListTile> createState() => _SongListTileState();
}

class _SongListTileState extends State<SongListTile>
    with SingleTickerProviderStateMixin {
  bool _isPressed = false;
  late final AnimationController _eqController;

  @override
  void initState() {
    super.initState();
    _eqController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _eqController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final primaryColor = Theme.of(context).colorScheme.primary;
    final l10n = AppLocalizations.of(context)!;
    final player = context.read<MusicPlayerProvider>();

    return Selector<MusicPlayerProvider, ({String? id, bool playing})>(
      selector: (_, p) => (id: p.currentSong?.id, playing: p.isPlaying),
      builder: (context, state, _) {
        final isCurrent = state.id == widget.song.id;

        return Semantics(
          label: 'Song row ${widget.song.title}',
          button: true,
          child: Dismissible(
            key: Key('swipe_${widget.song.id}'),
            confirmDismiss: (direction) async {
              if (direction == DismissDirection.startToEnd) {
                HapticFeedback.mediumImpact();
                player.addSuggestedToQueue(widget.song);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(AppLocalizations.of(context)!
                        .songAddedToQueue(widget.song.title)),
                    behavior: SnackBarBehavior.floating,
                    duration: const Duration(seconds: 1),
                  ),
                );
              } else if (direction == DismissDirection.endToStart) {
                HapticFeedback.mediumImpact();
                player.toggleLike(widget.song);
              }
              return false;
            },
            background: Container(
              color: Colors.blue.withValues(alpha: 0.15),
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.only(left: 24),
              child: const Icon(Icons.playlist_add_rounded,
                  color: Colors.blue, size: 28),
            ),
            secondaryBackground: Container(
              color: Colors.pink.withValues(alpha: 0.15),
              alignment: Alignment.centerRight,
              padding: const EdgeInsets.only(right: 24),
              child: const Icon(Icons.favorite_rounded,
                  color: Colors.pink, size: 28),
            ),
            child: GestureDetector(
              onTapDown: (_) => setState(() => _isPressed = true),
              onTapUp: (_) => setState(() => _isPressed = false),
              onTapCancel: () => setState(() => _isPressed = false),
              child: AnimatedScale(
                scale: _isPressed ? 0.98 : 1.0,
                duration: const Duration(milliseconds: 100),
                child: InkWell(
                  onTap: widget.onTap ??
                      () {
                        if (player.currentSong?.id == widget.song.id) {
                          Navigator.push(
                              context,
                              MaterialPageRoute(
                                  builder: (_) => const PlayerScreen()));
                        } else {
                          player.playSong(widget.song, queue: widget.queue);
                        }
                      },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 10),
                    child: Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              CachedThumb(
                                imageUrl: widget.song.imageUrl,
                                width: 52,
                                height: 52,
                                fallback: _defaultCover(),
                              ),
                              if (widget.isLoading)
                                Container(
                                  width: 52,
                                  height: 52,
                                  color: Colors.black54,
                                  child: const Center(
                                    child: SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2, color: Colors.white),
                                    ),
                                  ),
                                ),
                              if (isCurrent && !widget.isLoading)
                                Container(
                                  width: 52,
                                  height: 52,
                                  color: Colors.black54,
                                  child: Center(
                                    child: _EqualizerIcon(
                                      controller: _eqController,
                                      playing: state.playing,
                                      color: primaryColor,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.song.title,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color:
                                      isCurrent ? primaryColor : Colors.white,
                                  fontWeight: isCurrent
                                      ? FontWeight.w900
                                      : FontWeight.w700,
                                  fontSize: 15,
                                  letterSpacing: -0.2,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                widget.song.artist,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: isCurrent
                                      ? primaryColor.withValues(alpha: 0.7)
                                      : Colors.white38,
                                  fontWeight: isCurrent
                                      ? FontWeight.bold
                                      : FontWeight.w600,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (widget.isDownloading)
                              const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Colors.white),
                              )
                            else if (widget.showDownload)
                              Builder(builder: (context) {
                                final downloads =
                                    context.watch<DownloadManager>();
                                final status =
                                    downloads.statusFor(widget.song.id);
                                final task = downloads.taskFor(widget.song.id);
                                if (status == DownloadStatus.queued ||
                                    status == DownloadStatus.resolving ||
                                    status == DownloadStatus.downloading) {
                                  return SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      value:
                                          status == DownloadStatus.downloading
                                              ? task?.progress
                                              : null,
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  );
                                }
                                if (status == DownloadStatus.completed) {
                                  return Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.download_done_rounded,
                                        size: 22,
                                        color: primaryColor,
                                      ),
                                      IconButton(
                                        icon: const Icon(
                                            Icons.more_vert_rounded,
                                            size: 22,
                                            color: Colors.white24),
                                        onPressed: () {
                                          HapticFeedback.lightImpact();
                                          _showOptions(context, l10n);
                                        },
                                      ),
                                    ],
                                  );
                                }
                                if (!context
                                    .watch<AuthProvider>()
                                    .canDownload) {
                                  return const SizedBox.shrink();
                                }
                                return IconButton(
                                  icon: Icon(
                                    status == DownloadStatus.failed
                                        ? Icons.refresh_rounded
                                        : Icons.download_rounded,
                                    size: 22,
                                    color: status == DownloadStatus.failed
                                        ? Colors.redAccent
                                        : Colors.white24,
                                  ),
                                  onPressed: () {
                                    if (status == DownloadStatus.failed) {
                                      downloads.retry(widget.song.id);
                                    } else {
                                      downloads.enqueue(widget.song);
                                    }
                                  },
                                );
                              }),
                            if (widget.onRemove != null)
                              IconButton(
                                icon: const Icon(Icons.more_vert_rounded,
                                    size: 22, color: Colors.white24),
                                onPressed: () {
                                  HapticFeedback.lightImpact();
                                  _showOptions(context, l10n);
                                },
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  void _showOptions(BuildContext context, AppLocalizations l10n) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        decoration: BoxDecoration(
          color: Colors.grey[900],
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading:
                    const Icon(Icons.ios_share_rounded, color: Colors.white70),
                title: Text(AppLocalizations.of(context)!.songShareFile,
                    style: const TextStyle(
                        color: Colors.white, fontWeight: FontWeight.bold)),
                onTap: () {
                  Navigator.pop(ctx);
                  _shareSongFile(context);
                },
              ),
              ListTile(
                leading: const Icon(Icons.delete_outline_rounded,
                    color: Colors.redAccent),
                title: Text(AppLocalizations.of(context)!.songRemoveFromLibrary,
                    style: const TextStyle(
                        color: Colors.redAccent, fontWeight: FontWeight.bold)),
                onTap: () {
                  Navigator.pop(ctx);
                  widget.onRemove?.call();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _shareSongFile(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppLocalizations.of(context)!;
    final path = await context
        .read<DownloadManager>()
        .storage
        .getDownloadedPath(widget.song);
    if (!mounted) return;
    if (path == null) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.songNotDownloaded)),
      );
      return;
    }
    // Copy to a temp file named "Title - Artist" so the share sheet
    // (and WhatsApp) shows a friendly name instead of the video ID.
    // The extension and MIME type come from the file's actual content
    // (magic bytes), not from the stored name — downloads are always
    // saved as <id>.mp4 even when the stream is Opus/WebM (quality cap).
    final detected = await _detectAudioFormat(File(path));
    final safeName = '${widget.song.title} - ${widget.song.artist}'
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
        .trim();
    final tempDir = await getTemporaryDirectory();
    final namedFile = File('${tempDir.path}/$safeName.${detected.extension}');
    await File(path).copy(namedFile.path);

    await NativeFileShare.shareFile(
      namedFile.path,
      text: '${widget.song.title} — ${widget.song.artist}',
    );
  }

  /// Sniffs the first bytes of [file] to determine the real audio container.
  /// Falls back to m4a/audio/mp4 (the most common YouTube audio format).
  static Future<({String extension, String mimeType})> _detectAudioFormat(
      File file) async {
    final header = <int>[];
    try {
      await for (final chunk
          in file.openRead(0, 16).timeout(const Duration(seconds: 5))) {
        header.addAll(chunk);
        if (header.length >= 16) break;
      }
    } catch (_) {
      header.clear();
    }

    // MP4/M4A: bytes 4-7 are 'ftyp'
    if (header.length >= 8 &&
        header[4] == 0x66 && // f
        header[5] == 0x74 && // t
        header[6] == 0x79 && // y
        header[7] == 0x70) {
      return (extension: 'm4a', mimeType: 'audio/mp4');
    }
    // Ogg (Opus audio): 'OggS'
    if (header.length >= 4 &&
        header[0] == 0x4F && // O
        header[1] == 0x67 && // g
        header[2] == 0x67 && // g
        header[3] == 0x53) {
      // S
      return (extension: 'opus', mimeType: 'audio/ogg');
    }
    // WebM / Matroska (EBML): 0x1A45DFA3
    if (header.length >= 4 &&
        header[0] == 0x1A &&
        header[1] == 0x45 &&
        header[2] == 0xDF &&
        header[3] == 0xA3) {
      return (extension: 'weba', mimeType: 'audio/webm');
    }
    // MP3: ID3 tag or frame sync 0xFFEx
    if ((header.length >= 3 &&
            header[0] == 0x49 &&
            header[1] == 0x44 &&
            header[2] == 0x33) ||
        (header.length >= 2 &&
            header[0] == 0xFF &&
            (header[1] & 0xE0) == 0xE0)) {
      return (extension: 'mp3', mimeType: 'audio/mpeg');
    }
    return (extension: 'm4a', mimeType: 'audio/mp4');
  }

  Widget _defaultCover() => Container(
        width: 52,
        height: 52,
        color: Colors.grey[900],
        child: const Icon(Icons.music_note_rounded, color: Colors.white24),
      );
}

class _EqualizerIcon extends StatelessWidget {
  final AnimationController controller;
  final bool playing;
  final Color color;
  const _EqualizerIcon(
      {required this.controller, required this.playing, required this.color});

  @override
  Widget build(BuildContext context) {
    if (!playing) {
      return const Icon(Icons.pause_rounded, color: Colors.white, size: 20);
    }
    return AnimatedBuilder(
      animation: controller,
      builder: (_, __) => Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          _bar(0.4 + 0.6 * controller.value),
          const SizedBox(width: 2),
          _bar(1.0 - 0.5 * controller.value),
          const SizedBox(width: 2),
          _bar(0.6 + 0.4 * (1 - controller.value)),
        ],
      ),
    );
  }

  Widget _bar(double heightFactor) => Container(
        width: 3,
        height: 16 * heightFactor,
        decoration:
            BoxDecoration(color: color, borderRadius: BorderRadius.circular(1)),
      );
}
