import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import '../domain/offline_playback.dart';
import '../providers/app_state.dart';
import 'admin/admin_screen.dart';
import 'streaming_import_screen.dart';
import 'bluetooth_trusted_devices_screen.dart';
import 'feedback_screen.dart';
import 'change_password_screen.dart';
import 'invite_people_screen.dart';
import 'missing_tracks_screen.dart';
import '../services/download_worker_service.dart';
import '../widgets/app_background.dart';
import '../widgets/app_bar_safe_area.dart';
import '../widgets/bottom_bar_reserve.dart';
import '../widgets/download_progress_dialog.dart';
import '../widgets/playback_settings_tiles.dart';
import '../widgets/update_prompt.dart';
import 'downloads_screen.dart';
import 'personalization_screen.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      // extendBodyBehindAppBar : le fond (PlatformBackground/AppBackground)
      // s'etend derriere l'AppBar transparente au lieu de s'arreter en
      // dessous, pour un fond identique sur toute la page (retour
      // utilisateur) -- voir appBarSafeTopPadding pour compenser cote
      // contenu.
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        flexibleSpace: const AppBarBlurBackground(),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          // Sur mobile cet ecran est pousse comme overlay AppState (pas de
          // route Navigator) ; sur desktop il est pousse via un vrai
          // Navigator.push. On gere les deux : on ferme la vraie route si
          // il y en a une, sinon on retombe sur l'overlay.
          onPressed: () {
            final navigator = Navigator.of(context);
            if (navigator.canPop()) {
              navigator.pop();
            } else {
              context.read<AppState>().popOverlay();
            }
          },
        ),
        title: const Text('Paramètres',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
      ),
      body: PlatformBackground(
        child: Consumer<AppState>(
          builder: (context, state, child) {
            final downloadWorker = DownloadWorkerService();
            return ListView(
              padding: EdgeInsets.only(
                  top: appBarSafeTopPadding(context),
                  bottom: bottomBarReserve(context)),
              children: [
                _buildSection('Compte'),
                _buildTile(
                  icon: Icons.person,
                  title: 'Personnalisation',
                  subtitle: 'Photo de profil, fond de l\'app',
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => const PersonalizationScreen()),
                  ),
                ),
                if (state.isLoggedIn)
                  _buildTile(
                    icon: Icons.lock_outline,
                    title: 'Changer mon mot de passe',
                    subtitle:
                        'Celui de ton compte ${state.currentUserId ?? ''}',
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => const ChangePasswordScreen()),
                    ),
                  ),
                if (downloadWorker.isConfigured) const _AdminTiles(),
                _buildSection('Bibliothèque'),
                _buildTile(
                  icon: Icons.upload_file,
                  title: 'Importer ma musique',
                  subtitle: 'Playlists et titres likés de Spotify, Deezer, '
                      'YouTube Music',
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => const StreamingImportScreen()),
                  ),
                ),
                if (state.missingTracks.isNotEmpty)
                  _buildTile(
                    icon: Icons.playlist_remove,
                    title: 'Titres manquants',
                    subtitle: '${state.missingTracks.length} à télécharger '
                        'sur le serveur',
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (ctx) => MissingTracksScreen(
                              onClose: () => Navigator.pop(ctx))),
                    ),
                  ),
                _buildTile(
                  icon: Icons.delete_sweep,
                  title: 'Réinitialiser les titres likes',
                  subtitle: 'Vide la liste des likes locale',
                  onTap: () => _confirmClearLikes(context),
                ),
                _buildSection('Serveur Navidrome'),
                _buildTile(
                  icon: Icons.cloud,
                  title: 'Configurer Navidrome',
                  subtitle: state.isLoggedIn ? 'Connecté' : 'Non configuré',
                  onTap: () => _showNavidromeDialog(context),
                ),
                if (state.isLoggedIn) ...[
                  _buildTile(
                    icon: Icons.sync,
                    title: 'Synchroniser la bibliothèque',
                    subtitle: 'Mettre à jour depuis le serveur',
                    onTap: () async {
                      final messenger = ScaffoldMessenger.of(context);
                      await state.syncNavidrome();
                      messenger.showSnackBar(
                        SnackBar(
                          content: Text(
                            'Synchronisation terminée : '
                            '${state.allTracks.length} titres, '
                            '${state.albums.length} albums',
                          ),
                        ),
                      );
                    },
                  ),
                ],
                _buildTile(
                  icon: Icons.refresh,
                  title: 'Rescanner les covers',
                  subtitle: 'Re-extrait les pochettes des fichiers existants',
                  onTap: () async {
                    final messenger = ScaffoldMessenger.of(context);
                    await state.rescanCoversForExistingTracks();
                    messenger.showSnackBar(
                      const SnackBar(
                          content: Text('Rescan des covers terminé')),
                    );
                  },
                ),
                if (downloadWorker.isConfigured)
                  _buildTile(
                    icon: Icons.auto_fix_high,
                    title: 'Harmoniser la bibliothèque',
                    subtitle:
                        'Corrige les tags (artiste/album/titre) via MusicBrainz '
                        'sur tous les fichiers déjà présents',
                    onTap: () => _runLibraryTagScan(context, downloadWorker),
                  ),
                _buildSection('Lecture'),
                PlaybackSettingsTiles(
                  settings: state.playbackSettings,
                  // Le visuel n'existe que dans le lecteur mobile Android.
                  visualizer:
                      state.visualizer.supported ? state.visualizer : null,
                ),
                _buildSection('Amis'),
                _buildSwitchTile(
                  icon: Icons.people_outline,
                  title: 'Partager mes titres likes',
                  subtitle:
                      'Visibles par les autres comptes de ce serveur, sur leur profil',
                  value: state.shareLikesWithFriends,
                  onChanged: (v) => state.setShareLikesWithFriends(v),
                ),
                _buildSwitchTile(
                  icon: Icons.history,
                  title: 'Partager mon historique d\'écoute',
                  subtitle:
                      'Derniers titres écoutés visibles par les autres comptes de ce serveur',
                  value: state.shareRecentPlaysWithFriends,
                  onChanged: (v) => state.setShareRecentPlaysWithFriends(v),
                ),
                _buildSwitchTile(
                  icon: Icons.headphones,
                  title: 'Partager ce que j\'écoute en ce moment',
                  subtitle:
                      'Visible dans l\'onglet Amis des autres comptes de ce serveur',
                  value: state.shareNowPlayingWithFriends,
                  onChanged: (v) => state.setShareNowPlayingWithFriends(v),
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Text(
                    "L'administrateur du serveur voit toujours ce que tu "
                    'écoutes, quels que soient ces réglages.',
                    style: TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                ),
                if (defaultTargetPlatform == TargetPlatform.android) ...[
                  _buildSection('Bluetooth'),
                  _buildTile(
                    icon: Icons.bluetooth,
                    title: 'Reprise automatique',
                    subtitle:
                        "Relance la dernière lecture quand un casque de confiance se connecte",
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) =>
                              const BluetoothTrustedDevicesScreen()),
                    ),
                  ),
                ],
                _buildSection('Téléchargements'),
                _buildTile(
                  icon: Icons.download_for_offline,
                  iconColor: const Color(0xFF1DB954),
                  title: 'Musique téléchargée',
                  subtitle: 'Écoute hors-ligne, place prise, qualité',
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const DownloadsScreen()),
                  ),
                ),
                _buildSwitchTile(
                  icon: Icons.airplanemode_active,
                  title: 'Mode hors-ligne',
                  subtitle: 'N\'écouter que la musique téléchargée',
                  value: state.offlineOnly,
                  onChanged: (v) => state.setOfflineOnly(v),
                ),
                _buildSwitchTile(
                  icon: Icons.volunteer_activism,
                  title: 'Garder mes super-likes sur cet appareil',
                  subtitle: 'Appui long sur le cœur d\'un titre : il reste '
                      'écoutable sans réseau',
                  value:
                      state.isCollectionOffline(OfflineCollection.superLiked),
                  onChanged: state.setKeepSuperLikesOffline,
                ),
                _buildSwitchTile(
                  icon: Icons.download_for_offline,
                  title: 'Télécharger automatiquement les likes',
                  subtitle:
                      'Titres, albums et playlists likes disponibles hors connexion',
                  value: state.autoDownloadLikes,
                  onChanged: (v) => state.setAutoDownloadLikes(v),
                ),
                _buildSection('Aide'),
                _buildTile(
                  icon: Icons.feedback_outlined,
                  title: 'Un avis, un bug ?',
                  subtitle: 'Envoie-le directement sur le Discord',
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const FeedbackScreen()),
                  ),
                ),
                _buildSection('À propos'),
                FutureBuilder<PackageInfo>(
                  future: PackageInfo.fromPlatform(),
                  builder: (context, snapshot) {
                    final version = snapshot.data?.version ?? '...';
                    final update = state.updateInfo;
                    return _buildTile(
                      icon: Icons.info,
                      title: 'Vinland v$version',
                      subtitle: update != null
                          ? 'Vinland ${update.latestVersion} disponible -- toucher pour installer'
                          : 'À jour, toucher pour vérifier',
                      onTap: () async {
                        if (update != null) {
                          triggerUpdate(context, update);
                          return;
                        }
                        final messenger = ScaffoldMessenger.of(context);
                        final checked = await state.checkForUpdate(force: true);
                        if (!checked && state.updateInfo == null) {
                          messenger.showSnackBar(
                            const SnackBar(
                                content: Text(
                                    'GitHub limite les vérifications depuis ce réseau, réessaie dans une heure')),
                          );
                        } else if (state.updateInfo == null) {
                          messenger.showSnackBar(
                            const SnackBar(
                                content:
                                    Text('Tu as déjà la dernière version')),
                          );
                        }
                      },
                    );
                  },
                ),
                const SizedBox(height: 24),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: ElevatedButton(
                    onPressed: () => state.logout(),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.red,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(double.infinity, 48),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(24),
                      ),
                    ),
                    child: const Text('Se déconnecter',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ),
                const SizedBox(height: 40),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildSection(String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
      child: Text(
        title.toUpperCase(),
        style: const TextStyle(
          color: Colors.white54,
          fontSize: 12,
          fontWeight: FontWeight.w600,
          letterSpacing: 1,
        ),
      ),
    );
  }

  Widget _buildTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    Color? iconColor,
  }) {
    return ListTile(
      leading: Icon(icon, color: iconColor ?? Colors.white54),
      title: Text(title, style: const TextStyle(color: Colors.white)),
      subtitle: Text(subtitle, style: const TextStyle(color: Colors.white54)),
      trailing: const Icon(Icons.chevron_right, color: Colors.white38),
      onTap: onTap,
    );
  }

  Widget _buildSwitchTile({
    required IconData icon,
    required String title,
    required bool value,
    required ValueChanged<bool> onChanged,
    String? subtitle,
  }) {
    return SwitchListTile(
      secondary: Icon(icon, color: Colors.white54),
      title: Text(title, style: const TextStyle(color: Colors.white)),
      subtitle: subtitle != null
          ? Text(subtitle, style: const TextStyle(color: Colors.white54))
          : null,
      value: value,
      onChanged: onChanged,
      activeThumbColor: const Color(0xFF1DB954),
    );
  }

  /// Lance un scan beets sur toute la bibliotheque (voir
  /// DownloadWorkerService.requestTagScan) -- pour rattraper tout ce qui a
  /// ete importe avant la mise en place du retag automatique apres chaque
  /// telechargement. Reutilise le meme popup de progression que les
  /// telechargements (voir showDownloadProgressDialog), juste branche sur
  /// GET /maintenance/tag-scan/<job_id> au lieu de /downloads/<job_id>.
  Future<void> _runLibraryTagScan(
      BuildContext context, DownloadWorkerService worker) async {
    final messenger = ScaffoldMessenger.of(context);
    final jobId = await worker.requestTagScan();
    if (jobId == null) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Impossible de lancer le scan.')),
      );
      return;
    }
    if (!context.mounted) return;
    final status = await showDownloadProgressDialog(
      context,
      fetchStatus: () => worker.getTagScanStatus(jobId),
      title: 'Harmonisation de la bibliothèque',
    );
    messenger.showSnackBar(
      SnackBar(
        content: Text(status.state == DownloadJobState.done
            ? (status.summary ?? 'Scan terminé.')
            : (status.error ?? 'Échec du scan.')),
      ),
    );
  }

  void _showNavidromeDialog(BuildContext context) {
    final urlCtrl = TextEditingController();
    final userCtrl = TextEditingController();
    final passCtrl = TextEditingController();

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E1E1E),
        title: const Text('Navidrome', style: TextStyle(color: Colors.white)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: urlCtrl,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  labelText: 'URL (ex: http://100.x.x.x:30043)',
                  labelStyle: TextStyle(color: Colors.white54),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: userCtrl,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  labelText: 'Utilisateur',
                  labelStyle: TextStyle(color: Colors.white54),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: passCtrl,
                obscureText: true,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  labelText: 'Mot de passe',
                  labelStyle: TextStyle(color: Colors.white54),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child:
                const Text('Annuler', style: TextStyle(color: Colors.white54)),
          ),
          TextButton(
            onPressed: () async {
              final state = context.read<AppState>();
              // Capturés avant l'await : si l'écran est fermé pendant la
              // connexion, relire Navigator/ScaffoldMessenger depuis un
              // context démonté ferait planter l'app.
              final navigator = Navigator.of(ctx);
              final messenger = ScaffoldMessenger.of(context);
              final ok = await state.configureNavidrome(
                urlCtrl.text.trim(),
                userCtrl.text.trim(),
                passCtrl.text.trim(),
              );
              if (navigator.mounted) navigator.pop();
              messenger.showSnackBar(
                SnackBar(
                  content:
                      Text(ok ? 'Connecté à Navidrome' : 'Échec de connexion'),
                ),
              );
            },
            child: const Text('Connecter',
                style: TextStyle(color: Color(0xFF1DB954))),
          ),
        ],
      ),
    );
  }

  void _confirmClearLikes(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E1E1E),
        title: const Text('Réinitialiser les likes',
            style: TextStyle(color: Colors.white)),
        content: const Text(
          'Tous vos titres likes seront retirés localement. Une synchro Navidrome les remettra si ils sont likes sur le serveur.',
          style: TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child:
                const Text('Annuler', style: TextStyle(color: Colors.white54)),
          ),
          TextButton(
            onPressed: () async {
              Navigator.pop(ctx);
              await context.read<AppState>().clearAllLikes();
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Titres likes réinitialisés')),
                );
              }
            },
            child: const Text('Réinitialiser',
                style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
  }
}

