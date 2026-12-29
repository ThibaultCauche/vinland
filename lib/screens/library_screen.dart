import 'downloads_screen.dart';
import 'artist_screen.dart';
import 'discovered_album_screen.dart';
import '../controllers/artist_controller.dart';
import '../widgets/library_artists_view.dart';
import '../widgets/podcasts/podcast_views.dart';
import 'tiktok_shares_screen.dart';
import '../controllers/tiktok_share_controller.dart';
import '../domain/offline_playback.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:provider/provider.dart';
import 'package:file_picker/file_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import '../providers/app_state.dart';
import '../models/track.dart';
import '../models/album.dart';
import '../models/playlist.dart';
import '../models/recent_play.dart';
import '../widgets/track_tile.dart';
import '../widgets/download_button.dart';
import '../widgets/cover_image.dart';
import '../widgets/album_options_sheet.dart';
import '../widgets/artist_options_sheet.dart';
import '../widgets/bottom_sheet_common.dart';
import '../widgets/playlist_options_sheet.dart';
import '../widgets/playlist_cover.dart';
import 'package:path/path.dart' as p;
import 'import_review_screen.dart';
import 'streaming_import_screen.dart';
import '../services/music_service.dart';
import 'album_screen.dart';
import 'playlist_screen.dart';
import 'collab_playlist_screen.dart';
import '../widgets/bottom_bar_reserve.dart';
import '../widgets/player/player_options_sheet.dart' show startTrackRadio;

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  bool _superLikesOnly = false;
  final _searchControllers = List.generate(5, (_) => TextEditingController());
  final _searchQueries = ['', '', '', '', ''];
  final _scrollControllers = List.generate(5, (_) => ScrollController());
  final _showSearchBars = [true, true, true, true, false];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 5, vsync: this);
    _tabController.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _tabController.dispose();
    for (final c in _searchControllers) {
      c.dispose();
    }
    for (final c in _scrollControllers) {
      c.dispose();
    }
    super.dispose();
  }

  void _onScroll(int index, ScrollNotification notification) {
    if (notification is ScrollUpdateNotification) {
      final show = notification.metrics.pixels <= 10;
      if (_showSearchBars[index] != show) {
        setState(() => _showSearchBars[index] = show);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Selector<AppState, (List<Track>, List<Album>, List<Playlist>)>(
      selector: (_, state) =>
          (state.likedTracksWithMissing, state.likedAlbums, state.playlists),
      builder: (context, data, child) {
        final (likedTracks, likedAlbums, playlists) = data;
        final state = context.read<AppState>();
        return SafeArea(
          bottom: false,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Row(
                  children: [
                    const Text(
                      'Bibliothèque',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 28,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const Spacer(),
                    const _TikTokSharesButton(),
                    IconButton(
                      tooltip: 'Musique téléchargée',
                      icon: const Icon(Icons.download_for_offline,
                          color: Colors.white),
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(
                            builder: (_) => const DownloadsScreen()),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.add, color: Colors.white),
                      onPressed: () => _showImportOptions(context),
                    ),
                    IconButton(
                      icon: const Icon(Icons.playlist_add, color: Colors.white),
                      onPressed: () => _showCreatePlaylistOptions(context),
                    ),
                  ],
                ),
              ),
              TabBar(
                controller: _tabController,
                labelColor: Colors.white,
                unselectedLabelColor: Colors.white38,
                indicatorColor: Colors.white,
                indicatorWeight: 2,
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                tabs: const [
                  Tab(text: 'Titres likes'),
                  Tab(text: 'Albums'),
                  Tab(text: 'Playlists'),
                  Tab(child: _ArtistsTabLabel()),
                  Tab(text: 'Podcasts'),
                ],
              ),
              // AnimatedSize (pas AnimatedContainer avec height: null/0) :
              // animer entre une hauteur "null" (intrinseque) et 0 n'a pas
              // de valeur intermediaire bien definie, ce qui faisait
              // disparaitre la barre instantanement plutot qu'en douceur --
              // et AnimatedContainer ne decoupe pas son enfant par defaut,
              // laissant l'icone de recherche deborder pendant que le
              // conteneur retrecit (retour utilisateur). AnimatedSize mesure
              // et anime son enfant proprement, avec decoupe (clipBehavior
              // par defaut deja Clip.hardEdge).
              AnimatedSize(
                duration: const Duration(milliseconds: 200),
                // Pas de barre de recherche sur l'onglet Podcasts : il a sa
                // propre recherche (annuaire des podcasts).
                child: _tabController.index < 4 &&
                        _showSearchBars[_tabController.index]
                    ? _buildSearchBar(_tabController.index)
                    : const SizedBox(width: double.infinity),
              ),
              Expanded(
                child: TabBarView(
                  controller: _tabController,
                  children: [
                    _buildLikedTracks(state, likedTracks),
                    _buildAlbums(state, likedAlbums),
                    _buildPlaylists(state, playlists),
                    NotificationListener<ScrollNotification>(
                      onNotification: (n) {
                        _onScroll(3, n);
                        return false;
                      },
                      child: LibraryArtistsView(
                        query: _searchQueries[3],
                        controller: _scrollControllers[3],
                        padding: EdgeInsets.fromLTRB(
                            12, 0, 12, bottomBarReserve(context)),
                        onOpenArtist: (name) =>
                            state.pushOverlay(ArtistScreen(artistName: name)),
                        onOpenRelease: (r) => state.pushOverlay(
                            DiscoveredAlbumScreen(
                                album: r.toDiscoveredAlbum())),
                      ),
                    ),
                    PodcastsHomeView(
                      nav: PodcastNav.mobile(context),
                      padding: EdgeInsets.fromLTRB(
                          12, 0, 12, bottomBarReserve(context)),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildSearchBar(int tabIndex) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: TextField(
        controller: _searchControllers[tabIndex],
        style: const TextStyle(color: Colors.white),
        decoration: InputDecoration(
          hintText: 'Rechercher...',
          hintStyle: const TextStyle(color: Colors.white38),
          prefixIcon: const Icon(Icons.search, color: Colors.white38),
          suffixIcon: _searchQueries[tabIndex].isNotEmpty
              ? IconButton(
                  icon:
                      const Icon(Icons.clear, color: Colors.white38, size: 18),
                  onPressed: () {
                    _searchControllers[tabIndex].clear();
                    setState(() => _searchQueries[tabIndex] = '');
                  },
                )
              : null,
          filled: true,
          fillColor: const Color(0xFF2A2A2A),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide.none,
          ),
          contentPadding: const EdgeInsets.symmetric(vertical: 0),
        ),
        onChanged: (value) =>
            setState(() => _searchQueries[tabIndex] = value.toLowerCase()),
      ),
    );
  }

  Widget _buildLikedTracks(AppState state, List<Track> likedTracks) {
    final query = _searchQueries[0];
    final shown = _superLikesOnly
        ? likedTracks.where((t) => t.superLiked).toList()
        : likedTracks;
    final filtered = query.isEmpty
        ? shown
        : shown
            .where((t) =>
                t.title.toLowerCase().contains(query) ||
                t.artist.toLowerCase().contains(query) ||
                t.album.toLowerCase().contains(query))
            .toList();

    if (likedTracks.isEmpty) {
      return _buildEmpty('Aucun titre like');
    }

    // Les titres importes via CSV mais introuvables sur le NAS (voir
    // AppState.likedTracksWithMissing) sont affiches grises dans la liste
    // (TrackTile) mais ne comptent pas comme de vrais titres likes ici : pas
    // de fichier a telecharger ni a jouer.
    final playableTracks = shown.where((t) => !t.isPlaceholder).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
          child: Row(
            children: [
              Text(
                '${playableTracks.length} titre${playableTracks.length > 1 ? 's' : ''}',
                style: const TextStyle(color: Colors.white54, fontSize: 13),
              ),
              const SizedBox(width: 12),
              FilterChip(
                label: const Text('Super-likes'),
                selected: _superLikesOnly,
                onSelected: (v) => setState(() => _superLikesOnly = v),
                selectedColor: const Color(0xFF1DB954),
                backgroundColor: const Color(0xFF2A2A2A),
                showCheckmark: false,
                visualDensity: VisualDensity.compact,
                labelStyle: TextStyle(
                    color: _superLikesOnly ? Colors.black : Colors.white,
                    fontSize: 13),
              ),
              const Spacer(),
              DownloadButton(
                // Deux boutons distincts : chacun son avancement.
                key: ValueKey(_superLikesOnly),
                tracks: playableTracks,
                collection: _superLikesOnly
                    ? OfflineCollection.superLiked
                    : OfflineCollection.liked,
                confirmDeleteMessage: _superLikesOnly
                    ? 'Tes super-likes ne seront plus disponibles hors connexion.'
                    : 'Vos titres likés ne seront plus disponibles hors connexion.',
              ),
            ],
          ),
        ),
        Expanded(
            child: shown.isEmpty
                ? _buildEmpty('Aucun super-like. Appuie longtemps sur le cœur '
                    'd\'un titre\npour le garder sur cet appareil.')
                : _buildLikedTracksList(state, shown, filtered)),
      ],
    );
  }

  Widget _buildLikedTracksList(
      AppState state, List<Track> likedTracks, List<Track> filtered) {
    if (filtered.isEmpty) {
      return _buildEmpty('Aucun résultat');
    }
    final playableCount = likedTracks.where((t) => !t.isPlaceholder).length;
    // File de lecture reservee aux vrais titres (voir isPlaceholder plus
    // haut) : un titre fantome n'a pas de fichier a jouer.
    final playableFiltered = filtered.where((t) => !t.isPlaceholder).toList();
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        _onScroll(0, n);
        return false;
      },
      // thumbVisibility/interactive : scrollbar toujours visible et
      // cliquable/glissable pour naviguer vite dans une longue liste
      // (retour utilisateur).
      child: Scrollbar(
        controller: _scrollControllers[0],
        thumbVisibility: true,
        interactive: true,
        child: ListView.builder(
          controller: _scrollControllers[0],
          padding: EdgeInsets.only(bottom: bottomBarReserve(context)),
          itemCount: filtered.length,
          itemBuilder: (context, i) {
            final track = filtered[i];
            return Selector<AppState, Track?>(
              selector: (_, s) => s.displayTrack,
              builder: (context, currentTrack, __) => TrackTile(
                track: track,
                isPlaying: currentTrack?.id == track.id,
                onTap: () {
                  state.recordRecentPlay(RecentPlay(
                    type: RecentPlayType.playlist,
                    id: kLikedSongsRecentId,
                    title: 'Titres likés',
                    subtitle:
                        '$playableCount titre${playableCount > 1 ? 's' : ''}',
                    playedAt: DateTime.now(),
                  ));
                  state.playTrack(track, trackList: playableFiltered);
                },
                onLike: () => state.toggleLike(track.id),
                onMore: () => _showTrackOptions(context, track),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildAlbums(AppState state, List<Album> likedAlbums) {
    final query = _searchQueries[1];
    final filtered = query.isEmpty
        ? likedAlbums
        : likedAlbums
            .where((a) =>
                a.title.toLowerCase().contains(query) ||
                a.artist.toLowerCase().contains(query))
            .toList();

    if (filtered.isEmpty) {
      return _buildEmpty(query.isEmpty ? 'Aucun album like' : 'Aucun résultat');
    }

    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        _onScroll(1, n);
        return false;
      },
      child: Scrollbar(
        controller: _scrollControllers[1],
        thumbVisibility: true,
        interactive: true,
        child: GridView.builder(
          controller: _scrollControllers[1],
          padding: EdgeInsets.fromLTRB(16, 16, 16, bottomBarReserve(context)),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            childAspectRatio: 0.75,
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
          ),
          itemCount: filtered.length,
          itemBuilder: (context, i) {
            final album = filtered[i];
            return GestureDetector(
              onTap: () {
                final appState = context.read<AppState>();
                appState.pushOverlay(AlbumScreen(album: album));
              },
              onLongPress: () => showAlbumOptions(context, album),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        _AlbumCoverGrid(coverPath: album.coverPath),
                        Positioned(
                          bottom: 8,
                          right: 8,
                          child: GestureDetector(
                            onTap: () => state.toggleLikeAlbum(album.id),
                            child: Container(
                              padding: const EdgeInsets.all(6),
                              decoration: BoxDecoration(
                                color: Colors.black54,
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: const Icon(
                                Icons.favorite,
                                color: Color(0xFF1DB954),
                                size: 18,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    album.title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    album.artist,
                    style: const TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildPlaylists(AppState state, List<Playlist> playlists) {
    final query = _searchQueries[2];
    final filtered = query.isEmpty
        ? playlists
        : playlists.where((p) => p.name.toLowerCase().contains(query)).toList();

    if (filtered.isEmpty) {
      return _buildEmpty(query.isEmpty ? 'Aucune playlist' : 'Aucun résultat');
    }

    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        _onScroll(2, n);
        return false;
      },
      child: Scrollbar(
        controller: _scrollControllers[2],
        thumbVisibility: true,
        interactive: true,
        child: ListView.builder(
          controller: _scrollControllers[2],
          padding: EdgeInsets.fromLTRB(16, 8, 16, bottomBarReserve(context)),
          itemCount: filtered.length,
          itemBuilder: (context, i) {
            final pl = filtered[i];

            return ListTile(
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              leading: pl.collabGroupId != null
                  ? Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        color: const Color(0xFF2A2A2A),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: const Icon(Icons.groups, color: Colors.white54),
                    )
                  : PlaylistCover(playlist: pl, size: 56),
              title: Text(
                pl.name,
                style: const TextStyle(
                    color: Colors.white, fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                pl.collabGroupId != null
                    ? 'Collaborative'
                    : '${pl.trackIds.length} titre${pl.trackIds.length > 1 ? 's' : ''}',
                style: const TextStyle(color: Colors.white54, fontSize: 12),
              ),
              trailing: IconButton(
                icon: const Icon(Icons.more_vert, color: Colors.white54),
                onPressed: () => showPlaylistOptions(context, pl),
              ),
              onTap: () {
                state.pushOverlay(pl.collabGroupId != null
                    ? CollabPlaylistScreen(playlist: pl)
                    : PlaylistScreen(playlist: pl));
              },
              onLongPress: () => showPlaylistOptions(context, pl),
            );
          },
        ),
      ),
    );
  }

  void _showTrackOptions(BuildContext context, Track track) {
    final state = context.read<AppState>();
    showOptionsSheet(context,
        builder: (ctx) => [
              BottomSheetHeader(
                coverPath: track.coverPath,
                title: track.title,
                subtitle: track.artist,
              ),
              const Divider(color: Color(0xFF2A2A2A), height: 1),
              SheetTile(
                icon: Icons.add_circle_outline,
                label: 'Ajouter à la playlist',
                onTap: () {
                  Navigator.pop(ctx);
                  _showAddToPlaylistDialog(context, track);
                },
              ),
              SheetTile(
                icon: Icons.radio,
                label: 'Lancer la radio',
                onTap: () {
                  Navigator.pop(ctx);
                  startTrackRadio(context, track);
                },
              ),
              SheetTile(
                icon: Icons.playlist_play,
                label: 'Lire ensuite',
                onTap: () {
                  Navigator.pop(ctx);
                  state.playNext(track);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('"${track.title}" sera joué ensuite'),
                      backgroundColor: const Color(0xFF1DB954),
                    ),
                  );
                },
              ),
              SheetTile(
                icon: Icons.queue_music,
                label: "Ajouter à la file d'attente",
                onTap: () {
                  Navigator.pop(ctx);
                  state.addToQueue(track);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('"${track.title}" ajouté à la file'),
                      backgroundColor: const Color(0xFF1DB954),
                    ),
                  );
                },
              ),
              SheetTile(
                icon: track.isLiked ? Icons.favorite : Icons.favorite_border,
                label: track.isLiked
                    ? 'Retirer des titres likes'
                    : 'Ajouter aux titres likes',
                iconColor:
                    track.isLiked ? const Color(0xFF1DB954) : Colors.white,
                onTap: () {
                  Navigator.pop(ctx);
                  state.toggleLike(track.id);
                },
              ),
              SheetTile(
                icon: Icons.volunteer_activism,
                label:
                    track.superLiked ? 'Retirer le super-like' : 'Super-liker',
                iconColor:
                    track.superLiked ? const Color(0xFF1DB954) : Colors.white,
                onTap: () {
                  Navigator.pop(ctx);
                  state.toggleSuperLike(track.id);
                },
              ),
              SheetTile(
                icon: Icons.album_outlined,
                label: "Accéder à l'album",
                onTap: () {
                  Navigator.pop(ctx);
                  // Cherche dans TOUS les albums, pas seulement les likés.
                  // Match par albumId Navidrome quand il existe : deux albums
                  // differents peuvent partager le meme titre (reedition,
                  // compilation...), et matcher par titre seul pouvait ouvrir
                  // le mauvais album ou lui attribuer des titres d'un autre
                  // artiste (retour utilisateur).
                  final expectedId = track.albumId != null
                      ? 'navidrome_${track.albumId}'
                      : null;
                  final album = state.albums.firstWhere(
                    (a) => expectedId != null
                        ? a.id == expectedId
                        : a.title == track.album,
                    orElse: () => Album(
                      id: expectedId ?? track.album.hashCode.toString(),
                      title: track.album,
                      artist: track.albumArtist ?? track.artist,
                      trackIds: state.allTracks
                          .where((t) => expectedId != null
                              ? t.albumId == track.albumId
                              : t.album == track.album)
                          .map((t) => t.id)
                          .toList(),
                      coverPath: track.coverPath,
                    ),
                  );
                  state.pushOverlay(AlbumScreen(album: album));
                },
              ),
              SheetTile(
                icon: Icons.person_outline,
                label: "Aller à l'artiste",
                onTap: () {
                  Navigator.pop(ctx);
                  showArtistPicker(context, track.artist);
                },
              ),
              const SizedBox(height: 8),
            ]);
  }

  void _showAddToPlaylistDialog(BuildContext context, Track track) {
    final state = context.read<AppState>();
    final playlists = state.playlists;

    if (playlists.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Aucune playlist. Créez-en une d'abord."),
          backgroundColor: Color(0xFF2A2A2A),
        ),
      );
      return;
    }

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E1E1E),
        title: const Text('Ajouter à une playlist',
            style: TextStyle(color: Colors.white)),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: playlists.length,
            itemBuilder: (_, i) => ListTile(
              title: Text(playlists[i].name,
                  style: const TextStyle(color: Colors.white)),
              onTap: () {
                state.addToPlaylist(playlists[i].id, track.id);
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('Ajouté à ${playlists[i].name}'),
                    backgroundColor: const Color(0xFF2A2A2A),
                  ),
                );
              },
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child:
                const Text('Annuler', style: TextStyle(color: Colors.white54)),
          ),
        ],
      ),
    );
  }

  Widget _buildEmpty(String text) {
    return Center(
      child: Text(text,
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white38)),
    );
  }

  void _showImportOptions(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1E1E1E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Importer de la musique',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 16),
              ListTile(
                leading: const Icon(Icons.folder, color: Color(0xFF1DB954)),
                title: const Text('Depuis un dossier',
                    style: TextStyle(color: Colors.white)),
                subtitle: const Text('Scanner un dossier et ses sous-dossiers',
                    style: TextStyle(color: Colors.white54)),
                onTap: () {
                  Navigator.pop(context);
                  _pickFolder(context);
                },
              ),
              ListTile(
                leading: const Icon(Icons.audio_file, color: Color(0xFF1DB954)),
                title: const Text('Fichiers individuels',
                    style: TextStyle(color: Colors.white)),
                subtitle: const Text('Selectionner des fichiers un par un',
                    style: TextStyle(color: Colors.white54)),
                onTap: () {
                  Navigator.pop(context);
                  _pickFiles(context);
                },
              ),
              ListTile(
                leading:
                    const Icon(Icons.cloud_download, color: Color(0xFF1DB954)),
                title: const Text('Depuis un service de streaming',
                    style: TextStyle(color: Colors.white)),
                subtitle: const Text(
                  'Spotify, YouTube Music, Deezer...',
                  style: TextStyle(color: Colors.white54),
                ),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const StreamingImportScreen(),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickFiles(BuildContext context) async {
    final nav = Navigator.of(context);

    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['mp3', 'flac', 'm4a', 'ogg', 'wav'],
      allowMultiple: true,
    );

    if (result != null && result.files.isNotEmpty) {
      final paths = result.files.map((f) => f.path!).toList();
      nav.push(
        MaterialPageRoute(
          builder: (_) => ImportReviewScreen(filePaths: paths),
        ),
      );
    }
  }

  Future<void> _pickFolder(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final nav = Navigator.of(context);

    PermissionStatus status;
    if (Platform.isAndroid) {
      status = await Permission.audio.request();
      if (!status.isGranted) {
        status = await Permission.storage.request();
      }
    } else {
      status = await Permission.storage.request();
    }

    if (!status.isGranted) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Permission de stockage refusée'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    final selectedDirectory = await FilePicker.platform.getDirectoryPath();

    if (selectedDirectory != null) {
      final files = <String>[];

      try {
        final dir = Directory(selectedDirectory);
        await for (final entity in dir.list(recursive: true)) {
          if (entity is File) {
            final ext = p.extension(entity.path).toLowerCase();
            if (['.mp3', '.flac', '.m4a', '.ogg', '.wav'].contains(ext)) {
              files.add(entity.path);
            }
          }
        }
      } catch (e) {
        debugPrint('ERREUR LECTURE DOSSIER: $e');
      }

      if (files.isNotEmpty) {
        nav.push(
          MaterialPageRoute(
            builder: (_) => ImportReviewScreen(filePaths: files),
          ),
        );
      } else {
        messenger.showSnackBar(
          const SnackBar(
            content: Text('Aucun fichier musical trouvé dans ce dossier'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  void _showCreatePlaylistOptions(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1E1E1E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.playlist_add, color: Colors.white),
              title: const Text('Nouvelle playlist',
                  style: TextStyle(color: Colors.white)),
              onTap: () {
                Navigator.pop(ctx);
                _showCreatePlaylistDialog(context);
              },
            ),
            ListTile(
              leading: const Icon(Icons.groups, color: Colors.white),
              title: const Text('Nouvelle playlist collaborative',
                  style: TextStyle(color: Colors.white)),
              subtitle: const Text('Tes amis peuvent y ajouter des titres',
                  style: TextStyle(color: Colors.white54)),
              onTap: () {
                Navigator.pop(ctx);
                _showCreateCollabPlaylistDialog(context);
              },
            ),
            ListTile(
              leading: const Icon(Icons.group_add, color: Colors.white),
              title: const Text('Rejoindre une playlist collaborative',
                  style: TextStyle(color: Colors.white)),
              subtitle: const Text('Avec un code partagé par un ami',
                  style: TextStyle(color: Colors.white54)),
              onTap: () {
                Navigator.pop(ctx);
                _showJoinCollabPlaylistDialog(context);
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  void _showCreateCollabPlaylistDialog(BuildContext context) {
    final controller = TextEditingController();
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF1E1E1E),
        title: const Text('Nouvelle playlist collaborative',
            style: TextStyle(color: Colors.white)),
        content: TextField(
          controller: controller,
          autofocus: true,
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(
            hintText: 'Nom de la playlist',
            hintStyle: TextStyle(color: Colors.white38),
            border: UnderlineInputBorder(
              borderSide: BorderSide(color: Color(0xFF2A2A2A)),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child:
                const Text('Annuler', style: TextStyle(color: Colors.white54)),
          ),
          TextButton(
            onPressed: () async {
              if (controller.text.isEmpty) return;
              final navigator = Navigator.of(context);
              final messenger = ScaffoldMessenger.of(context);
              final groupId = await context
                  .read<AppState>()
                  .createCollabPlaylist(controller.text);
              navigator.pop();
              if (groupId == null) {
                messenger.showSnackBar(
                  const SnackBar(
                    content: Text('Échec de la création (connexion NAS ?)'),
                    backgroundColor: Colors.red,
                  ),
                );
                return;
              }
              if (!context.mounted) return;
              _showCollabCodeDialog(context, groupId);
            },
            child:
                const Text('Creer', style: TextStyle(color: Color(0xFF1DB954))),
          ),
        ],
      ),
    );
  }

  void _showCollabCodeDialog(BuildContext context, String groupId) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF1E1E1E),
        title: const Text('Playlist créée !',
            style: TextStyle(color: Colors.white)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Partage ce code à tes amis pour qu\'ils la rejoignent :',
              style: TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 12),
            SelectableText(
              groupId,
              style: const TextStyle(
                color: Color(0xFF1DB954),
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: groupId));
              Navigator.pop(context);
            },
            child: const Text('Copier et fermer',
                style: TextStyle(color: Color(0xFF1DB954))),
          ),
        ],
      ),
    );
  }

  void _showJoinCollabPlaylistDialog(BuildContext context) {
    final codeController = TextEditingController();
    final nameController = TextEditingController();
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF1E1E1E),
        title: const Text('Rejoindre une playlist collaborative',
            style: TextStyle(color: Colors.white)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: codeController,
              autofocus: true,
              style: const TextStyle(color: Colors.white),
              decoration: const InputDecoration(
                hintText: 'Code partagé par ton ami',
                hintStyle: TextStyle(color: Colors.white38),
                border: UnderlineInputBorder(
                  borderSide: BorderSide(color: Color(0xFF2A2A2A)),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: nameController,
              style: const TextStyle(color: Colors.white),
              decoration: const InputDecoration(
                hintText: 'Nom de la playlist (comme chez toi)',
                hintStyle: TextStyle(color: Colors.white38),
                border: UnderlineInputBorder(
                  borderSide: BorderSide(color: Color(0xFF2A2A2A)),
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child:
                const Text('Annuler', style: TextStyle(color: Colors.white54)),
          ),
          TextButton(
            onPressed: () async {
              final code = codeController.text.trim();
              final name = nameController.text.trim();
              if (code.isEmpty || name.isEmpty) return;
              final navigator = Navigator.of(context);
              final messenger = ScaffoldMessenger.of(context);
              final ok =
                  await context.read<AppState>().joinCollabPlaylist(code, name);
              navigator.pop();
              messenger.showSnackBar(
                SnackBar(
                  content: Text(ok
                      ? 'Playlist rejointe !'
                      : 'Code invalide ou connexion NAS impossible'),
                  backgroundColor: ok ? const Color(0xFF2A2A2A) : Colors.red,
                ),
              );
            },
            child: const Text('Rejoindre',
                style: TextStyle(color: Color(0xFF1DB954))),
          ),
        ],
      ),
    );
  }

  void _showCreatePlaylistDialog(BuildContext context) {
    final controller = TextEditingController();
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF1E1E1E),
        title: const Text('Nouvelle playlist',
            style: TextStyle(color: Colors.white)),
        content: TextField(
          controller: controller,
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(
            hintText: 'Nom de la playlist',
            hintStyle: TextStyle(color: Colors.white38),
            border: UnderlineInputBorder(
              borderSide: BorderSide(color: Color(0xFF2A2A2A)),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child:
                const Text('Annuler', style: TextStyle(color: Colors.white54)),
          ),
          TextButton(
            onPressed: () {
              if (controller.text.isNotEmpty) {
                context.read<AppState>().createPlaylist(controller.text);
                Navigator.pop(context);
              }
            },
            child:
                const Text('Creer', style: TextStyle(color: Color(0xFF1DB954))),
          ),
        ],
      ),
    );
  }
}

