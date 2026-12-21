import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../controllers/podcast_controller.dart';
import '../../domain/podcasts.dart';
import '../../services/podcast_service.dart';
import '../cover_image.dart';
import '../mini_player.dart';
import 'episode_tile.dart';

/// Navigation entre les pages podcasts : sur téléphone une nouvelle page,
/// sur PC la pile de vues du shell.
class PodcastNav {
  final void Function(PodcastShow show) openShow;
  final VoidCallback openSearch;
  const PodcastNav({required this.openShow, required this.openSearch});

  /// Téléphone : chaque page s'ouvre par-dessus, avec un bouton retour.
  factory PodcastNav.mobile(BuildContext context) {
    late final PodcastNav nav;
    void push(String title, Widget Function() body) =>
        Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => Scaffold(
            backgroundColor: const Color(0xFF121212),
            appBar: AppBar(
              backgroundColor: const Color(0xFF121212),
              foregroundColor: Colors.white,
              title: Text(title),
            ),
            body: body(),
            // Sans lui, rien n'indiquait qu'un épisode était en lecture
            // sur ces pages, ouvertes par-dessus la barre du bas.
            bottomNavigationBar: const SafeArea(
              child: Padding(
                padding: EdgeInsets.fromLTRB(8, 0, 8, 8),
                child: MiniPlayer(),
              ),
            ),
          ),
        ));
    nav = PodcastNav(
      openShow: (show) =>
          push(show.title, () => PodcastShowView(show: show, nav: nav)),
      openSearch: () =>
          push('Rechercher un podcast', () => PodcastSearchView(nav: nav)),
    );
    return nav;
  }
}

/// Section « Podcasts » : podcasts suivis et derniers épisodes.
class PodcastsHomeView extends StatelessWidget {
  final PodcastNav nav;
  final EdgeInsets padding;

  const PodcastsHomeView(
      {super.key, required this.nav, this.padding = EdgeInsets.zero});

  @override
  Widget build(BuildContext context) {
    final podcasts = context.watch<PodcastController>();
    final shows = podcasts.shows;
    final latest = podcasts.latestEpisodes();
    final downloaded = podcasts.downloadedEpisodes;

    return RefreshIndicator(
      color: podcastGreen,
      onRefresh: podcasts.refreshAll,
      child: ListView(
        padding: padding,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
            child: OutlinedButton.icon(
              onPressed: nav.openSearch,
              icon: const Icon(Icons.search, size: 18),
              label: const Text('Rechercher un podcast'),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: const BorderSide(color: Colors.white38),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20)),
              ),
            ),
          ),
          if (shows.isEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(8, 40, 8, 0),
              child: Text(
                'Aucun podcast pour le moment.\nCherche par exemple '
                '« La dernière » de Radio Nova (ou colle l\'adresse RSS '
                "d'un podcast), puis abonne-toi : les nouveaux épisodes "
                'apparaîtront ici.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white54, height: 1.5),
              ),
            )
          else ...[
            const _Header('Mes podcasts'),
            SizedBox(
              height: 176,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: shows.length,
                separatorBuilder: (_, __) => const SizedBox(width: 12),
                itemBuilder: (context, i) => _ShowCard(
                  show: shows[i],
                  onTap: () => nav.openShow(shows[i]),
                ),
              ),
            ),
            if (downloaded.isNotEmpty) ...[
              _Header('Téléchargés (${downloaded.length})'),
              for (final e in downloaded)
                EpisodeTile(episode: e, showPodcastName: true),
            ],
            _Header('Derniers épisodes', busy: podcasts.isRefreshingAny),
            for (final e in latest)
              EpisodeTile(episode: e, showPodcastName: true),
          ],
        ],
      ),
    );
  }
}

/// Page d'un podcast : s'abonner, téléchargement auto, épisodes.
class PodcastShowView extends StatefulWidget {
  final PodcastShow show;
  final PodcastNav nav;
  final EdgeInsets padding;

  const PodcastShowView(
      {super.key,
      required this.show,
      required this.nav,
      this.padding = EdgeInsets.zero});

