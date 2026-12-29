import 'package:flutter/material.dart';

import '../../services/admin_service.dart';
import 'admin_widgets.dart';

/// Annonce affichee en haut de l'accueil de tout le monde.
class AdminAnnouncementCard extends StatefulWidget {
  const AdminAnnouncementCard(
      {super.key, required this.service, required this.current});

  final AdminService service;
  final Announcement? current;

  @override
  State<AdminAnnouncementCard> createState() => _AdminAnnouncementCardState();
}

class _AdminAnnouncementCardState extends State<AdminAnnouncementCard> {
  final _text = TextEditingController();
  late Announcement? _current = widget.current;
  bool _busy = false;
  String? _error;

  @override
  void didUpdateWidget(AdminAnnouncementCard old) {
    super.didUpdateWidget(old);
    if (old.current != widget.current) _current = widget.current;
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _run(Future<Announcement?> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final current = await action();
      if (!mounted) return;
      _text.clear();
      setState(() => _current = current);
    } on AdminException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final current = _current;
    return AdminCard(
      title: 'Annonce à tout le monde',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (current != null)
            Row(children: [
              const Icon(Icons.campaign, color: adminGreen),
              const SizedBox(width: 12),
              Expanded(
                  child: Text(current.text,
                      style: const TextStyle(color: Colors.white))),
              TextButton(
                onPressed: _busy
                    ? null
                    : () => _run(() async {
                          await widget.service.removeAnnouncement();
                          return null;
                        }),
                child: const Text('Retirer',
                    style: TextStyle(color: Colors.redAccent)),
              ),
            ]),
          TextField(
            controller: _text,
            maxLength: 500,
            minLines: 1,
            maxLines: 4,
            style: const TextStyle(color: Colors.white),
            decoration: InputDecoration(
              hintText: current == null
                  ? "Message affiché en haut de l'accueil"
                  : "Remplacer l'annonce",
              hintStyle: const TextStyle(color: Colors.white38),
              errorText: _error,
              counterText: '',
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: _busy || _text.text.trim().isEmpty
                  ? null
                  : () => _run(() =>
                      widget.service.publishAnnouncement(_text.text.trim())),
              child: Text(_busy ? 'Un instant…' : 'Publier'),
            ),
          ),
        ],
      ),
    );
  }
}
