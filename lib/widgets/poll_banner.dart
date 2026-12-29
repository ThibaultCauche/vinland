import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/admin_service.dart';

const _green = Color(0xFF1DB954);

/// Sondage de l'admin, en haut de l'accueil jusqu'a ce que la personne
/// reponde ou le ferme. Un seul a la fois, du plus ancien au plus recent.
class PollBanner extends StatefulWidget {
  const PollBanner({super.key, this.service});

  final AdminService? service;

  @override
  State<PollBanner> createState() => _PollBannerState();
}

class _PollBannerState extends State<PollBanner> {
  static const _dismissedKey = 'polls_dismissed';

  late final _service = widget.service ?? AdminService();
  late final AppLifecycleListener _lifecycle;
  Poll? _poll;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _load);
    _load();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!_service.isConfigured) return;
    try {
      final pending = await _service.pendingPolls();
      final prefs = await SharedPreferences.getInstance();
      final dismissed = prefs.getStringList(_dismissedKey) ?? const [];
      if (!mounted) return;
      setState(() =>
          _poll = pending.where((p) => !dismissed.contains(p.id)).firstOrNull);
    } on AdminException {
      // Serveur injoignable ou pas encore a jour : rien a proposer.
    }
  }

  Future<void> _dismiss() async {
    final id = _poll!.id;
    setState(() => _poll = null);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
        _dismissedKey, [...?prefs.getStringList(_dismissedKey), id]);
    await _load();
  }

  Future<void> _open() async {
    final messenger = ScaffoldMessenger.of(context);
    final sent = await showDialog<bool>(
      context: context,
      builder: (_) => PollDialog(poll: _poll!, service: _service),
    );
    if (sent ?? false) {
      if (mounted) setState(() => _poll = null);
      messenger.showSnackBar(
          const SnackBar(content: Text('Merci, ta réponse est envoyée')));
    }
    // Aussi apres un refus : le sondage a pu se terminer entre-temps.
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final poll = _poll;
    if (poll == null) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
      decoration: BoxDecoration(
        color: _green.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(children: [
        const Icon(Icons.poll, color: _green, size: 22),
        const SizedBox(width: 12),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(poll.question,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 14)),
          ),
        ),
        TextButton(
          onPressed: _open,
          child: const Text('Répondre', style: TextStyle(color: _green)),
        ),
        IconButton(
          tooltip: 'Ne pas répondre',
          onPressed: _dismiss,
          icon: const Icon(Icons.close, color: Colors.white54, size: 20),
        ),
      ]),
    );
  }
}

/// Reponse a un sondage. Se ferme avec `true` une fois envoyee.
class PollDialog extends StatefulWidget {
  const PollDialog({super.key, required this.poll, required this.service});

  final Poll poll;
  final AdminService service;

  @override
  State<PollDialog> createState() => _PollDialogState();
}

class _PollDialogState extends State<PollDialog> {
  /// « Autre reponse » d'un sondage a choix unique.
  static const _other = -1;

  final _text = TextEditingController();
  final _choices = <int>{};
  bool _busy = false;
  String? _error;

  Poll get _poll => widget.poll;
  bool get _single => _poll.options.isNotEmpty && !_poll.multiple;

  /// A choix unique, le champ n'apparait qu'avec « Autre réponse ».
  bool get _showsText =>
      _poll.allowText && (!_single || _choices.contains(_other));

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.service.answerPoll(
        _poll.id,
        choices: [..._choices.where((c) => c != _other)],
        text: _showsText ? _text.text.trim() : '',
      );
      if (mounted) Navigator.of(context).pop(true);
    } on AdminException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final ready = _choices.any((c) => c != _other) ||
        (_showsText && _text.text.trim().isNotEmpty);
    return AlertDialog(
      title: Text(_poll.question),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_single)
                RadioGroup<int>(
                  groupValue: _choices.firstOrNull,
                  onChanged: (v) => setState(() => _choices
                    ..clear()
                    ..add(v!)),
                  child: Column(children: [
                    for (final (i, option) in _poll.options.indexed)
                      RadioListTile<int>(
                          contentPadding: EdgeInsets.zero,
                          activeColor: _green,
                          value: i,
                          title: Text(option)),
                    if (_poll.allowText)
                      const RadioListTile<int>(
                          contentPadding: EdgeInsets.zero,
                          activeColor: _green,
                          value: _other,
                          title: Text('Autre réponse')),
                  ]),
                )
              else
                for (final (i, option) in _poll.options.indexed)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    activeColor: _green,
                    value: _choices.contains(i),
                    title: Text(option),
                    onChanged: (on) => setState(
                        () => on! ? _choices.add(i) : _choices.remove(i)),
                  ),
              if (_showsText)
                TextField(
                  controller: _text,
                  maxLength: 1000,
                  minLines: 1,
                  maxLines: 5,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(
                    hintText: _poll.options.isEmpty
                        ? 'Ta réponse'
                        : 'Ton autre réponse',
                    counterText: '',
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              const SizedBox(height: 12),
              const Text(
                "L'administrateur verra ta réponse avec ton nom.",
                style: TextStyle(color: Colors.white54, fontSize: 12),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(_error!,
                      style: const TextStyle(color: Colors.redAccent)),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Plus tard')),
        TextButton(
          onPressed: _busy || !ready ? null : _send,
          child: Text(_busy ? 'Un instant…' : 'Envoyer'),
        ),
      ],
    );
  }
}
