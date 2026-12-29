import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/admin_service.dart';

/// Message de l'admin du serveur, en haut de l'accueil jusqu'a ce que la
/// personne le ferme.
class AnnouncementBanner extends StatefulWidget {
  const AnnouncementBanner({super.key, this.service});

  final AdminService? service;

  @override
  State<AnnouncementBanner> createState() => _AnnouncementBannerState();
}

class _AnnouncementBannerState extends State<AnnouncementBanner> {
  static const _dismissedKey = 'announcement_dismissed';

  late final _service = widget.service ?? AdminService();
  late final AppLifecycleListener _lifecycle =
      AppLifecycleListener(onResume: _load);
  Announcement? _announcement;

  @override
  void initState() {
    super.initState();
    _lifecycle;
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
      final current = await _service.announcement();
      final prefs = await SharedPreferences.getInstance();
      final dismissed = prefs.getString(_dismissedKey) == current?.id;
      if (mounted) setState(() => _announcement = dismissed ? null : current);
    } on AdminException {
      // Serveur injoignable : SyncStatusBanner le dit deja.
    }
  }

  Future<void> _dismiss() async {
    final id = _announcement!.id;
    setState(() => _announcement = null);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_dismissedKey, id);
  }

  @override
  Widget build(BuildContext context) {
    final announcement = _announcement;
    if (announcement == null) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
      decoration: BoxDecoration(
        color: const Color(0xFF1DB954).withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          const Icon(Icons.campaign, color: Color(0xFF1DB954), size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(announcement.text,
                  style: const TextStyle(color: Colors.white, fontSize: 14)),
            ),
          ),
          IconButton(
            tooltip: 'Fermer',
            onPressed: _dismiss,
            icon: const Icon(Icons.close, color: Colors.white54, size: 20),
          ),
        ],
      ),
    );
  }
}
