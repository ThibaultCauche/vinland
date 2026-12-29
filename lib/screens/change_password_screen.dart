import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/app_state.dart';
import '../services/navidrome_service.dart';
import '../widgets/app_background.dart';
import '../widgets/app_bar_safe_area.dart';
import '../widgets/bottom_bar_reserve.dart';

const _green = Color(0xFF1DB954);

/// Changer soi-meme le mot de passe de son compte.
class ChangePasswordScreen extends StatefulWidget {
  const ChangePasswordScreen({super.key});

  @override
  State<ChangePasswordScreen> createState() => _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends State<ChangePasswordScreen> {
  final _current = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _current.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final error = _password.text.length < 8
        ? 'Mot de passe trop court : 8 caractères minimum.'
        : _password.text != _confirm.text
            ? 'Les deux mots de passe sont différents.'
            : null;
    setState(() {
      _error = error;
      _busy = error == null;
    });
    if (error != null) return;
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final result = await context
        .read<AppState>()
        .changePassword(_current.text, _password.text);
    if (!mounted) return;
    if (result == PasswordChange.done) {
      navigator.pop();
      messenger.showSnackBar(const SnackBar(
          content: Text('Mot de passe changé. Tes autres appareils te '
              'demanderont le nouveau.')));
      return;
    }
    setState(() {
      _busy = false;
      _error = switch (result) {
        PasswordChange.wrongCurrent => 'Ton mot de passe actuel est incorrect.',
        PasswordChange.refused => 'Le serveur a refusé ce changement.',
        _ => 'Le serveur ne répond pas. Réessaie dans un instant.',
      };
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        flexibleSpace: const AppBarBlurBackground(),
        title: const Text('Changer mon mot de passe',
            style: TextStyle(color: Colors.white)),
        iconTheme: const IconThemeData(color: Colors.white),
      ),
      body: PlatformBackground(
        child: ListView(
          padding: EdgeInsets.fromLTRB(16, appBarSafeTopPadding(context) + 16,
              16, bottomBarReserve(context) + 16),
          children: [
            AutofillGroup(
              child: Column(children: [
                _field(_current, 'Mot de passe actuel', AutofillHints.password),
                _field(_password, 'Nouveau (8 caractères minimum)',
                    AutofillHints.newPassword),
                _field(
                    _confirm, 'Confirme le nouveau', AutofillHints.newPassword),
              ]),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(_error!,
                    style: const TextStyle(color: Colors.redAccent)),
              ),
            ElevatedButton(
              onPressed: _busy ? null : _submit,
              style: ElevatedButton.styleFrom(
                backgroundColor: _green,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              child: Text(_busy ? 'Un instant…' : 'Changer'),
            ),
            const SizedBox(height: 16),
            const Text(
              'Mot de passe actuel oublié ? Demande un lien à la personne qui '
              'gère le serveur.',
              style: TextStyle(color: Colors.white54, fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }

  Widget _field(
          TextEditingController controller, String hint, String autofill) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          controller: controller,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          autofillHints: [autofill],
          style: const TextStyle(color: Colors.white),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: const TextStyle(color: Colors.white38),
            filled: true,
            fillColor: const Color(0xFF1E1E1E),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide.none,
            ),
          ),
        ),
      );
}
