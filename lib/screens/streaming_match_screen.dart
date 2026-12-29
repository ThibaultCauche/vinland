import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/track.dart';
import '../providers/app_state.dart';
import '../services/import_matcher.dart';
import '../services/missing_batch_service.dart';
import '../services/streaming_import_service.dart';
import '../widgets/app_background.dart';
import '../widgets/app_bar_safe_area.dart';
import '../widgets/app_messenger.dart';
import '../widgets/bottom_bar_reserve.dart';
import '../widgets/missing_batch_panel.dart';

const _green = Color(0xFF1DB954);

/// Compare un compte importe avec la musique du NAS : chaque playlist peut
/// etre decochee, ou versee dans les titres likes, avant de lancer l'import.
class StreamingMatchScreen extends StatefulWidget {
  const StreamingMatchScreen(
      {super.key, required this.lists, this.batchService});

  final List<ImportedList> lists;
  final MissingBatchService? batchService;

  @override
  State<StreamingMatchScreen> createState() => _StreamingMatchScreenState();
}

class _MatchedSource {
  _MatchedSource(this.source, this.rows)
      : found = rows.where((r) => r.$2 != null).length;

  final ImportedList source;
  final List<(Map<String, String>, Track?)> rows;
  final int found;
  bool selected = true;
  bool expanded = false;
}

class _StreamingMatchScreenState extends State<StreamingMatchScreen> {
  List<_MatchedSource>? _sources;
  int _compared = 0;
  bool _missingOnly = false;
  bool _importing = false;

