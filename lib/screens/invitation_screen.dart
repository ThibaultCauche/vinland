import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/app_state.dart';
import '../services/invitation_service.dart';
import 'streaming_import_screen.dart';

const _green = Color(0xFF1DB954);

/// Creation de son compte (ou nouveau mot de passe) a partir d'un lien d'invitation : coller le lien
/// (sauf si l'app a ete ouverte par lui), choisir nom et mot de passe, puis
/// proposer de recuperer sa musique d'une autre plateforme.
class InvitationScreen extends StatefulWidget {
  const InvitationScreen({super.key, this.code, this.service});

  final String? code;
  final InvitationService? service;

  static Route<void> route({String? code}) =>
      MaterialPageRoute(builder: (_) => InvitationScreen(code: code));

  @override
  State<InvitationScreen> createState() => _InvitationScreenState();
}

class _InvitationScreenState extends State<InvitationScreen> {
  late final _service = widget.service ?? InvitationService();
  final _link = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();

  String? _code;
  String? _invitedBy;

  /// Compte dont on choisit le nouveau mot de passe ; null pour un compte a
  /// creer.
  String? _resetFor;
  bool _busy = false;
  bool _done = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final code = widget.code;
    if (code != null) _check(code);
  }

  @override
  void dispose() {
    _link.dispose();
    _username.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on InvitationException catch (e) {
      _error = e.message;
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _check(String code) => _run(() async {
        final info = await _service.info(code);
        _code = code;
        _invitedBy = info.invitedBy;
        _resetFor = info.resetFor;
      });

  void _submitLink() {
    final code = parseInvitationCode(_link.text);
    if (code == null) {
      setState(() => _error =
          "Ce n'est pas un lien Vinland. Colle le lien reçu en entier.");
      return;
    }
    _check(code);
  }

  void _submitAccount() {
    if (_password.text != _confirm.text) {
      setState(() => _error = 'Les deux mots de passe sont différents.');
      return;
    }
    if (_password.text.length < 8) {
      setState(
          () => _error = 'Mot de passe trop court : 8 caractères minimum.');
      return;
    }
    final state = context.read<AppState>();
    _run(() async {
      final account = await _service.accept(
        code: _code!,
        username: _resetFor ?? _username.text.trim(),
        password: _password.text,
      );
      final connected = await state.configureNavidrome(
          account.serverUrl, account.username, _password.text);
      if (!connected) {
        // Le compte existe : surtout ne pas laisser croire a un echec, le
        // lien ne marcherait plus.
        throw InvitationException(
            '${_resetFor == null ? 'Ton compte « ${account.username} » est créé' : 'Ton mot de passe est changé'}, mais la connexion a '
            "échoué. Reviens à l'écran précédent et connecte-toi avec "
            "l'adresse ${account.serverUrl}");
      }
      _done = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF121212),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        iconTheme: const IconThemeData(color: Colors.white),
        automaticallyImplyLeading: !_done,
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: _done
                    ? _doneStep()
                    : _code == null
                        ? _linkStep()
                        : _accountStep(),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _linkStep() => [
        _title('Ton lien'),
        _text('Colle le lien que tu as reçu, pour créer ton compte ou choisir '
            'un nouveau mot de passe.'),
        _field(_link, 'Lien reçu', Icons.link,
            onSubmitted: (_) => _submitLink()),
        ..._errorText(),
        const SizedBox(height: 24),
        _button('Continuer', _submitLink),
      ];

  List<Widget> _accountStep() => [
        _title(_resetFor == null ? 'Crée ton compte' : 'Nouveau mot de passe'),
        _text(_resetFor == null
            ? "$_invitedBy t'invite à écouter sa musique sur Vinland."
            : 'Pour ton compte « $_resetFor ».'),
        AutofillGroup(
          child: Column(children: [
            if (_resetFor == null) ...[
              _field(_username, "Nom d'utilisateur", Icons.person,
                  autofill: AutofillHints.newUsername),
              const SizedBox(height: 12),
            ],
            _field(_password, 'Mot de passe (8 caractères minimum)', Icons.lock,
                obscure: true, autofill: AutofillHints.newPassword),
            const SizedBox(height: 12),
            _field(_confirm, 'Confirme le mot de passe', Icons.lock,
                obscure: true,
                autofill: AutofillHints.newPassword,
                onSubmitted: (_) => _submitAccount()),
          ]),
        ),
        ..._errorText(),
        const SizedBox(height: 24),
        _button(_resetFor == null ? 'Créer mon compte' : 'Enregistrer',
            _submitAccount),
      ];

  List<Widget> _doneStep() => [
        const Icon(Icons.check_circle, color: _green, size: 64),
        const SizedBox(height: 16),
        _title(_resetFor == null ? 'Ton compte est prêt' : 'C\'est changé'),
        if (_resetFor != null) ...[
          _text('Tu es connecté. Utilise ce mot de passe sur tes autres '
              'appareils.'),
          _button('Continuer', () => Navigator.of(context).pop()),
        ] else ...[
          _text('Tu viens de Spotify, Deezer ou YouTube Music ? Vinland peut '
              'reprendre tes playlists et tes titres likés.'),
          _button('Récupérer ma musique', () {
            Navigator.of(context).pushReplacement(MaterialPageRoute(
                builder: (_) => const StreamingImportScreen()));
          }),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Plus tard', style: TextStyle(color: _green)),
          ),
        ],
      ];

  Widget _title(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(text,
            textAlign: TextAlign.center,
            style: const TextStyle(
                color: Colors.white,
                fontSize: 26,
                fontWeight: FontWeight.bold)),
      );

  Widget _text(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 24),
        child: Text(text,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70, fontSize: 14)),
      );

  List<Widget> _errorText() => [
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(_error!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.redAccent, fontSize: 13)),
          ),
      ];

  Widget _field(TextEditingController controller, String hint, IconData icon,
      {bool obscure = false,
      String? autofill,
      ValueChanged<String>? onSubmitted}) {
    return TextField(
      controller: controller,
      obscureText: obscure,
      autocorrect: false,
      enableSuggestions: false,
      autofillHints: autofill == null ? null : [autofill],
      onSubmitted: _busy ? null : onSubmitted,
      style: const TextStyle(color: Colors.white, fontSize: 14),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: const TextStyle(color: Colors.white38),
        prefixIcon: Icon(icon, color: Colors.white54),
        filled: true,
        fillColor: const Color(0xFF1E1E1E),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }

  Widget _button(String label, VoidCallback onPressed) => ElevatedButton(
        onPressed: _busy ? null : onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: _green,
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(vertical: 16),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
        child: _busy
            ? const SizedBox(
                height: 20,
                width: 20,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: Colors.white))
            : Text(label, style: const TextStyle(fontSize: 16)),
      );
}
