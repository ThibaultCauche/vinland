import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/app_state.dart';
import '../models/album.dart';
import '../models/track.dart';
import '../widgets/smooth_scroll.dart';
import 'desktop_hero_card.dart';
import 'desktop_track_row.dart';
import 'glass.dart';

/// Vue generique "collection de titres" (playlist, album ou artiste) :
/// hero card + liste, reutilisee par les trois car la reference Behance
/// montre exactement cette mise en page pour une playlist.
///
/// Le tout vit dans un seul CustomScrollView (hero card + liste des titres
/// comme slivers d'un meme Scrollable) plutot qu'une hero card fixe au-dessus
/// d'une ListView independante : sinon la molette ne fait defiler que quand
/// le curseur survole precisement la liste, pas le reste de la page (aucun
/// Scrollable ancetre au-dessus d'elle). Ca permet aussi a la hero card de se
/// reduire "gratuitement" via le protocole SliverPersistentHeader
/// (shrinkOffset fourni par le framework) plutot qu'un listener de scroll
/// manuel qui recalculait une hauteur en concurrence avec le defilement
/// qu'il etait cense suivre.
class DesktopCollectionView extends StatefulWidget {
  final String title;
  final String subtitle;
  final String? coverPath;
  final List<Track> tracks;
  final bool? isLiked;
  final VoidCallback? onToggleLike;
  // Optionnels : sans eux la colonne album / les noms d'artiste des lignes
  // restent de simples textes non cliquables (voir DesktopTrackRow).
  final void Function(Album album)? onOpenAlbum;
  final void Function(String artistName)? onOpenArtist;
  // Non-null uniquement pour une playlist (pas de sens pour "Titres likes",
  // seul autre appelant de cette vue).
  final VoidCallback? onShare;
  final VoidCallback? onSendToFriend;

  /// Enregistre cette collection dans "Recemment ecoute" (accueil) --
  /// l'appelant construit le RecentPlay (id/titre different pour une
  /// playlist vs "Titres likes", voir DesktopAppShell), cette vue se
  /// contente d'appeler au bon moment. Sans ce callback, jouer depuis une
  /// playlist ou les titres likes ne l'ajoutait jamais aux tuiles de
  /// l'accueil (contrairement a un album/artiste) -- retour utilisateur.
  final VoidCallback? onRecordRecent;

  /// Actions du menu "..." de la hero card (voir DesktopHeroCard) -- vide
  /// (defaut) pour "Titres likes", qui n'a pas de vraie playlist derriere.
  final List<DesktopHeroMenuAction> moreActions;

  /// Ajoute la puce « Super-likes » (page des titres likes).
  final bool superLikesFilter;

  const DesktopCollectionView({
    super.key,
    required this.title,
    required this.subtitle,
    required this.coverPath,
    required this.tracks,
    this.isLiked,
    this.onToggleLike,
    this.onOpenAlbum,
    this.onOpenArtist,
    this.onShare,
    this.onSendToFriend,
    this.onRecordRecent,
    this.moreActions = const [],
    this.superLikesFilter = false,
  });

  @override
  State<DesktopCollectionView> createState() => _DesktopCollectionViewState();
}

