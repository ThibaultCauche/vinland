import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/app_state.dart';
import '../services/play_reporter.dart';

/// Previent chaque personne, une fois par compte et par appareil, que
/// l'admin du serveur voit ce qu'elle ecoute. PlayReporter n'envoie rien
/// tant que ce message n'a pas ete lu.
class ListeningNoticeGate extends StatefulWidget {
  const ListeningNoticeGate({super.key, required this.child, this.enabled});

  final Widget child;

  /// Par defaut : l'app connait l'adresse du NAS.
  final bool? enabled;

  @override
  State<ListeningNoticeGate> createState() => _ListeningNoticeGateState();
}

class _ListeningNoticeGateState extends State<ListeningNoticeGate> {
  String? _checked;

  @override
  Widget build(BuildContext context) {
    // Le choix de partage avec les amis d'abord : un seul message a la fois.
    final user = context.select<AppState, String?>(
        (s) => s.isLoggedIn && !s.needsSharingConsent ? s.userName : null);
    if (user != null &&
        user != _checked &&
        (widget.enabled ?? PlayReporter.isConfigured)) {
      _checked = user;
      WidgetsBinding.instance.addPostFrameCallback((_) => _show(user));
    }
    return widget.child;
  }

  Future<void> _show(String user) async {
    if (await PlayReporter.isAcknowledged(user) || !mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => PopScope(
        canPop: false,
        child: AlertDialog(
          backgroundColor: const Color(0xFF1E1E1E),
          title: const Text("Ce que voit l'administrateur",
              style: TextStyle(color: Colors.white)),
          content: const SingleChildScrollView(
            child: Text(
              "La personne qui gère ce serveur voit maintenant ce que tu "
              'écoutes : les titres et les artistes, combien de fois, quel '
              "jour, et ton temps d'écoute.\n\n"
              'Ça commence à partir de maintenant : tes écoutes passées ne '
              'sont pas envoyées. Les autres comptes ne voient rien de plus '
              "qu'avant.",
              style: TextStyle(color: Colors.white70),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text("J'ai compris",
                  style: TextStyle(color: Color(0xFF1DB954))),
            ),
          ],
        ),
      ),
    );
    await PlayReporter.acknowledge(user);
  }
}