  @override
  State<PodcastShowView> createState() => _PodcastShowViewState();
}

class _PodcastShowViewState extends State<PodcastShowView> {
  PodcastShow? _preview;
  List<PodcastEpisode>? _previewEpisodes;
  String? _error;

  @override
  void initState() {
    super.initState();
    final podcasts = context.read<PodcastController>();
    if (!podcasts.isSubscribed(widget.show.feedUrl)) unawaited(_loadPreview());
  }

  Future<void> _loadPreview() async {
    try {
      final (show, episodes) =
          await context.read<PodcastController>().preview(widget.show.feedUrl);
      if (!mounted) return;
      setState(() {
        _preview = show;
        _previewEpisodes = episodes;
      });
    } catch (e) {
      if (mounted) setState(() => _error = 'Impossible de lire ce podcast.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final podcasts = context.watch<PodcastController>();
    final subscribed = podcasts.showFor(widget.show.feedUrl);
    final show = subscribed ?? _preview ?? widget.show;
    final episodes = subscribed != null
        ? podcasts.episodesOf(show.feedUrl)
        : _previewEpisodes;

    return ListView(
      padding: widget.padding,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 12, 4, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Artwork(url: show.artworkUrl, size: 120),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(show.title,
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 22,
                            fontWeight: FontWeight.bold)),
                    if (show.author.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(show.author,
                          style: const TextStyle(color: Colors.white54)),
                    ],
                    const SizedBox(height: 12),
                    subscribed == null
                        ? FilledButton.icon(
                            onPressed: () => podcasts.subscribe(show,
                                episodes: _previewEpisodes),
                            icon: const Icon(Icons.add, size: 18),
                            label: const Text("S'abonner"),
                            style: FilledButton.styleFrom(
                                backgroundColor: podcastGreen),
                          )
                        : OutlinedButton.icon(
                            onPressed: () =>
                                _confirmUnsubscribe(context, podcasts, show),
                            icon: const Icon(Icons.check,
                                size: 18, color: podcastGreen),
                            label: const Text('Abonné'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: podcastGreen,
                              side: const BorderSide(color: podcastGreen),
                            ),
                          ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (subscribed != null)
          SwitchListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            activeThumbColor: podcastGreen,
            title: const Text('Télécharger les nouveaux épisodes',
                style: TextStyle(color: Colors.white)),
            subtitle: const Text(
                'Sur cet appareil, pour les écouter sans réseau.',
                style: TextStyle(color: Colors.white54)),
            value: subscribed.autoDownload,
            onChanged: (v) => podcasts.setAutoDownload(show.feedUrl, v),
          ),
        if (show.description != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
            child: Text(show.description!,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white60)),
          ),
        _Header('Épisodes',
            busy: podcasts.isRefreshing(show.feedUrl) ||
                (subscribed == null && episodes == null && _error == null)),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(_error!, style: const TextStyle(color: Colors.white54)),
          ),
        for (final e in episodes ?? const <PodcastEpisode>[])
          EpisodeTile(episode: e, show: show),
      ],
    );
  }

  Future<void> _confirmUnsubscribe(BuildContext context,
      PodcastController podcasts, PodcastShow show) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E1E1E),
        title: Text('Se désabonner de « ${show.title} » ?',
            style: const TextStyle(color: Colors.white)),
        content: const Text(
            'Les épisodes téléchargés de ce podcast seront supprimés de cet '
            'appareil.',
            style: TextStyle(color: Colors.white70)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Annuler',
                  style: TextStyle(color: Colors.white54))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Se désabonner',
                  style: TextStyle(color: podcastGreen))),
        ],
      ),
    );
    if (ok == true) {
      _previewEpisodes = podcasts.episodesOf(show.feedUrl);
      _preview = show;
      await podcasts.unsubscribe(show.feedUrl);
    }
  }
}

/// Recherche dans l'annuaire des podcasts.
class PodcastSearchView extends StatefulWidget {
  final PodcastNav nav;
  final EdgeInsets padding;
  final Future<List<PodcastShow>> Function(String term)? search;
  final Future<(PodcastShow, List<PodcastEpisode>)> Function(String url)?
      fetchFeed;