class _DesktopCollectionViewState extends State<DesktopCollectionView> {
  final _scrollController = SmoothScrollController();
  // null = pas de filtre (tous les titres). Le genre vient des metadonnees
  // Navidrome (Track.genre) -- absent pour les titres importes localement.
  String? _selectedGenre;
  static const _superLikesFilter = 'Super-likes';

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  /// Genres distincts presents dans la collection, du plus frequent au moins
  /// frequent (comme les puces de filtre Spotify). Vide si les titres n'ont
  /// pas de genre ou n'en ont qu'un seul en commun -- un filtre a une seule
  /// valeur possible n'apporte rien.
  List<String> _distinctGenres(List<Track> tracks) {
    final counts = <String, int>{};
    for (final t in tracks) {
      final g = t.genre?.trim();
      if (g == null || g.isEmpty) continue;
      counts[g] = (counts[g] ?? 0) + 1;
    }
    if (counts.length < 2) return const [];
    return counts.keys.toList()
      ..sort((a, b) => counts[b]!.compareTo(counts[a]!));
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.title;
    final subtitle = widget.subtitle;
    final coverPath = widget.coverPath;
    final tracks = widget.tracks;
    final isLiked = widget.isLiked;
    final onToggleLike = widget.onToggleLike;
    final state = context.read<AppState>();
    final songCount = '${tracks.length} titre${tracks.length > 1 ? 's' : ''}';

    final genres = [
      if (widget.superLikesFilter) _superLikesFilter,
      ..._distinctGenres(tracks),
    ];
    final selectedGenre =
        genres.contains(_selectedGenre) ? _selectedGenre : null;
    final filteredTracks = selectedGenre == null
        ? tracks
        : selectedGenre == _superLikesFilter
            ? tracks.where((t) => t.superLiked).toList()
            : tracks.where((t) => t.genre?.trim() == selectedGenre).toList();
    // Titres "Titres likes" importes via CSV mais introuvables sur le NAS
    // (Track.isPlaceholder) : affiches grises dans la liste (DesktopTrackRow)
    // mais jamais dans une file de lecture -- pas de fichier reel a jouer.
    // Sans objet pour album/playlist/artiste (aucun placeholder n'y figure),
    // donc identique a filteredTracks partout ailleurs.
    final playableTracks =
        filteredTracks.where((t) => !t.isPlaceholder).toList();

    // Resolution album par titre calculee une fois par build (pas par ligne)
    // pour eviter de rescanner state.albums a chaque item de la liste.
    final albumByTrackId = <String, Album>{};
    if (widget.onOpenAlbum != null) {
      for (final album in state.albums) {
        for (final id in album.trackIds) {
          albumByTrackId[id] = album;
        }
      }
    }

    // topInsetCompact (pas topInset) : cette vue poussee dans la pile n'a
    // pas la barre de recherche persistante du TopBar (masquee ici, voir
    // _TopBar.showSearchBar), donc pas besoin de lui reserver sa place --
    // seule la barre de titre custom compte, sinon un grand vide separait
    // le haut de la fenetre du bloc titre/cover (retour testeurs).
    return Padding(
      padding: const EdgeInsets.only(top: DesktopGlass.topInsetCompact),
      child: CustomScrollView(
        controller: _scrollController,
        slivers: [
          SliverPersistentHeader(
            pinned: true,
            delegate: _CollapsingHeroDelegate(
              title: title,
              subtitle: subtitle,
              metaLabel: songCount,
              coverPath: coverPath,
              isLiked: isLiked ?? false,
              onToggleLike: onToggleLike,
              onShuffle: playableTracks.isEmpty
                  ? () {}
                  : () {
                      widget.onRecordRecent?.call();
                      final shuffled = List<Track>.of(playableTracks)
                        ..shuffle();
                      state.playTrack(shuffled.first, trackList: shuffled);
                    },
              onShare: widget.onShare,
              onSendToFriend: widget.onSendToFriend,
              moreActions: widget.moreActions,
            ),
          ),
          // 20 -> 10 : l'espace entre le bloc et la liste etait trop
          // genereux, cumule avec la marge bottom:8 du delegate (retour
          // testeurs : "moins d'espace en bas du bloc").
          const SliverToBoxAdapter(child: SizedBox(height: 10)),
          if (genres.isNotEmpty)
            SliverToBoxAdapter(
              child: _GenreChipsBar(
                genres: genres,
                selected: selectedGenre,
                onSelect: (g) => setState(
                    () => _selectedGenre = g == _selectedGenre ? null : g),
              ),
            ),
          if (filteredTracks.isEmpty)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Text('Aucun titre',
                    style: TextStyle(color: Colors.white38)),
              ),
            )
          else
            Selector<AppState, Track?>(
              selector: (_, s) => s.displayTrack,
              builder: (context, currentTrack, __) {
                return SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (context, i) {
                      final track = filteredTracks[i];
                      final album = albumByTrackId[track.id];
                      return DesktopTrackRow(
                        track: track,
                        isPlaying: currentTrack?.id == track.id,
                        onTap: () {
                          widget.onRecordRecent?.call();
                          state.playTrack(track, trackList: playableTracks);
                        },
                        onLike: () => state.toggleLike(track.id),
                        onMore: () {},
                        onOpenAlbum: album == null || widget.onOpenAlbum == null
                            ? null
                            : () => widget.onOpenAlbum!(album),
                        onOpenArtist: widget.onOpenArtist,
                      );
                    },
                    childCount: filteredTracks.length,
                  ),
                );
              },
            ),
          const SliverToBoxAdapter(
              child: SizedBox(height: DesktopGlass.playerBarReserve)),
        ],
      ),
    );
  }
}

/// Rangee de puces de filtre par genre (defilement horizontal), au-dessus de
/// la liste -- comme le fait Spotify sur "Titres likes". Retape sur la puce
/// selectionnee pour revenir a "tous les titres".
class _GenreChipsBar extends StatelessWidget {
  final List<String> genres;
  final String? selected;
  final void Function(String genre) onSelect;

  const _GenreChipsBar({
    required this.genres,
    required this.selected,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 40,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        itemCount: genres.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final genre = genres[i];
          final isSelected = genre == selected;
          return _GenreChip(
            label: genre,
            selected: isSelected,
            onTap: () => onSelect(genre),
          );
        },
      ),
    );
  }
}

class _GenreChip extends StatefulWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _GenreChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  State<_GenreChip> createState() => _GenreChipState();
}

