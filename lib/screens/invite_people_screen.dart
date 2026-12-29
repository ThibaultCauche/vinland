import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../providers/app_state.dart';
import '../services/invitation_service.dart';
import '../widgets/app_background.dart';
import '../widgets/app_bar_safe_area.dart';
import '../widgets/bottom_bar_reserve.dart';

const _green = Color(0xFF1DB954);

/// Admin du serveur : creer un lien d'invitation ou de nouveau mot de passe,
/// l'envoyer, et annuler ceux qui n'ont pas encore servi.
class InvitePeopleScreen extends StatefulWidget {
  const InvitePeopleScreen({super.key, this.service, this.resetFor});

  /// Cree tout de suite un lien de nouveau mot de passe pour ce compte.
  final String? resetFor;

  final InvitationService? service;

  @override
  State<InvitePeopleScreen> createState() => _InvitePeopleScreenState();
}

class _InvitePeopleScreenState extends State<InvitePeopleScreen> {
  late final _service = widget.service ?? InvitationService();
  final _label = TextEditingController();
  List<PendingInvitation> _pending = const [];
  String? _link;

  /// Compte du lien affiche, si c'est un lien de nouveau mot de passe.
  String? _linkResetFor;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final resetFor = widget.resetFor;
    if (resetFor == null) {
      _run(() async {});
    } else {
      _createReset(context.read<AppState>().serverUrl, resetFor);
    }
  }

  @override
  void dispose() {
    _label.dispose();
    super.dispose();
  }

  /// Lance [action] puis relit les invitations en attente.
  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      _pending = await _service.pending();
    } on InvitationException catch (e) {
      _error = e.message;
    }
    if (mounted) setState(() => _busy = false);
  }

  void _create() {
    final serverUrl = context.read<AppState>().serverUrl;
    if (serverUrl == null) return;
    _run(() async {
      _link = await _service.create(
          serverUrl: serverUrl, label: _label.text.trim());
      _linkResetFor = null;
      _label.clear();
    });
  }

  /// Mot de passe oublie : choisir le compte, puis envoyer le lien.
  Future<void> _resetPassword() async {
    final serverUrl = context.read<AppState>().serverUrl;
    if (serverUrl == null) return;
    var accounts = const <String>[];
    await _run(() async => accounts = await _service.accounts());
    if (!mounted || _error != null) return;
    if (accounts.isEmpty) {
      setState(() => _error = "Il n'y a pas encore d'autre compte.");
      return;
    }
    final username = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        backgroundColor: const Color(0xFF1E1E1E),
        title: const Text('Pour quel compte ?',
            style: TextStyle(color: Colors.white)),
        children: [
          for (final name in accounts)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, name),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(name, style: const TextStyle(color: Colors.white)),
              ),
            ),
        ],
      ),
    );
    if (username != null) await _createReset(serverUrl, username);
  }

  Future<void> _createReset(String? serverUrl, String username) async {
    if (serverUrl == null) return;
    await _run(() async {
      _link = await _service.createPasswordReset(
          serverUrl: serverUrl, username: username);
      _linkResetFor = username;
    });
  }

  Future<void> _copy() async {
    final messenger = ScaffoldMessenger.of(context);
    await Clipboard.setData(ClipboardData(text: _link!));
    messenger.showSnackBar(const SnackBar(content: Text('Lien copié')));
  }

  void _share() => SharePlus.instance.share(ShareParams(
      text: _linkResetFor == null
          ? 'Rejoins-moi sur Vinland pour écouter ma musique. Ce lien est '
              'personnel et marche une seule fois :\n$_link'
          : 'Voici ton lien pour choisir un nouveau mot de passe Vinland. Il '
              'marche une seule fois :\n$_link'));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        flexibleSpace: const AppBarBlurBackground(),
        title: const Text('Inviter quelqu\'un',
            style: TextStyle(color: Colors.white)),
        iconTheme: const IconThemeData(color: Colors.white),
      ),
      body: PlatformBackground(
        child: ListView(
          padding: EdgeInsets.fromLTRB(16, appBarSafeTopPadding(context) + 16,
              16, bottomBarReserve(context) + 16),
          children: [
            const Text(
              'Crée un lien et envoie-le. La personne choisira elle-même son '
              'nom et son mot de passe. Le lien marche une seule fois, '
              'pendant 7 jours.',
              style: TextStyle(color: Colors.white70, fontSize: 14),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _label,
              maxLength: 60,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                hintText: 'Pour qui ? (facultatif, visible par toi seul)',
                hintStyle: const TextStyle(color: Colors.white38),
                counterText: '',
                filled: true,
                fillColor: const Color(0xFF1E1E1E),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: _busy ? null : _create,
              style: ElevatedButton.styleFrom(
                backgroundColor: _green,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
              ),
              child: Text(_busy ? 'Un instant…' : 'Créer un lien'),
            ),
            TextButton(
              onPressed: _busy ? null : _resetPassword,
              child: const Text('Quelqu\'un a oublié son mot de passe',
                  style: TextStyle(color: _green)),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(_error!,
                    style: const TextStyle(color: Colors.redAccent)),
              ),
            if (_link != null) _buildLink(),
            if (_pending.isNotEmpty) ...[
              const SizedBox(height: 32),
              const Text('En attente',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w600)),
              for (final i in _pending)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                      i.username != null
                          ? 'Mot de passe de ${i.username}'
                          : i.label.isEmpty
                              ? 'Invitation'
                              : i.label,
                      style: const TextStyle(color: Colors.white)),
                  subtitle: Text(
                      "Valable jusqu'au "
                      '${DateFormat('dd/MM').format(i.expiresAt)}',
                      style: const TextStyle(color: Colors.white54)),
                  trailing: TextButton(
                    onPressed:
                        _busy ? null : () => _run(() => _service.revoke(i.id)),
                    child: const Text('Annuler',
                        style: TextStyle(color: Colors.redAccent)),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildLink() => Container(
        margin: const EdgeInsets.only(top: 20),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: const Color(0xFF1E1E1E),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: _green.withValues(alpha: 0.4)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
                _linkResetFor == null
                    ? 'Invitation'
                    : 'Nouveau mot de passe pour $_linkResetFor',
                style: const TextStyle(
                    color: Colors.white, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            SelectableText(_link!,
                style: const TextStyle(color: Colors.white, fontSize: 13)),
            const SizedBox(height: 8),
            const Text(
              'Envoie-le maintenant : il ne sera plus affiché ensuite.',
              style: TextStyle(color: Colors.white54, fontSize: 12),
            ),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _copy,
                  icon: const Icon(Icons.copy, size: 18),
                  label: const Text('Copier'),
                  style:
                      OutlinedButton.styleFrom(foregroundColor: Colors.white),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _share,
                  icon: const Icon(Icons.share, size: 18),
                  label: const Text('Envoyer'),
                  style: OutlinedButton.styleFrom(foregroundColor: _green),
                ),
              ),
            ]),
          ],
        ),
      );
}
