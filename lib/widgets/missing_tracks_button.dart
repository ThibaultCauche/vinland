import 'package:flutter/material.dart';

/// Bouton « Télécharger les N titres manquants » d'un album déjà en partie
/// sur le NAS (page album, téléphone et PC). Avant, seul un album absent du
/// NAS avait un bouton : pour un album partiel il fallait cliquer sur
/// chaque titre manquant un par un (retour utilisateur).
///
/// Pendant le téléchargement, le bouton se grise et dit combien de titres
/// restent ; chaque ligne garde son propre pourcentage.
class MissingTracksButton extends StatelessWidget {
  final int missingCount;
  final int downloadingCount;
  final VoidCallback onPressed;

  const MissingTracksButton({
    super.key,
    required this.missingCount,
    required this.downloadingCount,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final busy = downloadingCount > 0 && downloadingCount >= missingCount;
    return OutlinedButton.icon(
      onPressed: busy ? null : onPressed,
      icon: busy
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                  strokeWidth: 2, color: Color(0xFF1DB954)),
            )
          : const Icon(Icons.download_rounded, size: 18),
      label: Text(missingTracksLabel(missingCount, downloadingCount)),
      style: OutlinedButton.styleFrom(
        foregroundColor: Colors.white,
        disabledForegroundColor: Colors.white54,
        side: const BorderSide(color: Colors.white38),
      ),
    );
  }
}

/// Texte du bouton.
String missingTracksLabel(int missingCount, int downloadingCount) {
  final s = missingCount > 1 ? 's' : '';
  if (downloadingCount > 0 && downloadingCount >= missingCount) {
    return 'Téléchargement de $missingCount titre$s…';
  }
  return 'Télécharger $missingCount titre$s manquant$s';
}
