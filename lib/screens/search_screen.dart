import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../features/search/search_model.dart';
import '../features/shared/download_waiters.dart';
import '../providers/app_state.dart';
import '../models/search_history_item.dart';
import '../services/discovery_service.dart';
import '../widgets/swipe_to_queue.dart';
import '../widgets/cover_image.dart';
import '../widgets/download_button.dart';
import '../screens/artist_screen.dart';
import '../screens/album_screen.dart';
import '../screens/discovered_album_screen.dart';
import '../widgets/bottom_bar_reserve.dart';

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen>
    with SingleTickerProviderStateMixin {
  final _controller = TextEditingController();
  late final SearchModel _model;
  late TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    final state = context.read<AppState>();
    _model = SearchModel(
      discovery: context.read<DiscoveryService>(),
      library: state,
      userId: state.currentUserId,
    )..addListener(_onModelChanged);
  }

  void _onModelChanged() => setState(() {});

  @override
  void dispose() {
    _model.dispose();
    _controller.dispose();
    _tabController.dispose();
    super.dispose();
  }

  void _onHistoryTap(SearchHistoryItem item) {
    final state = context.read<AppState>();
    switch (item.type) {
      case 'artist':
        if (item.name != null) {
          state.popOverlay();
          state.pushOverlay(ArtistScreen(artistName: item.name!));
        }
        break;
      case 'album':
        if (item.id != null) {
          state.popOverlay();
          state.pushOverlay(
              DiscoveredAlbumScreen.fromAlbumId(int.parse(item.id!)));
        }
        break;
      case 'track':
        final track = _model.historyTrack(item);
        if (track != null) {
          FocusScope.of(context).unfocus();
          state.popOverlay();
          state.playTrack(track);
        }
        break;
    }
  }

  Widget _historyLeading(SearchHistoryItem item) {
    final isArtist = item.type == 'artist';
    return Container(
      width: 48,
      height: 48,
      decoration: BoxDecoration(
        color: const Color(0xFF3E3E3E),
        borderRadius: BorderRadius.circular(isArtist ? 24 : 4),
        image: item.imageUrl != null
            ? DecorationImage(
                image: coverImageProvider(context,
                    path: item.imageUrl!, width: 48, height: 48),
                fit: BoxFit.cover,
                onError: (_, __) {},
              )
            : null,
      ),
      child: item.imageUrl == null
          ? Icon(
              isArtist
                  ? Icons.person
                  : item.type == 'album'
                      ? Icons.album
                      : Icons.music_note,
              color: Colors.white54,
            )
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 16, 8),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.arrow_back, color: Colors.white),
                    onPressed: () => context.read<AppState>().popOverlay(),
                  ),
                  Expanded(
                    child: Container(
                      height: 40,
                      decoration: BoxDecoration(
                        color: const Color(0xFF2A2A2A),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: TextField(
                        controller: _controller,
                        autofocus: true,
                        onSubmitted: _model.search,
                        onChanged: _model.onQueryChanged,
                        style:
                            const TextStyle(color: Colors.white, fontSize: 14),
                        decoration: InputDecoration(
                          hintText: 'Titres, artistes, albums...',
                          hintStyle: const TextStyle(
                              color: Colors.white38, fontSize: 14),
                          prefixIcon: const Icon(Icons.search,
                              color: Colors.white54, size: 20),
                          suffixIcon: _controller.text.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.clear,
                                      color: Colors.white54, size: 18),
                                  onPressed: () {
                                    _controller.clear();
                                    _model.onQueryChanged('');
                                  },
                                )
                              : null,
                          border: InputBorder.none,
                          contentPadding:
                              const EdgeInsets.symmetric(vertical: 10),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (_model.isLoading)
              const LinearProgressIndicator(
                color: Color(0xFF1DB954),
                backgroundColor: Colors.transparent,
              ),
            if (_model.query.isNotEmpty) ...[
              TabBar(
                controller: _tabController,
                isScrollable: true,
                labelColor: Colors.white,
                unselectedLabelColor: Colors.white38,
                indicatorColor: const Color(0xFF1DB954),
                tabs: [
                  Tab(text: 'Artistes (${_model.artists.length})'),
                  Tab(text: 'Albums (${_model.albums.length})'),
                  Tab(text: 'Titres (${_model.tracks.length})'),
                ],
              ),
              Expanded(
                child: TabBarView(
                  controller: _tabController,
                  children: [
                    _buildArtists(),
                    _buildAlbums(),
                    _buildTracks(),
                  ],
                ),
              ),
            ] else if (_model.history.isNotEmpty) ...[
              Expanded(
                child: ListView.builder(
                  padding: EdgeInsets.only(
                      top: 8, bottom: bottomBarReserve(context)),
                  itemCount: _model.history.length + 1,
                  itemBuilder: (context, index) {
                    if (index == 0) {
                      return Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              'Récemment consultés',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            TextButton(
                              onPressed: _model.clearHistory,
                              child: const Text('Effacer',
                                  style: TextStyle(color: Color(0xFF1DB954))),
                            ),
                          ],
                        ),
                      );
                    }
                    final item = _model.history[index - 1];
                    return ListTile(
                      contentPadding:
                          const EdgeInsets.symmetric(horizontal: 16),
                      leading: _historyLeading(item),
                      title: Text(
                        item.displayName,
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.w500),
                      ),
                      subtitle: item.subtitle != null
                          ? Text(
                              item.subtitle!,
                              style: const TextStyle(
                                  color: Colors.white38, fontSize: 12),
                            )
                          : null,
                      trailing: IconButton(
                        icon: const Icon(Icons.close,
                            color: Colors.white38, size: 18),
                        onPressed: () => _model.removeFromHistory(item),
                      ),
                      onTap: () => _onHistoryTap(item),
                    );
                  },
                ),
              ),
            ] else ...[
              const Expanded(
                child: Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.search, color: Colors.white24, size: 64),
                      SizedBox(height: 16),
                      Text(
                        'Recherchez un artiste, un album ou un titre',
                        style: TextStyle(color: Colors.white38, fontSize: 14),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildTracks() {
    final tracks = _model.tracks;
    if (tracks.isEmpty) {
      return const Center(
        child:
            Text('Aucun titre trouvé', style: TextStyle(color: Colors.white38)),
      );
    }
    final state = context.read<AppState>();
    return ListView.builder(
      padding: EdgeInsets.only(bottom: bottomBarReserve(context)),
      itemCount: tracks.length,
      itemBuilder: (context, i) {
        final t = tracks[i];
        final discovered = t.discovered;
        final localTrack = t.local;
        final isAvailable = localTrack != null;
        final row = ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 16),
          leading: Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: const Color(0xFF3E3E3E),
              borderRadius: BorderRadius.circular(4),
              image: discovered.coverUrl != null
                  ? DecorationImage(
                      image: coverImageProvider(context,
                          path: discovered.coverUrl!, width: 48, height: 48),
                      fit: BoxFit.cover,
                      onError: (_, __) {},
                    )
                  : null,
            ),
            child: discovered.coverUrl == null
                ? const Icon(Icons.music_note, color: Colors.white54)
                : null,
          ),
          title: Text(
            discovered.title,
            style: TextStyle(
              color: isAvailable ? Colors.white : Colors.white38,
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            localTrack != null
                ? '${localTrack.artist} • ${localTrack.album}'
                : discovered.artistName,
            style: TextStyle(
              color: isAvailable ? Colors.white54 : Colors.white24,
              fontSize: 12,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: isAvailable
              ? IconButton(
                  icon: Icon(
                    localTrack.isLiked ? Icons.favorite : Icons.favorite_border,
                    color: localTrack.isLiked
                        ? const Color(0xFF1DB954)
                        : Colors.white54,
                    size: 18,
                  ),
                  onPressed: () => state.toggleLike(localTrack.id),
                )
              : DownloadStateIcon(
                  state: _model.downloadStateOf(discovered.id),
                  showDownloadButton: _model.canDownload,
                  onDownloadTap: () =>
                      _model.downloadTrack(discovered, wait: waitSilently),
                ),
          onTap: !isAvailable
              ? null
              : () async {
                  await _model.rememberTrack(localTrack);
                  // context est celui de la ligne (itemBuilder), pas du State :
                  // c'est lui qu'il faut verifier apres l'await.
                  if (!context.mounted) return;
                  FocusScope.of(context).unfocus();
                  state.popOverlay();
                  unawaited(state.playTrack(localTrack));
                },
        );
        return isAvailable ? SwipeToQueue(track: localTrack, child: row) : row;
      },
    );
  }

  Widget _buildArtists() {
    final artists = _model.artists;
    if (artists.isEmpty) {
      return const Center(
        child: Text('Aucun artiste trouvé',
            style: TextStyle(color: Colors.white38)),
      );
    }
    return ListView.builder(
      padding: EdgeInsets.only(bottom: bottomBarReserve(context)),
      itemCount: artists.length,
      itemBuilder: (context, i) {
        final artist = artists[i];
        return ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 16),
          leading: CircleAvatar(
            radius: 24,
            backgroundColor: const Color(0xFF3E3E3E),
            backgroundImage: artist.pictureUrl != null
                ? coverImageProvider(context,
                    path: artist.pictureUrl!, width: 48, height: 48)
                : null,
            onBackgroundImageError:
                artist.pictureUrl != null ? (_, __) {} : null,
            child: artist.pictureUrl == null
                ? const Icon(Icons.person, color: Colors.white54)
                : null,
          ),
          title: Text(
            artist.name,
            style: const TextStyle(
                color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600),
          ),
          subtitle: artist.nbFans != null
              ? Text('${artist.nbFans} fans',
                  style: const TextStyle(color: Colors.white54, fontSize: 12))
              : null,
          trailing: const Icon(Icons.chevron_right, color: Colors.white38),
          onTap: () {
            _model.openArtist(artist);
            final state = context.read<AppState>();
            state.popOverlay();
            state.pushOverlay(ArtistScreen(artistName: artist.name));
          },
        );
      },
    );
  }

  Widget _buildAlbums() {
    final albums = _model.albums;
    if (albums.isEmpty) {
      return const Center(
        child:
            Text('Aucun album trouvé', style: TextStyle(color: Colors.white38)),
      );
    }
    return GridView.builder(
      padding: EdgeInsets.fromLTRB(16, 16, 16, bottomBarReserve(context)),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        childAspectRatio: 0.75,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
      ),
      itemCount: albums.length,
      itemBuilder: (context, i) {
        final album = albums[i];
        return _AlbumCard(
          title: album.title,
          artist: album.artistName,
          coverUrl: album.coverUrl,
          isInLibrary: album.isInLibrary,
          onTap: () {
            final localAlbum = _model.openAlbum(album);
            final state = context.read<AppState>();
            state.popOverlay();
            if (localAlbum != null) {
              state.pushOverlay(AlbumScreen(album: localAlbum));
            } else {
              state.pushOverlay(DiscoveredAlbumScreen(album: album));
            }
          },
        );
      },
    );
  }
}