/// Espace admin et invitations, seulement pour les comptes admin du serveur :
/// les autres n'en ont pas le droit, inutile de le leur montrer.
class _AdminTiles extends StatefulWidget {
  const _AdminTiles();

  @override
  State<_AdminTiles> createState() => _AdminTilesState();
}

class _AdminTilesState extends State<_AdminTiles> {
  late final Future<bool> _isAdmin =
      context.read<AppState>().fetchIsServerAdmin();

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<bool>(
      future: _isAdmin,
      builder: (context, snapshot) {
        if (snapshot.data != true) return const SizedBox.shrink();
        return Column(children: [
          _tile(Icons.insights, 'Espace admin',
              'Statistiques, comptes, demandes, serveur', const AdminScreen()),
          _tile(
              Icons.person_add,
              'Inviter quelqu\'un',
              'Créer un compte, refaire un mot de passe',
              const InvitePeopleScreen()),
        ]);
      },
    );
  }

  Widget _tile(IconData icon, String title, String subtitle, Widget screen) =>
      ListTile(
        leading: Icon(icon, color: Colors.white54),
        title: Text(title, style: const TextStyle(color: Colors.white)),
        subtitle: Text(subtitle, style: const TextStyle(color: Colors.white54)),
        trailing: const Icon(Icons.chevron_right, color: Colors.white38),
        onTap: () =>
            Navigator.push(context, MaterialPageRoute(builder: (_) => screen)),
      );
}