  int get _total => widget.lists.fold(0, (n, l) => n + l.tracks.length);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _match());
  }

  Future<void> _match() async {
    final state = context.read<AppState>();
    // Compte tout neuf : la bibliotheque arrive encore du NAS. Comparer
    // maintenant donnerait presque tout en « manquant ».
    while (mounted && state.isSyncing) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    if (!mounted) return;
    final matcher = ImportMatcher(state.allTracks);
    final sources = <_MatchedSource>[];
    final clock = Stopwatch()..start();
    for (final list in widget.lists) {
      final rows = <(Map<String, String>, Track?)>[];
      for (final t in list.tracks) {
        rows.add((
          t,
          matcher
              .match(t['title'] ?? '', t['artist'] ?? '',
                  album: t['album'] ?? '')
              ?.track
        ));
        _compared++;
        // Rend la main a l'affichage entre deux images.
        if (clock.elapsedMilliseconds > 30) {
          if (!mounted) return;
          setState(() {});
          await Future<void>.delayed(Duration.zero);
          clock.reset();
        }
      }
      sources.add(_MatchedSource(list, rows));
    }
    if (!mounted) return;
    if (sources.length == 1) sources.single.expanded = true;
    setState(() => _sources = sources);
  }

  Future<void> _import() async {
    final state = context.read<AppState>();
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _importing = true);
    try {
      final done = await state.importLibrary([
        for (final s in _sources!)
          if (s.selected)
            (name: s.source.name, isLikes: s.source.isLikes, tracks: s.rows),
      ]);
      if (done.missing > 0 && mounted) await _offerDownload(state);
      navigator.popUntil((route) => route.isFirst);
      state.setTab(1);
      messenger.showSnackBar(SnackBar(
        backgroundColor: _green,
        duration: const Duration(seconds: 6),
        content: Text([
          if (done.playlists > 0) _count(done.playlists, 'playlist'),
          if (done.liked > 0) _count(done.liked, 'titre liké', 'titres likés'),
          if (done.missing > 0)
            _count(done.missing, 'titre manquant', 'titres manquants'),
          if (done.playlists + done.liked + done.missing == 0)
            'Tout était déjà importé',
        ].join(', ')),
      ));
    } catch (e) {
      debugPrint('[Import] $e');
      if (mounted) setState(() => _importing = false);
      messenger.showSnackBar(const SnackBar(
        backgroundColor: Colors.red,
        content: Text("L'import s'est arrêté. Relance-le : ce qui est déjà "
            'fait ne sera pas doublé.'),
      ));
    }
  }

  /// Le compte est pret : reste a faire venir les titres absents du NAS.
  Future<void> _offerDownload(AppState state) async {
    final service = widget.batchService ?? MissingBatchService();
    if (!service.isConfigured) return;
    if (!await confirmMissingBatch(context, state.missingTracks.length)) return;
    try {
      await service.start(state.missingTracks);
    } on MissingBatchException catch (e) {
      // L'import, lui, a reussi : a relancer depuis « Titres manquants ».
      showAppMessage('${e.message} Tu pourras relancer depuis Paramètres > '
          'Titres manquants.');
    }
  }

  static String _count(int n, String one, [String? many]) =>
      '$n ${n > 1 ? many ?? '${one}s' : one}';

  @override
  Widget build(BuildContext context) {
    final sources = _sources;
    final canImport = !_importing && (sources?.any((s) => s.selected) ?? false);
    return PopScope(
      canPop: !_importing,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        extendBodyBehindAppBar: true,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          flexibleSpace: const AppBarBlurBackground(),
          title: const Text('Correspondances',
              style: TextStyle(color: Colors.white)),
          iconTheme: const IconThemeData(color: Colors.white),
          actions: [
            if (sources != null)
              TextButton(
                onPressed: canImport ? _import : null,
                child: Text(_importing ? 'Import…' : 'Importer',
                    style: TextStyle(
                        color: canImport ? _green : Colors.white38,
                        fontWeight: FontWeight.bold)),
              ),
          ],
        ),
        body: PlatformBackground(
          child: Padding(
            padding: EdgeInsets.only(top: appBarSafeTopPadding(context)),
            child: sources == null || _importing
                ? _buildWaiting()
                : _buildResult(sources),
          ),
        ),
      ),
    );
  }

  Widget _buildWaiting() {
    final syncing =
        context.select<AppState, bool>((s) => s.isSyncing) && !_importing;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const CircularProgressIndicator(color: _green),
            const SizedBox(height: 16),
            Text(
              _importing
                  ? 'Import en cours, garde Vinland ouvert…'
                  : syncing
                      ? 'Chargement de la musique du serveur…'
                      : 'Recherche des titres : $_compared sur $_total',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white54),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildResult(List<_MatchedSource> sources) {
    final found = sources.fold(0, (n, s) => n + s.found);
    // Une ligne par playlist, suivie de ses titres si elle est ouverte.
    final items = <Object>[
      for (final s in sources) ...[
        s,
        if (s.expanded)
          for (final r in s.rows)
            if (!_missingOnly || r.$2 == null) r,
      ],
    ];
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '$found titres trouvés sur $_total',
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w600),
                ),
              ),
              FilterChip(
                label: const Text('Manquants'),
                selected: _missingOnly,
                onSelected: (v) => setState(() => _missingOnly = v),
                selectedColor: Colors.orange.withValues(alpha: 0.3),
                backgroundColor: const Color(0xFF1E1E1E),
                checkmarkColor: Colors.white,
                labelStyle: const TextStyle(color: Colors.white),
              ),
            ],
          ),
        ),
        Expanded(
            // Sans ce Material, le fond de l'ecran cache l'effet au toucher.
            child: Material(
          type: MaterialType.transparency,
          child: ListView.builder(
            padding: EdgeInsets.only(bottom: bottomBarReserve(context)),
            itemCount: items.length,
            itemBuilder: (context, i) => switch (items[i]) {
              final _MatchedSource s => _buildSource(s),
              final (Map<String, String>, Track?) r => _buildRow(r),
              _ => const SizedBox.shrink(),
            },
          ),
        )),
      ],
    );
  }

  Widget _buildSource(_MatchedSource s) => ListTile(
        contentPadding: const EdgeInsets.only(left: 4, right: 8),
        leading: Checkbox(
          value: s.selected,
          activeColor: _green,
          onChanged: (v) => setState(() => s.selected = v ?? false),
        ),
        title: Text(s.source.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white)),
        subtitle: Text('${s.found} trouvés sur ${s.rows.length}',
            style: const TextStyle(color: Colors.white54, fontSize: 12)),
        onTap: () => setState(() => s.expanded = !s.expanded),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            PopupMenuButton<bool>(
              tooltip: 'Où ranger ces titres',
              color: const Color(0xFF2A2A2A),
              onSelected: (likes) => setState(() => s.source.isLikes = likes),
              itemBuilder: (_) => const [
                PopupMenuItem(
                    value: false,
                    child: Text('Dans une playlist',
                        style: TextStyle(color: Colors.white))),
                PopupMenuItem(
                    value: true,
                    child: Text('Dans mes titres likés',
                        style: TextStyle(color: Colors.white))),
              ],
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(s.source.isLikes ? Icons.favorite : Icons.queue_music,
                      color: _green, size: 18),
                  const SizedBox(width: 6),
                  Text(s.source.isLikes ? 'Titres likés' : 'Playlist',
                      style: const TextStyle(color: _green, fontSize: 13)),
                ]),
              ),
            ),
            Icon(s.expanded ? Icons.expand_less : Icons.expand_more,
                color: Colors.white38),
          ],
        ),
      );

  Widget _buildRow((Map<String, String>, Track?) row) {
    final (wanted, match) = row;
    final artist = wanted['artist'] ?? '';
    final album = wanted['album'] ?? '';
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.only(left: 24, right: 16),
      leading: Icon(match != null ? Icons.check_circle : Icons.help_outline,
          color: match != null ? _green : Colors.orange, size: 20),
      title: Text(wanted['title'] ?? '',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: Colors.white)),
      subtitle: Text(
          match == null
              ? [artist, album].where((s) => s.isNotEmpty).join(' • ')
              : '→ ${match.title} (${match.artist})',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: Colors.white54, fontSize: 12)),
    );
  }
}
