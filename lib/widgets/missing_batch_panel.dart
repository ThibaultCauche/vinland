import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/app_state.dart';
import '../services/missing_batch_service.dart';

const _green = Color(0xFF1DB954);

/// En haut des titres manquants : « Tout télécharger », puis l'avancement.
/// Le NAS fait le travail, donc l'app peut etre fermee entre-temps ; tant
/// que ce panneau est a l'ecran, les titres arrives sont ranges au fur et a
/// mesure.
class MissingBatchPanel extends StatefulWidget {
  const MissingBatchPanel({super.key, required this.onChanged, this.service});

  /// Dernier avancement connu (pour marquer les titres introuvables).
  final ValueChanged<MissingBatch> onChanged;
  final MissingBatchService? service;

  @override
  State<MissingBatchPanel> createState() => _MissingBatchPanelState();
}

class _MissingBatchPanelState extends State<MissingBatchPanel> {
  static const _pollInterval = Duration(seconds: 15);

  late final _service = widget.service ?? MissingBatchService();

  /// Dernier avancement recu, null avant la premiere reponse du NAS.
  MissingBatch? _last;
  MissingBatch get _batch => _last ?? const MissingBatch();
  Timer? _poll;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (_service.isConfigured) unawaited(_refresh());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  void _apply(MissingBatch batch) {
    final state = context.read<AppState>();
    final first = _last == null;
    // A l'ouverture, seulement s'il reste ici des titres que le NAS a finis.
    final arrived = first
        ? state.missingTracks.length - batch.remaining - batch.failed.length
        : batch.done - _batch.done;
    setState(() => _last = batch);
    widget.onChanged(batch);
    _poll?.cancel();
    if (batch.isRunning) _poll = Timer(_pollInterval, _refresh);
    if (arrived > 0 && batch.done > 0) {
      unawaited(state.collectDownloadedMissing(arrived));
    }
  }

  Future<void> _refresh() async {
    try {
      final batch = await _service.status();
      if (mounted) _apply(batch);
    } on MissingBatchException catch (e) {
      // Consultation de fond : on ne derange pas, on reessaie si besoin.
      debugPrint('[Serie] $e');
      if (mounted && _batch.isRunning) {
        _poll = Timer(_pollInterval * 2, _refresh);
      }
    }
  }

  Future<void> _run(Future<MissingBatch> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final batch = await action();
      if (mounted) _apply(batch);
    } on MissingBatchException catch (e) {
      _error = e.message;
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _start() async {
    final state = context.read<AppState>();
    if (!await confirmMissingBatch(context, state.missingTracks.length)) return;
    await _run(() => _service.start(state.missingTracks));
  }

  @override
  Widget build(BuildContext context) {
    if (!_service.isConfigured) return const SizedBox.shrink();
    final count = context.select<AppState, int>((s) => s.missingTracks.length);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_batch.isRunning)
            ..._progress()
          else if (count > 0)
            ElevatedButton.icon(
              onPressed: _busy ? null : _start,
              icon: const Icon(Icons.cloud_download),
              label: Text(_busy ? 'Un instant…' : 'Tout télécharger ($count)'),
              style: ElevatedButton.styleFrom(
                backgroundColor: _green,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.redAccent)),
            ),
        ],
      ),
    );
  }

  List<Widget> _progress() {
    final treated = _batch.total - _batch.remaining;
    return [
      Row(children: [
        Expanded(
          child: Text(
              'Le serveur télécharge : $treated sur ${_batch.total}'
              '${_batch.failed.isEmpty ? '' : ', '
                  '${_batch.failed.length} introuvable'
                  '${_batch.failed.length > 1 ? 's' : ''}'}',
              style: const TextStyle(color: Colors.white)),
        ),
        TextButton(
          onPressed: _busy
              ? null
              : () => _run(() async {
                    await _service.cancel();
                    return const MissingBatch();
                  }),
          child:
              const Text('Arrêter', style: TextStyle(color: Colors.redAccent)),
        ),
      ]),
      LinearProgressIndicator(
        value: _batch.total == 0 ? null : treated / _batch.total,
        color: _green,
        backgroundColor: Colors.white12,
      ),
      const SizedBox(height: 6),
      Text(
        switch (_batch.paused) {
          'disk_full' => 'En pause : le serveur n\'a presque plus de place.',
          'too_many_failures' =>
            'En pause : plusieurs échecs de suite. Le serveur réessaiera '
                'tout seul dans une demi-heure.',
          _ => 'Tu peux fermer l\'app, ça continue sans toi.',
        },
        style: const TextStyle(color: Colors.white54, fontSize: 12),
      ),
    ];
  }
}

/// Dit ce qui va se passer avant de lancer un long telechargement.
Future<bool> confirmMissingBatch(BuildContext context, int count) async {
  final s = count > 1 ? 's' : '';
  return await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: const Color(0xFF1E1E1E),
          title: Text('Télécharger $count titre$s ?',
              style: const TextStyle(color: Colors.white)),
          content: Text(
            'Le serveur les cherche un par un et les ajoute à ta '
            'bibliothèque : compte environ ${_duration(count)}. Tu peux '
            'fermer l\'app et écouter le reste pendant ce temps.',
            style: const TextStyle(color: Colors.white70),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Plus tard',
                  style: TextStyle(color: Colors.white54)),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Télécharger', style: TextStyle(color: _green)),
            ),
          ],
        ),
      ) ??
      false;
}

/// Une minute par titre : telechargement, rangement et scan.
String _duration(int count) {
  if (count < 60) return '$count minute${count > 1 ? 's' : ''}';
  final hours = (count / 60).round();
  if (hours < 48) return '$hours heure${hours > 1 ? 's' : ''}';
  return '${(hours / 24).round()} jours';
}