  const PodcastSearchView(
      {super.key,
      required this.nav,
      this.padding = EdgeInsets.zero,
      this.search,
      this.fetchFeed});

  @override
  State<PodcastSearchView> createState() => _PodcastSearchViewState();
}

class _PodcastSearchViewState extends State<PodcastSearchView> {
  final _controller = TextEditingController();
  List<PodcastShow>? _results;
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    final term = _controller.text.trim();
    if (term.isEmpty) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      // Un podcast absent de l'annuaire (certaines émissions de radio)
      // s'ajoute en collant directement l'adresse de son flux RSS.
      final List<PodcastShow> results;
      if (isFeedAddress(term)) {
        final (show, _) =
            await (widget.fetchFeed ?? PodcastService().fetchFeed).call(term);
        results = [show];
      } else {
        results = await (widget.search ?? PodcastService().search).call(term);
      }
      if (!mounted) return;
      setState(() => _results = results);
    } catch (e) {
      if (mounted) {
        setState(() => _error = isFeedAddress(term)
            ? 'Flux RSS illisible à cette adresse.'
            : 'Recherche impossible.');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final podcasts = context.watch<PodcastController>();
    final results = _results;
    return ListView(
      padding: widget.padding,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 12, 4, 8),
          child: TextField(
            controller: _controller,
            autofocus: true,
            style: const TextStyle(color: Colors.white),
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _run(),
            decoration: InputDecoration(
              hintText: 'Nom du podcast ou adresse RSS',
              hintStyle: const TextStyle(color: Colors.white38),
              prefixIcon: const Icon(Icons.search, color: Colors.white38),
              filled: true,
              fillColor: const Color(0xFF2A2A2A),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ),
        if (_loading)
          const Padding(
            padding: EdgeInsets.all(24),
            child:
                Center(child: CircularProgressIndicator(color: podcastGreen)),
          ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(_error!, style: const TextStyle(color: Colors.white54)),
          ),
        if (results != null && results.isEmpty && !_loading)
          const Padding(
            padding: EdgeInsets.all(16),
            child:
                Text('Aucun podcast', style: TextStyle(color: Colors.white54)),
          ),
        for (final show in results ?? const <PodcastShow>[])
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            leading: _Artwork(url: show.artworkUrl, size: 52),
            title: Text(show.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white)),
            subtitle: Text(show.author,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white54)),
            trailing: podcasts.isSubscribed(show.feedUrl)
                ? const Icon(Icons.check, color: podcastGreen)
                : IconButton(
                    tooltip: "S'abonner",
                    icon: const Icon(Icons.add_circle_outline,
                        color: Colors.white70),
                    onPressed: () => podcasts.subscribe(show),
                  ),
            onTap: () => widget.nav.openShow(show),
          ),
      ],
    );
  }
}

class _Header extends StatelessWidget {
  final String title;
  final bool busy;
  const _Header(this.title, {this.busy = false});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
        child: Row(
          children: [
            Text(title,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w600)),
            if (busy) ...[
              const SizedBox(width: 10),
              const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: podcastGreen)),
            ],
          ],
        ),
      );
}

class _ShowCard extends StatelessWidget {
  final PodcastShow show;
  final VoidCallback onTap;
  const _ShowCard({required this.show, required this.onTap});

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 130,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Artwork(url: show.artworkUrl, size: 130),
              const SizedBox(height: 6),
              Text(show.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: Colors.white, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      );
}

class _Artwork extends StatelessWidget {
  final String? url;
  final double size;
  const _Artwork({required this.url, required this.size});

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: SizedBox(
          width: size,
          height: size,
          child: url != null
              ? Image(
                  image: coverImageProvider(context,
                      path: url!, width: size, height: size),
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => const _Fallback(),
                )
              : const _Fallback(),
        ),
      );
}

class _Fallback extends StatelessWidget {
  const _Fallback();

  @override
  Widget build(BuildContext context) => const ColoredBox(
        color: Color(0xFF2A2A2A),
        child: Center(child: Icon(Icons.podcasts, color: Colors.white38)),
      );
}
