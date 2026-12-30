import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../l10n/app_localizations.dart';
import '../models/music_models.dart';
import '../providers/music_player_provider.dart';
import '../providers/download_manager.dart';
import '../services/download_service.dart';
import '../widgets/song_list_tile.dart';
import '../widgets/animated_list_item.dart';
import '../widgets/cached_thumb.dart';
import '../widgets/floating_particles.dart';

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> with SingleTickerProviderStateMixin {
  final _downloadService = DownloadService();
  late TabController _tabController;
  late AppLocalizations _l10n;
  DownloadManager? _downloadManager;
  String _downloadSignature = '';
  
  List<Song> _likedSongs = [];
  List<Song> _downloadedSongs = [];
  List<Playlist> _playlists = [];
  
  bool _offlineOnly = false;
  String _searchQuery = '';
  SongType? _selectedType;
  final Set<String> _selectedSongIds = {};
  bool _selectionMode = false;

  final List<List<Color>> _genreGradients = [
    [const Color(0xFF8E2DE2), const Color(0xFF4A00E0)], // Purple
    [const Color(0xFF00c6ff), const Color(0xFF0072ff)], // Blue
    [const Color(0xFFf953c6), const Color(0xFFb91d73)], // Pink
    [const Color(0xFF11998e), const Color(0xFF38ef7d)], // Green
    [const Color(0xFFff9966), const Color(0xFFff5e62)], // Orange
    [const Color(0xFF7b4397), const Color(0xFFdc2430)], // Red/Purple
    [const Color(0xFF000000), const Color(0xFF434343)], // Dark Grey
    [const Color(0xFF4568dc), const Color(0xFFb06ab3)], // Blue/Purple
  ];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    _tabController.addListener(() {
      if (_tabController.indexIsChanging) {
        HapticFeedback.selectionClick();
        setState(() {});
      }
    });
    _loadAll();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_downloadManager == null) {
      final manager = context.read<DownloadManager>();
      _downloadManager = manager;
      _downloadSignature = manager.tasks
          .map((t) => '${t.song.id}:${t.status.name}')
          .join('|');
      manager.addListener(_onDownloadsChanged);
    }
  }

  void _onDownloadsChanged() {
    if (!mounted) return;
    final manager = _downloadManager;
    if (manager == null) return;
    final signature = manager.tasks
        .map((t) => '${t.song.id}:${t.status.name}')
        .join('|');
    if (signature == _downloadSignature) return;
    _downloadSignature = signature;
    _loadAll();
  }

  @override
  void dispose() {
    _downloadManager?.removeListener(_onDownloadsChanged);
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    final provider = context.read<MusicPlayerProvider>();
    final liked = await provider.getMostLikedFromHistory();
    final downloaded = await _downloadService.getDownloadedSongs();
    final playlists = await provider.loadPlaylists();
    if (mounted) {
      setState(() {
        _likedSongs = liked;
        _downloadedSongs = downloaded;
        _playlists = playlists;
      });
    }
  }

  List<Song> get _displaySongs {
    var songs = _allSongsBase;
    if (_selectedType != null) {
      songs = songs.where((s) => s.type == _selectedType).toList();
    }
    if (_searchQuery.isNotEmpty) {
      final query = _searchQuery.toLowerCase();
      songs = songs.where((s) => 
        s.title.toLowerCase().contains(query) || s.artist.toLowerCase().contains(query)
      ).toList();
    }
    return songs;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    _l10n = l10n;
    final primaryColor = Theme.of(context).colorScheme.primary;
    
    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomRight,
                  end: Alignment.topLeft,
                  colors: [
                    primaryColor.withValues(alpha: 0.15),
                    Colors.black,
                  ],
                ),
              ),
            ),
          ),
          FloatingParticles(color: primaryColor),
          SafeArea(
            child: NestedScrollView(
              headerSliverBuilder: (context, innerBoxIsScrolled) => [
                SliverAppBar(
                  floating: true,
                  pinned: true,
                  snap: true,
                  expandedHeight: 120,
                  backgroundColor: Colors.transparent,
                  elevation: 0,
                  flexibleSpace: FlexibleSpaceBar(
                    centerTitle: false,
                    titlePadding: const EdgeInsets.only(left: 16, bottom: 62),
                    title: Text(l10n.libraryTitle, 
                      style: const TextStyle(
                        fontWeight: FontWeight.w900, 
                        fontSize: 26, 
                        letterSpacing: -1.0,
                        color: Colors.white,
                        shadows: [Shadow(color: Colors.black26, blurRadius: 10, offset: Offset(0, 2))],
                      ),
                    ),
                    background: ClipRect(
                      child: BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
                        child: Container(color: Colors.black.withValues(alpha: 0.15)),
                      ),
                    ),
                  ),
                  actions: [
                    _buildOfflineChip(),
                    IconButton(
                      onPressed: _showDownloadQualitySheet,
                      icon: const Icon(Icons.tune_rounded, size: 20, color: Colors.white60),
                      tooltip: l10n.downloadQualityTitle,
                    ),
                    const SizedBox(width: 12),
                  ],
                  bottom: PreferredSize(
                    preferredSize: const Size.fromHeight(70),
                    child: _buildGlassTabBar(),
                  ),
                ),
                SliverToBoxAdapter(
                  child: _buildSearchBar(),
                ),
              ],
              body: TabBarView(
                controller: _tabController,
                physics: const BouncingScrollPhysics(),
                children: [
                  _buildSongsTab(),
                  _buildPlaylistsTab(),
                  _buildArtistsTab(),
                  _buildGenresTab(),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGlassTabBar() {
    final primary = Theme.of(context).colorScheme.primary;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(25),
        border: Border.all(color: Colors.white.withValues(alpha: 0.05)),
      ),
      child: TabBar(
        controller: _tabController,
        isScrollable: true,
        tabAlignment: TabAlignment.start,
        dividerColor: Colors.transparent,
        indicator: BoxDecoration(
          color: primary,
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(
              color: primary.withValues(alpha: 0.4), 
              blurRadius: 12, 
              offset: const Offset(0, 4)
            ),
          ],
        ),
        indicatorSize: TabBarIndicatorSize.tab,
        labelColor: Colors.black,
        unselectedLabelColor: Colors.white60,
        labelStyle: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13),
        unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
        tabs: [
          Tab(
            child: Semantics(
              label: 'Songs tab',
              button: true,
              child: Text('  Songs  '),
            ),
          ),
          Tab(
            child: Semantics(
              label: 'Playlists tab',
              button: true,
              child: Text('  Playlists  '),
            ),
          ),
          Tab(
            child: Semantics(
              label: 'Artists tab',
              button: true,
              child: Text('  Artists  '),
            ),
          ),
          Tab(
            child: Semantics(
              label: 'Genres tab',
              button: true,
              child: Text('  Genres  '),
            ),
          ),
        ],
      ),
    );
  }

  void _showDownloadQualitySheet() {
    HapticFeedback.mediumImpact();
    final l10n = _l10n;
    final manager = context.read<DownloadManager>();
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return Container(
          decoration: BoxDecoration(
            color: const Color(0xFF0F0F0F),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(40)),
            border: Border.all(color: Colors.white.withValues(alpha: 0.05)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                margin: const EdgeInsets.symmetric(vertical: 16),
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.downloadQualityTitle,
                      style: const TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w900,
                        color: Colors.white,
                        letterSpacing: -0.5,
                      ),
                    ),
                    Text(
                      l10n.downloadQualitySubtitle,
                      style: const TextStyle(
                        color: Colors.white38,
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              AnimatedBuilder(
                animation: manager,
                builder: (context, _) {
                  final current = manager.quality;
                  return Column(
                    children: [
                      _qualityOption(
                        context,
                        manager: manager,
                        quality: DownloadQuality.high,
                        title: l10n.downloadQualityHigh,
                        subtitle: l10n.downloadQualityHighSubtitle,
                        icon: Icons.high_quality_rounded,
                        selected: current == DownloadQuality.high,
                      ),
                      _qualityOption(
                        context,
                        manager: manager,
                        quality: DownloadQuality.medium,
                        title: l10n.downloadQualityMedium,
                        subtitle: l10n.downloadQualityMediumSubtitle,
                        icon: Icons.graphic_eq_rounded,
                        selected: current == DownloadQuality.medium,
                      ),
                      _qualityOption(
                        context,
                        manager: manager,
                        quality: DownloadQuality.low,
                        title: l10n.downloadQualityLow,
                        subtitle: l10n.downloadQualityLowSubtitle,
                        icon: Icons.compress_rounded,
                        selected: current == DownloadQuality.low,
                      ),
                      const SizedBox(height: 24),
                    ],
                  );
                },
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _qualityOption(
    BuildContext context, {
    required DownloadManager manager,
    required DownloadQuality quality,
    required String title,
    required String subtitle,
    required IconData icon,
    required bool selected,
  }) {
    final primary = Theme.of(context).colorScheme.primary;
    return InkWell(
      onTap: () {
        HapticFeedback.selectionClick();
        manager.setQuality(quality);
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        child: Row(
          children: [
            Icon(
              selected ? Icons.check_circle_rounded : icon,
              size: 24,
              color: selected ? primary : Colors.white38,
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: selected ? primary : Colors.white,
                    ),
                  ),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      fontSize: 12,
                      color: Colors.white38,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOfflineChip() {
    final primary = Theme.of(context).colorScheme.primary;
    return FilterChip(
      label: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            _offlineOnly ? Icons.offline_bolt : Icons.offline_bolt_outlined, 
            size: 16, color: _offlineOnly ? Colors.black : Colors.white60,
          ),
          const SizedBox(width: 6),
          Text(_l10n.libraryOffline, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 1.0)),
        ],
      ),
      selected: _offlineOnly,
      onSelected: (v) {
        HapticFeedback.mediumImpact();
        setState(() => _offlineOnly = v);
      },
      selectedColor: primary,
      backgroundColor: Colors.white.withValues(alpha: 0.05),
      showCheckmark: false,
      shape: StadiumBorder(side: BorderSide(color: _offlineOnly ? Colors.transparent : Colors.white10)),
    );
  }

  Widget _buildSearchBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 5, sigmaY: 5),
          child: Container(
            height: 52,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.white.withValues(alpha: 0.05)),
            ),
            child: TextField(
              onChanged: (v) => setState(() => _searchQuery = v),
              style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w500),
              decoration: InputDecoration(
                hintText: 'Find in your library',
                hintStyle: const TextStyle(color: Colors.white24, fontSize: 14),
                prefixIcon: const Icon(Icons.search_rounded, size: 20, color: Colors.white38),
                suffixIcon: _searchQuery.isNotEmpty 
                  ? IconButton(
                      icon: const Icon(Icons.close_rounded, size: 18, color: Colors.white38),
                      onPressed: () => setState(() => _searchQuery = ''),
                    )
                  : null,
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(vertical: 14),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSongsTab() {
    final songs = _displaySongs;
    return Column(
      children: [
        _buildTypeFilterChips(),
        _buildDownloadActivitySection(),
        if (_selectionMode)
          _buildSelectionBar(songs)
        else if (songs.isNotEmpty) ...[
          _buildLibraryStats(songs),
          _buildActionButtons(songs),
        ],
        Expanded(
          child: RefreshIndicator(
            onRefresh: _loadAll,
            child: songs.isEmpty
              ? _buildEmptyState(Icons.music_note_rounded, _l10n.libraryNoTracksFound)
              : ListView.builder(
                  padding: const EdgeInsets.only(bottom: 120, top: 4),
                  physics: const BouncingScrollPhysics(),
                  itemCount: songs.length,
                  itemBuilder: (context, i) {
                    final song = songs[i];
                    return AnimatedListItem(
                      index: i,
                      child: _selectionMode
                          ? _buildSelectableSongTile(song, songs)
                          : GestureDetector(
                              // Long-press anywhere on the list enters
                              // selection mode (the selectable tiles only
                              // exist once selection mode is on).
                              onLongPress: () => setState(() {
                                _selectedSongIds.add(song.id);
                                _selectionMode = true;
                              }),
                              child: SongListTile(song: song, queue: songs),
                            ),
                    );
                  },
                ),
          ),
        ),
      ],
    );
  }

  Widget _buildSelectableSongTile(Song song, List<Song> queue) {
    final isSelected = _selectedSongIds.contains(song.id);
    return GestureDetector(
      onLongPress: () => setState(() {
        _selectedSongIds.add(song.id);
        _selectionMode = true;
      }),
      child: Container(
        color: isSelected ? Colors.white.withValues(alpha: 0.08) : null,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            Icon(
              isSelected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
              color: isSelected ? Theme.of(context).colorScheme.primary : Colors.white24,
              size: 22,
            ),
            Expanded(
              child: SongListTile(
                song: song,
                queue: queue,
                showDownload: false,
                // In selection mode a tap toggles selection instead of
                // playing (the inner InkWell would otherwise win).
                onTap: () => setState(() {
                  if (isSelected) {
                    _selectedSongIds.remove(song.id);
                    if (_selectedSongIds.isEmpty) _selectionMode = false;
                  } else {
                    _selectedSongIds.add(song.id);
                  }
                }),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSelectionBar(List<Song> songs) {
    final count = _selectedSongIds.length;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Flexible(
            child: Text(
              '$count selected',
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 14),
            ),
          ),
          TextButton.icon(
            onPressed: count == 0 ? null : () => _favoriteSelected(songs),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              visualDensity: VisualDensity.compact,
            ),
            icon: const Icon(Icons.favorite_rounded, size: 18, color: Colors.pink),
            label: const Text('Favorite', style: TextStyle(color: Colors.pink, fontSize: 13)),
          ),
          TextButton.icon(
            onPressed: count == 0 ? null : () => _deleteSelected(songs),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              visualDensity: VisualDensity.compact,
            ),
            icon: const Icon(Icons.delete_outline_rounded, size: 18, color: Colors.redAccent),
            label: const Text('Delete', style: TextStyle(color: Colors.redAccent, fontSize: 13)),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: 'Close selection',
            icon: Semantics(
              label: 'Close selection',
              button: true,
              child: const Icon(Icons.close_rounded, size: 20, color: Colors.white54),
            ),
            onPressed: () => setState(() {
              _selectionMode = false;
              _selectedSongIds.clear();
            }),
          ),
        ],
      ),
    );
  }

  Future<void> _favoriteSelected(List<Song> songs) async {
    final provider = context.read<MusicPlayerProvider>();
    for (final song in songs.where((s) => _selectedSongIds.contains(s.id))) {
      final liked = await provider.isLiked(song.id);
      if (!liked) await provider.toggleLike(song);
    }
    if (mounted) {
      setState(() {
        _selectionMode = false;
        _selectedSongIds.clear();
      });
      await _loadAll();
    }
  }

  Future<void> _deleteSelected(List<Song> songs) async {
    final provider = context.read<MusicPlayerProvider>();
    final manager = context.read<DownloadManager>();
    for (final song in songs.where((s) => _selectedSongIds.contains(s.id))) {
      await provider.removeSongFromLibrary(song.id);
      await manager.delete(song);
    }
    if (mounted) {
      setState(() {
        _selectionMode = false;
        _selectedSongIds.clear();
      });
      await _loadAll();
    }
  }

  Widget _buildDownloadActivitySection() {
    return Consumer<DownloadManager>(
      builder: (context, manager, _) {
        final tasks = manager.tasks
            .where((t) =>
                t.status != DownloadStatus.completed &&
                t.status != DownloadStatus.cancelled)
            .toList(growable: false);
        if (tasks.isEmpty) return const SizedBox.shrink();
        return Column(
          children: [
            for (final task in tasks)
              ListTile(
                dense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                leading: SizedBox(
                  width: 28,
                  height: 28,
                  child: task.status == DownloadStatus.failed
                      ? const Icon(Icons.error_outline_rounded, color: Colors.redAccent)
                      : CircularProgressIndicator(
                          value: task.progress,
                          strokeWidth: 3,
                        ),
                ),
                title: Text(
                  task.song.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                ),
                subtitle: Text(
                  task.status == DownloadStatus.failed
                      ? (task.error ?? _l10n.libraryDownloadFailed)
                      : task.status == DownloadStatus.queued
                          ? _l10n.libraryDownloadQueued
                          : task.progress != null
                              ? '${(task.progress! * 100).round()}%'
                              : _l10n.libraryDownloadQueued,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white38, fontSize: 11),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (task.status == DownloadStatus.failed)
                      IconButton(
                        tooltip: _l10n.libraryDownloadResume,
                        icon: const Icon(Icons.refresh_rounded, size: 20),
                        onPressed: () => manager.retry(task.song.id),
                      )
                    else
                      IconButton(
                        tooltip: _l10n.libraryDownloadCancel,
                        icon: const Icon(Icons.close_rounded, size: 20),
                        onPressed: () => manager.cancel(task.song.id),
                      ),
                    IconButton(
                      tooltip: _l10n.libraryDownloadDelete,
                      icon: const Icon(Icons.delete_outline_rounded, size: 20),
                      onPressed: () => manager.delete(task.song),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildLibraryStats(List<Song> songs) {
    final totalDuration = songs.fold(Duration.zero, (prev, s) => prev + s.duration);
    final hours = totalDuration.inHours;
    final minutes = totalDuration.inMinutes.remainder(60);
    final durationStr = hours > 0 ? '${hours}h ${minutes}m' : '${minutes}m';

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
      child: Row(
        children: [
          _statItem(Icons.library_music_rounded, _l10n.librarySongCount(songs.length)),
          const SizedBox(width: 16),
          _statItem(Icons.access_time_rounded, durationStr),
        ],
      ),
    );
  }

  Widget _statItem(IconData icon, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: Colors.white24),
        const SizedBox(width: 6),
        Text(
          label.toUpperCase(),
          style: const TextStyle(
            color: Colors.white38,
            fontSize: 10,
            fontWeight: FontWeight.w900,
            letterSpacing: 1.0,
          ),
        ),
      ],
    );
  }

  Widget _buildActionButtons(List<Song> songs) {
    final primary = Theme.of(context).colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: _smallActionButton(
              onPressed: () => context.read<MusicPlayerProvider>().playSong(songs.first, queue: songs),
              icon: Icons.play_arrow_rounded,
              label: 'Play All',
              color: primary,
              isFilled: true,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: _smallActionButton(
              onPressed: () {
                final shuffled = List<Song>.from(songs)..shuffle();
                context.read<MusicPlayerProvider>().playSong(shuffled.first, queue: shuffled);
              },
              icon: Icons.shuffle_rounded,
              label: 'Shuffle',
              color: Colors.white.withValues(alpha: 0.1),
              isFilled: false,
            ),
          ),
        ],
      ),
    );
  }

  Widget _smallActionButton({
    required VoidCallback onPressed, 
    required IconData icon, 
    required String label, 
    required Color color,
    required bool isFilled,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          HapticFeedback.lightImpact();
          onPressed();
        },
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 14),
          decoration: BoxDecoration(
            color: isFilled ? color : Colors.white.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(16),
            border: isFilled ? null : Border.all(color: Colors.white.withValues(alpha: 0.05)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 20, color: isFilled ? Colors.black : Colors.white),
              const SizedBox(width: 10),
              Text(label, style: TextStyle(
                color: isFilled ? Colors.black : Colors.white,
                fontWeight: FontWeight.w900,
                fontSize: 14,
                letterSpacing: 0.2,
              )),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTypeFilterChips() {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          _buildTypeChip('All', null),
          const SizedBox(width: 8),
          _buildTypeChip('Songs', SongType.song),
          const SizedBox(width: 8),
          _buildTypeChip('Mixes', SongType.mix),
          const SizedBox(width: 8),
          _buildTypeChip('Videos', SongType.video),
        ],
      ),
    );
  }

  Widget _buildTypeChip(String label, SongType? type) {
    final isSelected = _selectedType == type;
    final primary = Theme.of(context).colorScheme.primary;
    return ChoiceChip(
      label: Text(label),
      selected: isSelected,
      onSelected: (selected) {
        HapticFeedback.selectionClick();
        if (selected) setState(() => _selectedType = type);
      },
      backgroundColor: Colors.white.withValues(alpha: 0.05),
      selectedColor: primary.withValues(alpha: 0.15),
      labelStyle: TextStyle(
        color: isSelected ? primary : Colors.white60,
        fontWeight: isSelected ? FontWeight.w900 : FontWeight.w600,
        fontSize: 12,
      ),
      shape: StadiumBorder(side: BorderSide(color: isSelected ? primary.withValues(alpha: 0.5) : Colors.transparent)),
      showCheckmark: false,
    );
  }

  Widget _buildPlaylistsTab() {
    var playlists = _playlists;
    if (_offlineOnly) {
      playlists = playlists.where((p) => p.songs.any((s) => _downloadedSongs.any((d) => d.id == s.id))).toList();
    }
    if (_searchQuery.isNotEmpty) {
      playlists = playlists.where((p) => p.name.toLowerCase().contains(_searchQuery.toLowerCase())).toList();
    }
    if (playlists.isEmpty) {
      // Keep pull-to-refresh available in the empty state so a playlist
      // saved after this screen loaded can be picked up.
      return RefreshIndicator(
        onRefresh: _loadAll,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            SizedBox(height: 200),
            _buildEmptyState(Icons.playlist_play_rounded, 'No playlists found'),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _loadAll,
      child: ListView.builder(
        padding: const EdgeInsets.only(bottom: 120, top: 8),
        physics: const BouncingScrollPhysics(),
        itemCount: playlists.length,
        itemBuilder: (context, i) {
          final pl = playlists[i];
          return AnimatedListItem(index: i, child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            leading: Hero(
              tag: 'playlist_${pl.id}',
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: [BoxShadow(color: Colors.black26, blurRadius: 10, offset: const Offset(0, 4))],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    width: 60, height: 60,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.05),
                      border: Border.all(color: Colors.white10, width: 0.5),
                    ),
                    child: pl.imageUrl.isNotEmpty
                        ? CachedThumb(imageUrl: pl.imageUrl, fallback: _playlistIcon())
                        : _playlistIcon(),
                  ),
                ),
              ),
            ),
            title: Text(pl.name, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16, letterSpacing: -0.2)),
            subtitle: Text(_l10n.librarySongCount(pl.songs.length), style: const TextStyle(color: Colors.white38, fontSize: 13, fontWeight: FontWeight.bold)),
            trailing: const Icon(Icons.chevron_right_rounded, color: Colors.white12),
            onTap: () => _showPlaylistDetail(pl),
          ));
        },
      ),
    );
  }

  List<String> _splitArtists(String artistStr) {
    if (artistStr.isEmpty) return [];
    return artistStr
        .split(RegExp(r'\s*[,&]\s*|\s+(?:feat|ft)\.?\s+|\s+y\s+|\s+&\s+', caseSensitive: false))
        .map((a) => a.trim())
        .where((a) => a.isNotEmpty)
        .toList();
  }

  Widget _buildArtistsTab() {
    final songs = _allSongsBase;
    final primary = Theme.of(context).colorScheme.primary;

    // First pass: count solo songs for each individual artist
    final soloCounts = <String, int>{};
    final fullToIndividuals = <String, List<String>>{};
    for (final s in songs) {
      final individuals = _splitArtists(s.artist);
      fullToIndividuals[s.artist] = individuals;
      if (individuals.length == 1) {
        soloCounts[individuals.first] = (soloCounts[individuals.first] ?? 0) + 1;
      }
    }

    // Second pass: build groups
    final artistMap = <String, List<Song>>{};
    for (final s in songs) {
      final individuals = fullToIndividuals[s.artist]!;
      final hasSoloGroup = individuals.any((a) => soloCounts.containsKey(a));
      if (hasSoloGroup) {
        for (final a in individuals) {
          if (soloCounts.containsKey(a)) {
            artistMap.putIfAbsent(a, () => []).add(s);
          }
        }
      } else {
        artistMap.putIfAbsent(s.artist, () => []).add(s);
      }
    }

    var artists = artistMap.keys.where((a) => a.trim().isNotEmpty).toList()..sort();
    if (_searchQuery.isNotEmpty) {
      artists = artists.where((a) => a.toLowerCase().contains(_searchQuery.toLowerCase())).toList();
    }
    if (artists.isEmpty) return _buildEmptyState(Icons.person_rounded, 'No artists found');

    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 120),
      physics: const BouncingScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        childAspectRatio: 0.78,
        crossAxisSpacing: 16,
        mainAxisSpacing: 16,
      ),
      itemCount: artists.length,
      itemBuilder: (context, i) {
        final artist = artists[i];
        final artistSongs = artistMap[artist]!;
        final firstSongImg = artistSongs.first.imageUrl;

        return AnimatedListItem(index: i, child: GestureDetector(
          onTap: () => _showSongsDialog(artist, artistSongs),
          child: Column(
            children: [
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: primary.withValues(alpha: 0.4), width: 2),
                    boxShadow: [
                      BoxShadow(color: primary.withValues(alpha: 0.2), blurRadius: 12, spreadRadius: 1),
                    ],
                  ),
                  child: CircleAvatar(
                    radius: 50,
                    backgroundColor: Colors.white.withValues(alpha: 0.05),
                    backgroundImage: firstSongImg.isNotEmpty ? CachedThumb.provider(firstSongImg) : null,
                    child: firstSongImg.isEmpty 
                      ? Text(artist[0].toUpperCase(), style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: Colors.white70))
                      : null,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                artist, 
                textAlign: TextAlign.center,
                maxLines: 1, 
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13, letterSpacing: -0.2),
              ),
              Text(
                _l10n.librarySongCount(artistSongs.length),
                style: const TextStyle(color: Colors.white38, fontSize: 11, fontWeight: FontWeight.w900),
              ),
            ],
          ),
        ));
      },
    );
  }

  Widget _buildGenresTab() {
    final songs = _allSongsBase;
    final Map<String, List<Song>> genreMap = {};
    for (var s in songs) {
      for (var g in s.genres) {
        genreMap.putIfAbsent(g, () => []).add(s);
      }
    }
    var genres = genreMap.keys.toList()..sort();
    if (_searchQuery.isNotEmpty) {
      genres = genres.where((g) => g.toLowerCase().contains(_searchQuery.toLowerCase())).toList();
    }
    if (genres.isEmpty) return _buildEmptyState(Icons.category_rounded, 'No genres found');

    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 120),
      physics: const BouncingScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2, childAspectRatio: 1.6, crossAxisSpacing: 14, mainAxisSpacing: 14,
      ),
      itemCount: genres.length,
      itemBuilder: (context, i) {
        final genre = genres[i];
        final gradient = _genreGradients[i % _genreGradients.length];
        return AnimatedListItem(index: i, child: GestureDetector(
          onTap: () => _showSongsDialog(genre, genreMap[genre]!),
          child: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  gradient[0].withValues(alpha: 0.8),
                  gradient[1].withValues(alpha: 0.6),
                ],
              ),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
              boxShadow: [
                BoxShadow(color: gradient[0].withValues(alpha: 0.2), blurRadius: 12, offset: const Offset(0, 4)),
              ],
            ),
            child: Stack(
              children: [
                Positioned(
                  right: -15, bottom: -15,
                  child: Icon(Icons.music_note_rounded, size: 80, color: Colors.white38.withValues(alpha: 0.1)),
                ),
                Center(
                  child: Text(
                    genre.toUpperCase(), 
                    style: const TextStyle(
                      fontWeight: FontWeight.w900, 
                      fontSize: 15, 
                      color: Colors.white,
                      letterSpacing: 1.2,
                      shadows: [Shadow(color: Colors.black26, blurRadius: 8)],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ));
      },
    );
  }

  List<Song> get _allSongsBase {
    final Map<String, Song> uniqueSongs = {};
    for (var s in _likedSongs) {
      uniqueSongs[s.id] = s;
    }
    for (var s in _downloadedSongs) {
      uniqueSongs[s.id] = s;
    }
    for (var p in _playlists) {
      for (var s in p.songs) {
        uniqueSongs[s.id] = s;
      }
    }
    var songs = uniqueSongs.values.toList();
    if (_offlineOnly) {
      songs = songs.where((s) => _downloadedSongs.any((d) => d.id == s.id)).toList();
    }
    return songs;
  }

  Widget _playlistIcon() => Container(
    width: 60, height: 60,
    decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.05), borderRadius: BorderRadius.circular(12)),
    child: const Icon(Icons.queue_music_rounded, color: Colors.white24, size: 32),
  );

  Widget _buildEmptyState(IconData icon, String message) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(28),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.03),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 64, color: Colors.white.withValues(alpha: 0.05)),
          ),
          const SizedBox(height: 24),
          Text(message, style: const TextStyle(color: Colors.white24, fontSize: 16, fontWeight: FontWeight.w900)),
          if (_searchQuery.isNotEmpty) 
            Padding(
              padding: const EdgeInsets.only(top: 12.0),
              child: Text(_l10n.libraryTryDifferent, style: TextStyle(color: Colors.white.withValues(alpha: 0.1), fontSize: 13, fontWeight: FontWeight.w600)),
            ),
        ],
      ),
    );
  }

  void _showSongsDialog(String title, List<Song> songs) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => Container(
        height: MediaQuery.of(context).size.height * 0.8,
        decoration: BoxDecoration(
          color: const Color(0xFF0F0F0F),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(40)),
          border: Border.all(color: Colors.white.withValues(alpha: 0.05)),
        ),
        child: Column(
          children: [
            Container(margin: const EdgeInsets.symmetric(vertical: 16), width: 40, height: 4, decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2))),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: -0.5)),
                        Text(_l10n.librarySongCount(songs.length), style: const TextStyle(color: Colors.white38, fontWeight: FontWeight.w800)),
                      ],
                    ),
                  ),
                  IconButton.filled(
                    onPressed: () {
                      final shuffled = List<Song>.from(songs)..shuffle();
                      context.read<MusicPlayerProvider>().playSong(shuffled.first, queue: shuffled);
                      Navigator.pop(context);
                    },
                    icon: const Icon(Icons.shuffle_rounded, color: Colors.black, size: 28),
                    style: IconButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.primary, padding: const EdgeInsets.all(12)),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: Colors.white10),
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.symmetric(vertical: 12),
                physics: const BouncingScrollPhysics(),
                itemCount: songs.length,
                itemBuilder: (context, i) => SongListTile(song: songs[i], queue: songs),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showPlaylistDetail(Playlist playlist) async {
    await showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => _PlaylistDetailSheet(playlist: playlist),
    );
    _loadAll();
  }
}

