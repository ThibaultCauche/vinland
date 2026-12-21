import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/app_state.dart';
import '../models/album.dart';
import '../models/playlist.dart';
import '../widgets/smooth_scroll.dart';
import '../widgets/cover_image.dart';
import 'glass.dart';
import '../controllers/artist_controller.dart';
import '../domain/artist_follow.dart';
import '../widgets/library_artists_view.dart';
import '../widgets/podcasts/podcast_views.dart';

enum _LibrarySection { playlists, albums, artists, podcasts }

/// Bibliotheque desktop : grille de playlists/albums dans des cartes en
/// verre. L'import de fichiers locaux a son propre onglet dans la sidebar
/// (voir DesktopImportView) -- avant ici sous forme de petit bouton, jugé
/// difficile a trouver (retour utilisateur).
class DesktopLibraryView extends StatefulWidget {
  final ValueChanged<Playlist> onOpenPlaylist;
  final ValueChanged<Album> onOpenAlbum;
  final ValueChanged<String> onOpenArtist;
  final ValueChanged<NewRelease> onOpenRelease;
  final PodcastNav podcastNav;

  const DesktopLibraryView({
    super.key,
    required this.onOpenPlaylist,
    required this.onOpenAlbum,
    required this.onOpenArtist,
    required this.onOpenRelease,
    required this.podcastNav,
  });

  @override
  State<DesktopLibraryView> createState() => _DesktopLibraryViewState();
}

