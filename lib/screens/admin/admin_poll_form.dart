import 'package:flutter/material.dart';

import '../../services/admin_service.dart';
import '../../widgets/app_background.dart';
import 'admin_widgets.dart';

/// Creation d'un sondage. Se ferme avec `true` une fois publie.
class AdminPollForm extends StatefulWidget {
  const AdminPollForm({super.key, required this.service});

  final AdminService service;

  @override
  State<AdminPollForm> createState() => _AdminPollFormState();
}

class _AdminPollFormState extends State<AdminPollForm> {
  // Memes limites que services/download-worker/polls.py.
  static const _maxOptions = 10;

  final _question = TextEditingController();
  final _options = [TextEditingController(), TextEditingController()];
  bool _textOnly = false;
  bool _multiple = false;
  bool _allowText = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _question.dispose();
    for (final o in _options) {
      o.dispose();
    }
    super.dispose();
  }

  Future<void> _publish() async {
    final question = _question.text.trim();
    final options = _textOnly
        ? const <String>[]
        : [
            for (final o in _options)
              if (o.text.trim().isNotEmpty) o.text.trim(),
          ];
    final problem = question.isEmpty
        ? 'Écris la question.'
        : !_textOnly && options.length < 2
            ? 'Écris au moins deux réponses.'
            : {for (final o in options) o.toLowerCase()}.length !=
                    options.length
                ? 'Deux réponses sont identiques.'
                : null;
    setState(() {
      _error = problem;
      _busy = problem == null;
    });
    if (problem != null) return;
    try {
      await widget.service.createPoll(
        question: question,
        options: options,
        multiple: !_textOnly && _multiple,
        allowText: _textOnly || _allowText,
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

  Widget _field(TextEditingController controller, String label, int max,
          {Widget? suffix}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          controller: controller,
          maxLength: max,
          minLines: 1,
          maxLines: 3,
          textCapitalization: TextCapitalization.sentences,
          style: const TextStyle(color: Colors.white),
          decoration: InputDecoration(
              labelText: label, counterText: '', suffixIcon: suffix),
        ),
      );

  Widget _switch(String label, bool value, ValueChanged<bool> onChanged) =>
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(label, style: const TextStyle(color: Colors.white)),
        activeTrackColor: adminGreen,
        value: value,
        onChanged: (v) => setState(() => onChanged(v)),
      );

  @override
  Widget build(BuildContext context) => PlatformBackground(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            elevation: 0,
            iconTheme: const IconThemeData(color: Colors.white),
            title: const Text('Nouveau sondage',
                style: TextStyle(
                    color: Colors.white, fontWeight: FontWeight.bold)),
          ),
          body: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(
                    16, 16, 16, MediaQuery.of(context).padding.bottom + 24),
                child: AdminCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _field(_question, 'Question', 200),
                      SegmentedButton<bool>(
                        segments: const [
                          ButtonSegment(value: false, label: Text('Choix')),
                          ButtonSegment(
                              value: true, label: Text('Texte libre')),
                        ],
                        selected: {_textOnly},
                        showSelectedIcon: false,
                        style: SegmentedButton.styleFrom(
                          foregroundColor: Colors.white,
                          selectedBackgroundColor: adminGreen,
                          selectedForegroundColor: Colors.black,
                        ),
                        onSelectionChanged: (s) =>
                            setState(() => _textOnly = s.first),
                      ),
                      const SizedBox(height: 16),
                      if (_textOnly)
                        const Text('Chacun écrit sa réponse.',
                            style: TextStyle(color: Colors.white70))
                      else ...[
                        for (final (i, option) in _options.indexed)
                          _field(
                            option,
                            'Réponse ${i + 1}',
                            100,
                            suffix: _options.length > 2
                                ? IconButton(
                                    tooltip: 'Retirer la réponse ${i + 1}',
                                    icon: const Icon(Icons.close, size: 18),
                                    onPressed: () => setState(
                                        () => _options.removeAt(i).dispose()),
                                  )
                                : null,
                          ),
                        if (_options.length < _maxOptions)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                              onPressed: () => setState(
                                  () => _options.add(TextEditingController())),
                              icon: const Icon(Icons.add, size: 18),
                              label: const Text('Ajouter une réponse'),
                            ),
                          ),
                        _switch('Plusieurs réponses possibles', _multiple,
                            (v) => _multiple = v),
                        _switch("Permettre d'écrire une autre réponse",
                            _allowText, (v) => _allowText = v),
                      ],
                      if (_error != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Text(_error!,
                              style: const TextStyle(color: Colors.redAccent)),
                        ),
                      const SizedBox(height: 16),
                      FilledButton(
                        style: FilledButton.styleFrom(
                            backgroundColor: adminGreen,
                            foregroundColor: Colors.black),
                        onPressed: _busy ? null : _publish,
                        child: Text(_busy ? 'Un instant…' : 'Publier'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}