class _AlbumCard extends StatelessWidget {
  final String title;
  final String artist;
  final String? coverUrl;
  final bool isInLibrary;
  final VoidCallback onTap;

  const _AlbumCard({
    required this.title,
    required this.artist,
    this.coverUrl,
    required this.isInLibrary,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Opacity(
        opacity: isInLibrary ? 0.5 : 1.0,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: LayoutBuilder(builder: (context, constraints) {
                return Container(
                  decoration: BoxDecoration(
                    color: const Color(0xFF2A2A2A),
                    borderRadius: BorderRadius.circular(8),
                    image: coverUrl != null
                        ? DecorationImage(
                            image: coverImageProvider(context,
                                path: coverUrl!,
                                width: constraints.maxWidth,
                                height: constraints.maxHeight),
                            fit: BoxFit.cover,
                            onError: (_, __) {},
                          )
                        : null,
                  ),
                  child: coverUrl == null
                      ? const Center(
                          child: Icon(Icons.album,
                              color: Colors.white54, size: 48))
                      : null,
                );
              }),
            ),
            const SizedBox(height: 8),
            Text(
              title,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              artist,
              style: const TextStyle(color: Colors.white54, fontSize: 12),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            if (isInLibrary)
              const Padding(
                padding: EdgeInsets.only(top: 4),
                child: Row(
                  children: [
                    Icon(Icons.check_circle,
                        color: Color(0xFF1DB954), size: 12),
                    SizedBox(width: 4),
                    Text('Dans la bibliothèque',
                        style:
                            TextStyle(color: Color(0xFF1DB954), fontSize: 10)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
