import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../controllers/artist_controller.dart';
import '../domain/artist_follow.dart';
import '../models/track.dart';
import '../providers/app_state.dart';
import '../services/matching_service.dart';
import 'artist_avatar.dart';
import 'cover_image.dart';

const _green = Color(0xFF1DB954);

/// Section « Artistes » de la bibliothèque (téléphone et PC) : nouvelles
/// sorties des artistes suivis, artistes suivis, puis tous les artistes
/// présents sur le NAS.
class LibraryArtistsView extends StatefulWidget {
  final ValueChanged<String> onOpenArtist;
  final ValueChanged<NewRelease> onOpenRelease;
  final String query;
  final EdgeInsets padding;
  final ScrollController? controller;

  const LibraryArtistsView({
    super.key,
    required this.onOpenArtist,
    required this.onOpenRelease,
    this.query = '',
    this.padding = EdgeInsets.zero,
    this.controller,
  });

  @override
  State<LibraryArtistsView> createState() => _LibraryArtistsViewState();
}

class _LibraryArtistsViewState extends State<LibraryArtistsView> {
  @override
  void initState() {
    super.initState();
    // Ouvrir la section = nouveautés vues : plus de pastille.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<ArtistController>().markReleasesSeen();
    });
  }

  @override
  Widget build(BuildContext context) {
    final artists = context.watch<ArtistController>();
    final tracks = context.select<AppState, List<Track>>((s) => s.allTracks);
    final query = MatchingService.normalize(widget.query);
    final all = libraryArtists(tracks, artists.follows)
        .where((a) =>
            query.isEmpty || MatchingService.normalize(a.name).contains(query))
        .toList();
    final followed = all.where((a) => a.followed).toList();
    final releases = query.isEmpty ? artists.releases : const <NewRelease>[];

    return CustomScrollView(
      controller: widget.controller,
      slivers: [
        SliverPadding(
          padding: EdgeInsets.only(
              left: widget.padding.left, right: widget.padding.right),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              if (releases.isNotEmpty) ...[
                _SectionHeader(
                  'Nouvelles sorties',
                  trailing: artists.isChecking
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: _green))
                      : null,
                ),
                SizedBox(
                  height: 196,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: releases.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 12),
                    itemBuilder: (context, i) => _ReleaseCard(
                      release: releases[i],
                      onTap: () => widget.onOpenRelease(releases[i]),
                    ),
                  ),
                ),
              ],
              if (followed.isNotEmpty) ...[
                _SectionHeader(
                  'Abonnements',
                  trailing: query.isEmpty
                      ? TextButton(
                          onPressed: artists.isChecking
                              ? null
                              : () async {
                                  final n = await artists.checkNewReleases(
                                      force: true);
                                  if (n == 0 && context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                        const SnackBar(
                                            content: Text(
                                                'Aucune nouvelle sortie pour le moment')));
                                  }
                                },
                          child: const Text('Vérifier',
                              style: TextStyle(color: _green)),
                        )
                      : null,
                ),
                for (final a in followed)
                  _ArtistRow(
                      artist: a, onTap: () => widget.onOpenArtist(a.name)),
              ],
              _SectionHeader('Tous les artistes (${all.length})'),
              if (all.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 32),
                  child: Center(
                    child: Text('Aucun artiste',
                        style: TextStyle(color: Colors.white38)),
                  ),
                ),
            ]),
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.only(
              left: widget.padding.left,
              right: widget.padding.right,
              bottom: widget.padding.bottom),
          sliver: SliverList(
            delegate: SliverChildBuilderDelegate(
              (context, i) => _ArtistRow(
                  artist: all[i],
                  onTap: () => widget.onOpenArtist(all[i].name)),
              childCount: all.length,
            ),
          ),
        ),
      ],
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  final Widget? trailing;
  const _SectionHeader(this.title, {this.trailing});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(title,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w600)),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

class _ArtistRow extends StatelessWidget {
  final LibraryArtist artist;
  final VoidCallback onTap;
  const _ArtistRow({required this.artist, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final count = artist.trackCount;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      onTap: onTap,
      leading: ArtistAvatar(
        artistName: artist.name,
        fallbackCoverPath: artist.coverPath,
        size: 44,
      ),
      title: Text(artist.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: Colors.white)),
      subtitle: Text(
          count == 0
              ? 'Pas encore sur le NAS'
              : '$count titre${count > 1 ? 's' : ''}',
          style: const TextStyle(color: Colors.white54, fontSize: 12)),
      trailing: artist.followed
          ? const Icon(Icons.notifications_active, color: _green, size: 18)
          : null,
    );
  }
}

class _ReleaseCard extends StatelessWidget {
  final NewRelease release;
  final VoidCallback onTap;
  const _ReleaseCard({required this.release, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final artists = context.watch<ArtistController>();
    final progress = artists.releaseProgress(release.albumId);
    final downloading = progress != null && !progress.isFinished;
    return SizedBox(
      width: 140,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: SizedBox(
                    width: 140,
                    height: 140,
                    child: release.coverUrl != null
                        ? Image(
                            image: coverImageProvider(context,
                                path: release.coverUrl!,
                                width: 140,
                                height: 140),
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) =>
                                const _CoverPlaceholder(),
                          )
                        : const _CoverPlaceholder(),
                  ),
                ),
                if (downloading)
                  Positioned(
                    right: 6,
                    bottom: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.black87,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                          '${progress.done + progress.failed}/${progress.total}',
                          style: const TextStyle(
                              color: Colors.white, fontSize: 11)),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(release.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: Colors.white, fontWeight: FontWeight.w600)),
            Text('${release.kindLabel} • ${release.artistName}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white54, fontSize: 12)),
          ],
        ),
      ),
    );
  }
}

class _CoverPlaceholder extends StatelessWidget {
  const _CoverPlaceholder();

  @override
  Widget build(BuildContext context) => const ColoredBox(
        color: Color(0xFF2A2A2A),
        child: Center(child: Icon(Icons.album, color: Colors.white38)),
      );
}