class _GenreChipState extends State<_GenreChip> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            color: selected
                ? Colors.white
                : Colors.white.withValues(alpha: _hover ? 0.16 : 0.08),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(
            widget.label,
            style: TextStyle(
              color: selected ? Colors.black : Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

/// Delegate du header retractable : etendu (232px) en haut de page, reduit
/// a 96px une fois qu'on a defile d'autant, puis reste epingle a cette
/// taille minimale (pinned: true ci-dessus) pour continuer a montrer le
/// titre de la collection pendant qu'on parcourt la liste.
class _CollapsingHeroDelegate extends SliverPersistentHeaderDelegate {
  final String title;
  final String subtitle;
  final String metaLabel;
  final String? coverPath;
  final bool isLiked;
  final VoidCallback? onToggleLike;
  final VoidCallback onShuffle;
  final VoidCallback? onShare;
  final VoidCallback? onSendToFriend;
  final List<DesktopHeroMenuAction> moreActions;

  _CollapsingHeroDelegate({
    required this.title,
    required this.subtitle,
    required this.metaLabel,
    required this.coverPath,
    required this.onShuffle,
    this.isLiked = false,
    this.onToggleLike,
    this.onShare,
    this.onSendToFriend,
    this.moreActions = const [],
  });

  static const double _maxExtent = 220;
  // Doit rester synchronisee avec la hauteur minimale de DesktopHeroCard
  // (_lerp(220, 88, shrink)) : le titre + like + lecture aleatoire sont
  // etales sur une seule ligne une fois reduit (pas empiles), donc pas
  // besoin d'une barre aussi haute que lorsqu'ils etaient sur 2 "etages".
  static const double _minExtent = 88;

  @override
  double get maxExtent => _maxExtent;

  @override
  double get minExtent => _minExtent;

  @override
  Widget build(
      BuildContext context, double shrinkOffset, bool overlapsContent) {
    final double shrink =
        (shrinkOffset / (_maxExtent - _minExtent)).clamp(0.0, 1.0);
    // Flou (comme AppBarBlurBackground, page Parametres) plutot qu'un bloc
    // de couleur : rend la liste qui defile en dessous illisible partout ou
    // le bandeau ne la couvre pas deja (marges, coins arrondis) sans peindre
    // par-dessus un rectangle qui jure avec le fond de la page -- le
    // bandeau lui-meme n'est pas touche, il reste juste peint par-dessus ce
    // calque (opaque) comme avant. Coins bas arrondis (comme la carte),
    // coins hauts carres (inutile de les arrondir, cote fenetre) : sans ca
    // le calque garde une silhouette rectangulaire nette, visible a l'oeil
    // quand une cover contrastee defile derriere (retour utilisateur). Sigma
    // plus bas + leger voile noir : moins de contraste dans le flou, donc
    // les covers qui passent dessous l'assombrissent moins fort.
    return ClipRect(
      child: Stack(
        children: [
          Padding(
            // Meme retrait (bottom: 4, right: 23) et meme rayon que la carte
            // juste en dessous : ce calque doit epouser EXACTEMENT sa forme
            // (retour utilisateur) pour rester invisible derriere elle,
            // plutot que de deborder en un rectangle plus grand qu'elle et
            // donc detectable a l'oeil (l'ancienne version, en Positioned.fill
            // sur toute la boite du header).
            padding: const EdgeInsets.only(bottom: 4, right: 23),
            child: ClipRRect(
              borderRadius: const BorderRadius.only(
                bottomLeft: Radius.circular(DesktopGlass.radiusLg),
                bottomRight: Radius.circular(DesktopGlass.radiusLg),
              ),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                child: Container(color: Colors.black.withValues(alpha: 0.12)),
              ),
            ),
          ),
          RepaintBoundary(
            child: Padding(
              // right: 23 (pas 24) -- une des deux boites (carte ou colonne de
              // titres) deborde de 1px en permanence sur la droite, visible en
              // haut du bandeau ; reduire la marge d'autant l'absorbe (retour
              // utilisateur). Le reste de la marge est celle du BLOC entier par
              // rapport au bord de la fenetre (retour testeurs), pas seulement
              // de l'image a l'interieur.
              padding: const EdgeInsets.only(bottom: 4, right: 23),
              child: DesktopHeroCard(
                title: title,
                subtitle: subtitle,
                metaLabel: metaLabel,
                coverPath: coverPath,
                isLiked: isLiked,
                onToggleLike: onToggleLike,
                onShuffle: onShuffle,
                onShare: onShare,
                onSendToFriend: onSendToFriend,
                moreActions: moreActions,
                shrink: shrink,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _CollapsingHeroDelegate oldDelegate) {
    return title != oldDelegate.title ||
        subtitle != oldDelegate.subtitle ||
        metaLabel != oldDelegate.metaLabel ||
        coverPath != oldDelegate.coverPath ||
        isLiked != oldDelegate.isLiked ||
        onToggleLike != oldDelegate.onToggleLike ||
        onShuffle != oldDelegate.onShuffle ||
        onShare != oldDelegate.onShare ||
        onSendToFriend != oldDelegate.onSendToFriend;
  }
}
