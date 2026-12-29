import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../services/admin_service.dart';
import '../../widgets/app_background.dart';
import '../invite_people_screen.dart';
import 'admin_widgets.dart';

/// Un compte : son activite, ce qu'il ecoute, et les actions de l'admin.
/// Se ferme avec `true` quand le compte a ete supprime.
class AdminUserScreen extends StatefulWidget {
  const AdminUserScreen({super.key, required this.service, required this.user});

  final AdminService service;
  final AdminUser user;

  @override
  State<AdminUserScreen> createState() => _AdminUserScreenState();
}

class _AdminUserScreenState extends State<AdminUserScreen> {
  int _days = 30;

  AdminUser get _user => widget.user;

  Future<void> _delete() async {
    final done = await showDialog<bool>(
      context: context,
      builder: (_) => _DeleteDialog(service: widget.service, user: _user),
    );
    if (done != true || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Compte ${_user.username} supprimé')));
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    return PlatformBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          iconTheme: const IconThemeData(color: Colors.white),
          title: Text(_user.username,
              style: const TextStyle(
                  color: Colors.white, fontWeight: FontWeight.bold)),
        ),
        body: AdminLoader<AdminUserActivity>(
          load: () => widget.service.userActivity(_user.id, _days),
          builder: (context, data, reload) => [
            AdminPeriodChips(
              days: _days,
              onChanged: (days) {
                setState(() => _days = days);
                reload();
              },
            ),
            AdminStatGrid(children: [
              AdminStat(label: 'Écoutes', value: formatCount(data.plays)),
              AdminStat(
                  label: "Temps d'écoute",
                  value: formatListened(data.listened)),
              AdminStat(
                  label: 'Titres demandés', value: formatCount(data.downloads)),
              AdminStat(
                  label: 'Dernière connexion',
                  value: formatAgo(_user.lastAccessAt, now)),
            ]),
            AdminDaysCard(days: data.perDay),
            if (data.topTracks.isNotEmpty)
              AdminCard(
                  title: 'Titres les plus écoutés',
                  child: AdminRanking(items: data.topTracks)),
            if (data.topArtists.isNotEmpty)
              AdminCard(
                  title: 'Artistes les plus écoutés',
                  child: AdminRanking(items: data.topArtists)),
          ],
          footer: _buildAccount(),
        ),
      ),
    );
  }

  Widget _buildAccount() => AdminCard(
        title: 'Compte',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_user.createdAt != null)
              Text(
                  'Créé le ${DateFormat('dd/MM/yyyy').format(_user.createdAt!)}',
                  style: const TextStyle(color: Colors.white70)),
            if (_user.isAdmin)
              const Text('Un compte administrateur se gère dans Navidrome.',
                  style: TextStyle(color: Colors.white70))
            else ...[
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.key, color: Colors.white70),
                title: const Text('Mot de passe oublié',
                    style: TextStyle(color: Colors.white)),
                subtitle: const Text('Un lien pour en choisir un nouveau',
                    style: TextStyle(color: Colors.white54)),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) =>
                          InvitePeopleScreen(resetFor: _user.username)),
                ),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading:
                    const Icon(Icons.delete_outline, color: Colors.redAccent),
                title: const Text('Supprimer le compte',
                    style: TextStyle(color: Colors.redAccent)),
                onTap: _delete,
              ),
            ],
          ],
        ),
      );
}

/// Suppression, confirmee en retapant le nom du compte.
class _DeleteDialog extends StatefulWidget {
  const _DeleteDialog({required this.service, required this.user});

  final AdminService service;
  final AdminUser user;

  @override
  State<_DeleteDialog> createState() => _DeleteDialogState();
}

class _DeleteDialogState extends State<_DeleteDialog> {
  final _text = TextEditingController();
  bool _busy = false;
  String? _error;

  String get _name => widget.user.username;
  bool get _ready => _text.text.trim().toLowerCase() == _name.toLowerCase();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.service.deleteUser(widget.user.id);
      if (mounted) Navigator.pop(context, true);
    } on AdminException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        backgroundColor: const Color(0xFF1E1E1E),
        title: Text('Supprimer $_name ?',
            style: const TextStyle(color: Colors.white)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Ses playlists, ses likes et son historique seront effacés du '
                'serveur pour toujours. La musique, elle, reste. Tape '
                '« $_name » pour confirmer.',
                style: const TextStyle(color: Colors.white70),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _text,
                autofocus: true,
                autocorrect: false,
                enableSuggestions: false,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  labelText: 'Nom du compte',
                  errorText: _error,
                  errorMaxLines: 3,
                ),
                onChanged: (_) => setState(() {}),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child:
                const Text('Annuler', style: TextStyle(color: Colors.white54)),
          ),
          TextButton(
            onPressed: _busy || !_ready ? null : _confirm,
            style: TextButton.styleFrom(foregroundColor: Colors.redAccent),
            child: Text(_busy ? 'Un instant…' : 'Supprimer'),
          ),
        ],
      );
}