class _PlaylistDetailSheet extends StatefulWidget {
  final Playlist playlist;
  const _PlaylistDetailSheet({required this.playlist});

  @override
  State<_PlaylistDetailSheet> createState() => _PlaylistDetailSheetState();
}

class _PlaylistDetailSheetState extends State<_PlaylistDetailSheet> {
  @override
  Widget build(BuildContext context) {
    final playlist = widget.playlist;
    final l10n = AppLocalizations.of(context)!;
    final primary = Theme.of(context).colorScheme.primary;

    return BackdropFilter(
      filter: ImageFilter.blur(sigmaX: 30, sigmaY: 30),
      child: Container(
        height: MediaQuery.of(context).size.height * 0.85,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.85),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(40)),
          border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
        ),
        child: Column(
          children: [
            Container(margin: const EdgeInsets.symmetric(vertical: 16), width: 40, height: 4, decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2))),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
              child: Row(
                children: [
                  Hero(
                    tag: 'playlist_${playlist.id}',
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(20),
                        boxShadow: [BoxShadow(color: Colors.black45, blurRadius: 20)],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(20),
                        child: playlist.imageUrl.isNotEmpty 
                          ? CachedThumb(imageUrl: playlist.imageUrl, width: 90, height: 90)
                          : Container(width: 90, height: 90, color: Colors.white.withValues(alpha: 0.05), child: const Icon(Icons.music_note, size: 40, color: Colors.white24)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 20),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(playlist.name, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: -0.5)),
                        const SizedBox(height: 4),
                        Text(l10n.librarySongCount(playlist.songs.length), style: const TextStyle(color: Colors.white38, fontWeight: FontWeight.w900)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
              child: Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: () {
                        HapticFeedback.heavyImpact();
                        Navigator.pop(context);
                        context.read<MusicPlayerProvider>().playSong(playlist.songs.first, queue: playlist.songs);
                      },
                      icon: const Icon(Icons.play_arrow_rounded, color: Colors.black, size: 32),
                      label: Text(l10n.libraryPlay, style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w900, letterSpacing: 1.0)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: primary,
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                        elevation: 0,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  _DownloadAllButton(
                    playlist: playlist,
                  ),
                  const SizedBox(width: 12),
                  IconButton.filled(
                    onPressed: () async {
                      final provider = context.read<MusicPlayerProvider>();
                      final manager = context.read<DownloadManager>();
                      final orphans = await provider.deletePlaylist(playlist.id);
                      // Orphaned songs leave the library entirely — also
                      // remove their downloaded files.
                      for (final song in orphans) {
                        await manager.delete(song);
                      }
                      if (context.mounted) Navigator.pop(context);
                    },
                    icon: const Icon(Icons.delete_outline_rounded, size: 24, color: Colors.redAccent),
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.red.withValues(alpha: 0.1),
                      padding: const EdgeInsets.all(16),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            const Divider(height: 1, color: Colors.white10),
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.symmetric(vertical: 12),
                physics: const BouncingScrollPhysics(),
                itemCount: playlist.songs.length,
                itemBuilder: (context, i) {
                  final song = playlist.songs[i];
                  return SongListTile(
                    key: ValueKey(song.id),
                    song: song,
                    queue: playlist.songs,
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DownloadAllButton extends StatelessWidget {
  final Playlist playlist;
  const _DownloadAllButton({required this.playlist});

  @override
  Widget build(BuildContext context) {
    final downloads = context.watch<DownloadManager>();
    final l10n = AppLocalizations.of(context)!;
    final statuses = playlist.songs
        .map((song) => downloads.statusFor(song.id))
        .toList(growable: false);
    final total = playlist.songs.length;
    final completed =
        statuses.where((status) => status == DownloadStatus.completed).length;
    final hasActive = statuses.any((status) =>
        status == DownloadStatus.queued ||
        status == DownloadStatus.resolving ||
        status == DownloadStatus.downloading);
    final hasFailed = statuses.any((status) => status == DownloadStatus.failed);
    final allDownloaded = total > 0 && completed == total;
    final primary = Theme.of(context).colorScheme.primary;

    VoidCallback? onPressed;
    Widget icon;
    String? caption;

    if (hasActive) {
      icon = SizedBox(
        width: 22,
        height: 22,
        child: CircularProgressIndicator(
          value: total > 0 ? completed / total : null,
          strokeWidth: 3,
          color: primary,
        ),
      );
      caption = l10n.libraryDownloadingProgress(completed, total);
      onPressed = () async {
        for (final song in playlist.songs) {
          final status = downloads.statusFor(song.id);
          if (status == DownloadStatus.queued ||
              status == DownloadStatus.resolving ||
              status == DownloadStatus.downloading) {
            await downloads.cancel(song.id);
          }
        }
      };
    } else if (hasFailed) {
      icon = const Icon(Icons.refresh_rounded, size: 24, color: Colors.white);
      caption = l10n.libraryDownloadRetry;
      onPressed = () async {
        for (final song in playlist.songs) {
          if (downloads.statusFor(song.id) == DownloadStatus.failed) {
            await downloads.retry(song.id);
          }
        }
      };
    } else if (allDownloaded) {
      icon = Icon(Icons.download_done_rounded, size: 24, color: primary);
    } else {
      icon = const Icon(Icons.download_rounded, size: 24, color: Colors.white);
      onPressed = () => downloads.enqueueAll(playlist.songs);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton.filled(
          onPressed: onPressed,
          icon: icon,
          style: IconButton.styleFrom(
            backgroundColor: Colors.white.withValues(alpha: 0.08),
            padding: const EdgeInsets.all(16),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
          ),
        ),
        if (caption != null)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              caption,
              style: const TextStyle(color: Colors.white54, fontSize: 9),
            ),
          ),
      ],
    );
  }
}