class _DesktopLibraryViewState extends State<DesktopLibraryView> {
  _LibrarySection _section = _LibrarySection.playlists;
  final _scrollController = SmoothScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Selector<AppState, (List<Playlist>, List<Album>)>(
      selector: (_, state) => (state.playlists, state.likedAlbums),
      builder: (context, data, __) {
        final (playlists, albums) = data;
        final allTracks = context.read<AppState>().allTracks;
        String? firstTrackCover(Playlist pl) {
          if (pl.trackIds.isEmpty) return null;
          for (final t in allTracks) {
            if (t.id == pl.trackIds.first) return t.coverPath;
          }
          return null;
        }

        // top: DesktopGlass.topInset -- meme raison que DesktopSearchView :
        // le titre fixe de cette page doit demarrer sous la TopBar flottante
        // du shell plutot que de s'y superposer.
        return Padding(
          padding: const EdgeInsets.only(top: DesktopGlass.topInset),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Bibliothèque',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 24,
                      fontWeight: FontWeight.bold)),
              const SizedBox(height: 16),
              Row(
                children: [
                  _SegmentButton(
                    label: 'Playlists (${playlists.length})',
                    active: _section == _LibrarySection.playlists,
                    onTap: () =>
                        setState(() => _section = _LibrarySection.playlists),
                  ),
                  const SizedBox(width: 8),
                  _SegmentButton(
                    label: 'Albums (${albums.length})',
                    active: _section == _LibrarySection.albums,
                    onTap: () =>
                        setState(() => _section = _LibrarySection.albums),
                  ),
                  const SizedBox(width: 8),
                  _SegmentButton(
                    label: context.select<ArtistController, int>(
                                (a) => a.unseenReleaseCount) >
                            0
                        ? 'Artistes •'
                        : 'Artistes',
                    active: _section == _LibrarySection.artists,
                    onTap: () =>
                        setState(() => _section = _LibrarySection.artists),
                  ),
                  const SizedBox(width: 8),
                  _SegmentButton(
                    label: 'Podcasts',
                    active: _section == _LibrarySection.podcasts,
                    onTap: () =>
                        setState(() => _section = _LibrarySection.podcasts),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              Expanded(
                child: _section == _LibrarySection.podcasts
                    ? PodcastsHomeView(
                        nav: widget.podcastNav,
                        padding: const EdgeInsets.only(
                            right: 24, bottom: DesktopGlass.playerBarReserve),
                      )
                    : _section == _LibrarySection.artists
                        ? LibraryArtistsView(
                            padding: const EdgeInsets.only(
                                right: 24,
                                bottom: DesktopGlass.playerBarReserve),
                            onOpenArtist: widget.onOpenArtist,
                            onOpenRelease: widget.onOpenRelease,
                          )
                        : _section == _LibrarySection.playlists
                            ? _grid(
                                count: playlists.length,
                                builder: (i) {
                                  final pl = playlists[i];
                                  return _GridTile(
                                    title: pl.name,
                                    subtitle: '${pl.trackIds.length} titre(s)',
                                    coverPath: firstTrackCover(pl),
                                    icon: Icons.queue_music,
                                    onTap: () => widget.onOpenPlaylist(pl),
                                  );
                                },
                                empty: 'Aucune playlist',
                              )
                            : _grid(
                                count: albums.length,
                                builder: (i) {
                                  final album = albums[i];
                                  return _GridTile(
                                    title: album.title,
                                    subtitle: album.artist,
                                    coverPath: album.coverPath,
                                    icon: Icons.album,
                                    onTap: () => widget.onOpenAlbum(album),
                                  );
                                },
                                empty: 'Aucun album like',
                              ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _grid({
    required int count,
    required Widget Function(int) builder,
    required String empty,
  }) {
    if (count == 0) {
      return Center(
          child: Text(empty, style: const TextStyle(color: Colors.white38)));
    }
    return GridView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.only(
          right: 24, bottom: DesktopGlass.playerBarReserve),
      // maxCrossAxisExtent (pas un nombre de colonnes fixe) : meme modele
      // que les tuiles album de l'accueil/la recherche -- avec un nombre de
      // colonnes fige a 5, les tuiles devenaient enormes des que la fenetre
      // etait large et qu'il n'y avait que 1-2 playlists (retour
      // utilisateur), au lieu de rester a taille raisonnable et laisser de
      // nouvelles colonnes apparaitre.
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 166,
        mainAxisExtent: 210,
        crossAxisSpacing: 8,
        mainAxisSpacing: 8,
      ),
      itemCount: count,
      itemBuilder: (context, i) => builder(i),
    );
  }
}

class _SegmentButton extends StatelessWidget {
  final String label;
  final bool active;
  final VoidCallback onTap;
  const _SegmentButton(
      {required this.label, required this.active, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active
          ? Colors.white.withValues(alpha: 0.16)
          : Colors.white.withValues(alpha: 0.05),
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Text(label,
              style: TextStyle(
                  color: active ? Colors.white : Colors.white54,
                  fontSize: 13,
                  fontWeight: FontWeight.w600)),
        ),
      ),
    );
  }
}

class _GridTile extends StatelessWidget {
  final String title;
  final String subtitle;
  final String? coverPath;
  final IconData icon;
  final VoidCallback onTap;

  const _GridTile({
    required this.title,
    required this.subtitle,
    required this.coverPath,
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final path = coverPath;
    final exists = context.read<AppState>().coverExists(path);

    return DesktopHoverable(
      onTap: onTap,
      // Padding(8) autour de la colonne, pas seulement de la cover : meme
      // habillage que les tuiles album de l'accueil (_albumShelf), ou la
      // surbrillance au survol deborde legerement de la cover au lieu de la
      // suivre au pixel pres (retour utilisateur).
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Taille fixe (pas Expanded sur toute la cellule) -- meme
            // modele que DesktopShelfCover (accueil/recherche/"tout
            // afficher").
            Container(
              width: 150,
              height: 150,
              decoration: BoxDecoration(
                color: const Color(0xFF2A2A2A),
                borderRadius: BorderRadius.circular(DesktopGlass.radiusSm),
                image: exists && path != null
                    ? DecorationImage(
                        image: coverImageProvider(context,
                            path: path, width: 150, height: 150),
                        fit: BoxFit.cover,
                        onError: (_, __) {},
                      )
                    : null,
              ),
              child:
                  !exists ? Icon(icon, color: Colors.white54, size: 40) : null,
            ),
            const SizedBox(height: 8),
            Text(title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w500)),
            Text(subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white54, fontSize: 11)),
          ],
        ),
      ),
    );
  }
}
