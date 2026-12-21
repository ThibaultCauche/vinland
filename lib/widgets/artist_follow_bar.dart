import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../controllers/artist_controller.dart';
import '../models/discovered_artist.dart';
import 'app_messenger.dart';

const _green = Color(0xFF1DB954);

/// Boutons « S'abonner » et « Tout télécharger » de la page d'un artiste
/// (téléphone et PC).
class ArtistFollowBar extends StatelessWidget {
  final String artistName;

  /// Artiste Deezer déjà trouvé par la page (évite une recherche de plus).
  final DiscoveredArtist? artist;

  const ArtistFollowBar({super.key, required this.artistName, this.artist});

  @override
  Widget build(BuildContext context) {
    final artists = context.watch<ArtistController>();
    final follow = artists.followOf(artistName);
    final progress = artists.artistProgress(artistName);
    final downloading = progress != null && !progress.isFinished;
    final planning = artists.isPlanning(artistName);

    return Wrap(
      spacing: 10,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        OutlinedButton.icon(
          onPressed: () => follow == null
              ? _follow(context, artists)
              : _showFollowOptions(context, artists),
          icon: Icon(
              follow == null
                  ? Icons.notifications_none
                  : Icons.notifications_active,
              size: 18,
              color: follow == null ? Colors.white : _green),
          label: Text(follow == null ? "S'abonner" : 'Abonné'),
          style: OutlinedButton.styleFrom(
            foregroundColor: follow == null ? Colors.white : _green,
            side: BorderSide(color: follow == null ? Colors.white38 : _green),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          ),
        ),
        if (artists.canDownload)
          OutlinedButton.icon(
            onPressed: downloading || planning
                ? null
                : () => _downloadAll(context, artists),
            icon: downloading || planning
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: _green))
                : const Icon(Icons.download_rounded, size: 18),
            label: Text(planning
                ? 'Recherche des titres…'
                : downloading
                    ? 'Téléchargement ${progress.done + progress.failed}/${progress.total}'
                    : 'Tout télécharger'),
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.white,
              disabledForegroundColor: Colors.white70,
              side: const BorderSide(color: Colors.white38),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20)),
            ),
          ),
      ],
    );
  }

  Future<void> _follow(BuildContext context, ArtistController artists) async {
    final ok = await artists.follow(artistName, artist: artist);
    showAppMessage(ok
        ? 'Abonné à $artistName : ses nouvelles sorties apparaîtront dans '
            'Bibliothèque > Artistes'
        : 'Artiste introuvable sur Deezer');
  }

  void _showFollowOptions(BuildContext context, ArtistController artists) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF1E1E1E),
      builder: (ctx) => SafeArea(
        child: Consumer<ArtistController>(
          builder: (ctx, artists, _) {
            final follow = artists.followOf(artistName);
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
                  child: Text('Abonné à $artistName',
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w600)),
                ),
                if (artists.canDownload)
                  SwitchListTile(
                    activeThumbColor: _green,
                    title: const Text('Télécharger les nouvelles sorties',
                        style: TextStyle(color: Colors.white)),
                    subtitle: const Text(
                        'Chaque nouvel album ou single arrive tout seul sur '
                        'le NAS, sans rien demander.',
                        style: TextStyle(color: Colors.white54)),
                    value: follow?.autoDownload ?? false,
                    onChanged: (v) => artists.setAutoDownload(artistName, v),
                  ),
                ListTile(
                  leading: const Icon(Icons.notifications_off_outlined,
                      color: Colors.white70),
                  title: const Text('Se désabonner',
                      style: TextStyle(color: Colors.white)),
                  onTap: () {
                    Navigator.pop(ctx);
                    artists.unfollow(artistName);
                  },
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Future<void> _downloadAll(
      BuildContext context, ArtistController artists) async {
    final planned =
        await artists.planArtistDownload(artistName, artist: artist);
    if (!context.mounted) return;
    if (planned.isEmpty) {
      showAppMessage('Tout $artistName est déjà sur le NAS');
      return;
    }
    final n = planned.length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E1E1E),
        title: Text('Tout télécharger de $artistName ?',
            style: const TextStyle(color: Colors.white)),
        content: Text(
          '$n titre${n > 1 ? 's' : ''} manque${n > 1 ? 'nt' : ''} sur le NAS '
          '(albums, EP et singles). Ils seront téléchargés un par un, '
          'même si tu quittes cette page.',
          style: const TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child:
                const Text('Annuler', style: TextStyle(color: Colors.white54)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('Télécharger $n titre${n > 1 ? 's' : ''}',
                style: const TextStyle(color: _green)),
          ),
        ],
      ),
    );
    if (ok == true) artists.downloadArtist(artistName, planned);
  }
}
