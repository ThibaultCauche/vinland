import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/cleartext_policy.dart';
import '../providers/app_state.dart';
import 'invitation_screen.dart';
import 'party/party_join_screen.dart';

/// Ecran de connexion : se connecter a Vinland EST se connecter a Navidrome.
/// Il n'y a plus de compte Vinland separe. Une personne invitee cree le sien
/// depuis son lien d'invitation (voir InvitationScreen).
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _urlController = TextEditingController();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _isLoading = false;
  String? _error;

  @override
  void dispose() {
    _urlController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF121212),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(Icons.music_note,
                    color: Color(0xFF1DB954), size: 64),
                const SizedBox(height: 24),
                const Text(
                  'Vinland',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 32,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Connecte-toi avec ton compte Navidrome',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white54, fontSize: 14),
                ),
                const SizedBox(height: 48),
                _buildTextField(
                  controller: _urlController,
                  hint: 'URL du serveur (ex: https://...ts.net)',
                  icon: Icons.dns,
                  keyboardType: TextInputType.url,
                ),
                const SizedBox(height: 12),
                _buildTextField(
                  controller: _usernameController,
                  hint: 'Utilisateur Navidrome',
                  icon: Icons.person,
                ),
                const SizedBox(height: 12),
                _buildTextField(
                  controller: _passwordController,
                  hint: 'Mot de passe',
                  icon: Icons.lock,
                  obscureText: true,
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _error!,
                    textAlign: TextAlign.center,
                    style:
                        const TextStyle(color: Colors.redAccent, fontSize: 13),
                  ),
                ],
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: _isLoading ? null : _login,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF1DB954),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8)),
                    ),
                    child: _isLoading
                        ? const SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Text('Se connecter',
                            style: TextStyle(fontSize: 16)),
                  ),
                ),
                const SizedBox(height: 16),
                OutlinedButton.icon(
                  onPressed: () =>
                      Navigator.of(context).push(InvitationScreen.route()),
                  icon: const Icon(Icons.person_add, size: 18),
                  label: const Text("J'ai reçu un lien"),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white24),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  "Pas encore de compte, ou mot de passe oublié ? Demande un lien à la "
                  'personne qui gère le serveur.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white38, fontSize: 12),
                ),
                const SizedBox(height: 8),
                // Un invite de soiree n'a pas besoin de compte : il scanne
                // le QR de l'hote (voir PartyJoinScreen).
                TextButton.icon(
                  onPressed: () =>
                      Navigator.of(context).push(PartyJoinScreen.route()),
                  icon: const Icon(Icons.nightlife, size: 18),
                  label: const Text('Rejoindre une soirée sans compte'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTextField({
    required TextEditingController controller,
    required String hint,
    required IconData icon,
    bool obscureText = false,
    TextInputType? keyboardType,
  }) {
    return TextField(
      controller: controller,
      obscureText: obscureText,
      keyboardType: keyboardType,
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
        contentPadding: const EdgeInsets.symmetric(vertical: 14),
      ),
    );
  }

  Future<void> _login() async {
    if (_urlController.text.trim().isEmpty ||
        _usernameController.text.trim().isEmpty ||
        _passwordController.text.isEmpty) {
      setState(() => _error = 'Veuillez remplir tous les champs');
      return;
    }

    if (!isCleartextAllowed(_urlController.text)) {
      setState(() => _error =
          'Adresse non sécurisée : utilisez https://, ou http:// seulement '
              'avec une adresse Tailscale (100.x.x.x) ou du réseau local');
      return;
    }

    setState(() {
      _isLoading = true;
      _error = null;
    });

    final state = context.read<AppState>();
    final success = await state.configureNavidrome(
      _urlController.text.trim(),
      _usernameController.text.trim(),
      _passwordController.text,
    );

    if (mounted) {
      setState(() => _isLoading = false);
      if (!success) {
        setState(() => _error =
            "Connexion impossible : vérifiez l'URL et les identifiants");
      }
    }
  }
}