class _AlbumCoverGrid extends StatelessWidget {
  final String? coverPath;
  const _AlbumCoverGrid({this.coverPath});

  @override
  Widget build(BuildContext context) {
    final path = coverPath;
    final exists = context.read<MusicService>().coverExists(path);

    return LayoutBuilder(builder: (context, constraints) {
      final side = constraints.biggest.shortestSide;
      return Container(
        decoration: BoxDecoration(
          color: const Color(0xFF2A2A2A),
          borderRadius: BorderRadius.circular(8),
          image: exists && path != null
              ? DecorationImage(
                  image: coverImageProvider(context,
                      path: path, width: side, height: side),
                  fit: BoxFit.cover,
                  onError: (_, __) {},
                )
              : null,
        ),
        child: exists != true
            ? const Center(
                child: Icon(Icons.album, color: Colors.white54, size: 48),
              )
            : null,
      );
    });
  }
}

/// Acces a « Partagé à Vinland », avec le nombre de videos TikTok qui
/// attendent une validation ou une correction.
class _TikTokSharesButton extends StatelessWidget {
  const _TikTokSharesButton();

  @override
  Widget build(BuildContext context) {
    final pending =
        context.select<TikTokShareController, int>((c) => c.pendingActionCount);
    return IconButton(
      tooltip: 'Partagé à Vinland',
      icon: Badge(
        isLabelVisible: pending > 0,
        backgroundColor: const Color(0xFF1DB954),
        textColor: Colors.black,
        label: Text('$pending'),
        child: const Icon(Icons.music_video, color: Colors.white),
      ),
      onPressed: () => Navigator.of(context).push(TikTokSharesScreen.route()),
    );
  }
}

/// Onglet « Artistes », avec une pastille quand un artiste suivi a sorti
/// quelque chose de nouveau.
class _ArtistsTabLabel extends StatelessWidget {
  const _ArtistsTabLabel();

  @override
  Widget build(BuildContext context) {
    final unseen =
        context.select<ArtistController, int>((a) => a.unseenReleaseCount);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text('Artistes'),
        if (unseen > 0) ...[
          const SizedBox(width: 6),
          Container(
            width: 8,
            height: 8,
            decoration: const BoxDecoration(
                color: Color(0xFF1DB954), shape: BoxShape.circle),
          ),
        ],
      ],
    );
  }
}
