import 'dart:io';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import '../services/deezer_playlist_import.dart';
import '../services/streaming_import_service.dart';
import '../services/tiktok/web_audio_link.dart';
import '../widgets/app_background.dart';
import '../widgets/app_bar_safe_area.dart';
import 'streaming_match_screen.dart';

class StreamingImportScreen extends StatefulWidget {
  const StreamingImportScreen({super.key});

  @override
  State<StreamingImportScreen> createState() => _StreamingImportScreenState();
}

class _StreamingImportScreenState extends State<StreamingImportScreen> {
  final _deezerLink = TextEditingController();

  @override
  void dispose() {
    _deezerLink.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      // extendBodyBehindAppBar : voir le commentaire equivalent dans
      // settings_screen.dart (fond identique sur toute la page).
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        flexibleSpace: const AppBarBlurBackground(),
        title: const Text('Importer ma musique',
            style: TextStyle(color: Colors.white)),
        iconTheme: const IconThemeData(color: Colors.white),
      ),
      body: PlatformBackground(
        child: ListView(
          padding: EdgeInsets.fromLTRB(
              16, appBarSafeTopPadding(context) + 16, 16, 16),
          children: [
            const Text(
              'Vinland reprend tes playlists et tes titres likés, puis les '
              'cherche sur le serveur. Ceux qui n\'y sont pas restent dans '
              '« Titres manquants ».',
              style: TextStyle(color: Colors.white70, fontSize: 14),
            ),
            const SizedBox(height: 24),
            _buildSectionTitle('Avec un fichier'),
            const SizedBox(height: 8),
            _buildPlatformCard(
              icon: Icons.cloud_upload,
              title: 'Choisir mes fichiers',
              subtitle: 'ZIP, CSV ou JSON, un ou plusieurs à la fois',
              onTap: _pickFile,
            ),
            _buildHelp(
                'Spotify', Icons.music_note, const Color(0xFF1DB954), const [
              'Ouvre exportify.app dans ton navigateur et connecte-toi à '
                  'Spotify.',
              'Appuie sur « Export All » : tu reçois un fichier ZIP avec '
                  'toutes tes playlists.',
              'Choisis ce ZIP ici, sans l\'ouvrir.',
              'Autre moyen : demande tes données sur spotify.com/account/'
                  'privacy. Spotify t\'envoie un ZIP par e-mail quelques jours '
                  'plus tard.',
            ]),
            _buildHelp(
                'YouTube Music', Icons.play_circle_fill, Colors.red, const [
              'Ouvre takeout.google.com et ne garde que « YouTube et YouTube '
                  'Music ».',
              'Dans « Toutes les données YouTube incluses », ne garde que les '
                  'playlists et la bibliothèque musicale.',
              'Google t\'envoie un ZIP. Choisis-le ici, sans l\'ouvrir.',
            ]),
            const SizedBox(height: 24),
            _buildSectionTitle('Avec un lien Deezer'),
            const SizedBox(height: 8),
            const Text(
              'Dans Deezer, ouvre une playlist publique, appuie sur '
              '« Partager » et copie le lien. Une playlist à la fois.',
              style: TextStyle(color: Colors.white54, fontSize: 13),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _deezerLink,
              autocorrect: false,
              keyboardType: TextInputType.url,
              onSubmitted: (_) => _importDeezer(),
              style: const TextStyle(color: Colors.white, fontSize: 14),
              decoration: InputDecoration(
                hintText: 'Lien de la playlist Deezer',
                hintStyle: const TextStyle(color: Colors.white38),
                prefixIcon: const Icon(Icons.link, color: Colors.white54),
                suffixIcon: IconButton(
                  icon:
                      const Icon(Icons.arrow_forward, color: Color(0xFF1DB954)),
                  tooltip: 'Importer',
                  onPressed: _importDeezer,
                ),
                filled: true,
                fillColor: const Color(0xFF1E1E1E),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: 24),
            _buildSectionTitle('Une autre plateforme ?'),
            const SizedBox(height: 8),
            _buildPlatformCard(
              icon: Icons.download,
              title: 'Télécharger le modèle CSV',
              subtitle: 'Un fichier à remplir : titre, artiste, album, date',
              color: Colors.blue,
              onTap: _downloadTemplate,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHelp(
      String platform, IconData icon, Color color, List<String> steps) {
    return Card(
      color: const Color(0xFF1E1E1E),
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Color(0xFF2A2A2A)),
      ),
      child: ExpansionTile(
        shape: const Border(),
        leading: Icon(icon, color: color),
        title: Text('Récupérer mon fichier $platform',
            style: const TextStyle(color: Colors.white, fontSize: 14)),
        iconColor: Colors.white54,
        collapsedIconColor: Colors.white38,
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (i, step) in steps.indexed)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('${i + 1}. $step',
                  style: const TextStyle(color: Colors.white70, fontSize: 13)),
            ),
        ],
      ),
    );
  }

  Widget _buildSectionTitle(String text) {
    return Text(
      text,
      style: const TextStyle(
        color: Colors.white,
        fontSize: 16,
        fontWeight: FontWeight.w600,
      ),
    );
  }

  Widget _buildPlatformCard({
    required IconData icon,
    required String title,
    required String subtitle,
    Color? color,
    VoidCallback? onTap,
  }) {
    return Card(
      color: const Color(0xFF1E1E1E),
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Color(0xFF2A2A2A)),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color:
                      (color ?? const Color(0xFF1DB954)).withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  icon,
                  color: color ?? const Color(0xFF1DB954),
                  size: 24,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              if (onTap != null)
                const Icon(Icons.chevron_right, color: Colors.white38),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickFile() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['zip', 'json', 'csv', 'txt'],
      allowMultiple: true,
    );

    // L'utilisateur a pu quitter l'écran pendant que le sélecteur de
    // fichier était ouvert.
    if (!mounted || result == null) return;
    final paths = result.files.map((f) => f.path).whereType<String>().toList();
    if (paths.isEmpty) return;
    _openProgress(() => StreamingImportService.readFiles(paths));
  }

  void _importDeezer() {
    final text = _deezerLink.text;
    if (DeezerPlaylistImport.linkIn(text) == null) {
      _showError('Colle le lien complet d\'une playlist Deezer.');
      return;
    }
    _openProgress(() async => [await DeezerPlaylistImport().read(text)]);
  }

  void _openProgress(Future<List<ImportedList>> Function() read) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => ImportProgressScreen(read: read)),
    );
  }

  Future<void> _downloadTemplate() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/vinland_template.csv');
      await file.writeAsString(StreamingImportService.csvTemplate);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Modèle enregistré dans : ${file.path}'),
            backgroundColor: const Color(0xFF1DB954),
          ),
        );
      }
    } catch (e) {
      _showError('Erreur lors du téléchargement : $e');
    }
  }

  void _showError(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: Colors.red,
        ),
      );
    }
  }
}

// ===================== ECRAN DE PROGRESSION =====================

/// Lit l'export ([read]), complete les titres de YouTube Music (l'export de
/// Google ne donne que des identifiants de video), puis passe a la
/// comparaison avec le NAS.
class ImportProgressScreen extends StatefulWidget {
  const ImportProgressScreen({super.key, required this.read, this.lookup});

  final Future<List<ImportedList>> Function() read;
  final WebAudioLookup? lookup;

  @override
  State<ImportProgressScreen> createState() => _ImportProgressScreenState();
}

class _ImportProgressScreenState extends State<ImportProgressScreen> {
  int _parsedCount = 0;
  bool _lookingUp = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      final lists = await widget.read();
      final toLookUp = [
        for (final list in lists)
          for (final t in list.tracks)
            if (t['title']!.isEmpty) t,
      ];
      if (!mounted) return;
      setState(() {
        _lookingUp = toLookUp.isNotEmpty;
        _parsedCount = _lookingUp
            ? toLookUp.length
            : lists.fold(0, (n, l) => n + l.tracks.length);
      });
      await _lookUp(toLookUp);
      if (!mounted) return;
      for (final list in lists) {
        // Video supprimee ou privee : plus de titre a chercher.
        list.tracks.removeWhere((t) => t['title']!.isEmpty);
      }
      lists.removeWhere((l) => l.tracks.isEmpty);
      if (lists.isEmpty) {
        setState(() => _error = 'Aucun titre trouvé.');
        return;
      }
      await Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
          builder: (_) => StreamingMatchScreen(lists: lists)));
    } on ImportFileException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      debugPrint('[Import] $e');
      if (mounted) {
        setState(() => _error = "Ce fichier n'a pas pu être lu.");
      }
    }
  }

  Future<void> _lookUp(List<Map<String, String>> tracks) async {
    final lookup = widget.lookup ?? WebAudioResolver().resolve;
    // Une meme video peut etre dans plusieurs playlists.
    final byVideo = <String, List<Map<String, String>>>{};
    for (final t in tracks) {
      byVideo.putIfAbsent(t['videoId'] ?? '', () => []).add(t);
    }
    final queue = byVideo.entries.toList();
    Future<void> worker() async {
      while (queue.isNotEmpty && mounted) {
        final entry = queue.removeLast();
        final info = await lookup(
            Uri.parse('https://www.youtube.com/watch?v=${entry.key}'));
        for (final t in entry.value) {
          if (info != null) {
            t['title'] = info.title;
            t['artist'] = info.artist;
          }
        }
        if (mounted) setState(() => _parsedCount -= entry.value.length);
      }
    }

    await Future.wait([for (var i = 0; i < 6; i++) worker()]);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      // extendBodyBehindAppBar : voir le commentaire equivalent dans
      // settings_screen.dart (fond identique sur toute la page). Pas besoin
      // de compenser le contenu ici (Center le recentre deja sur tout
      // l'ecran, sous une AppBar fine et transparente).
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Text('Analyse en cours...',
            style: TextStyle(color: Colors.white)),
        iconTheme: const IconThemeData(color: Colors.white),
      ),
      body: PlatformBackground(
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (_error != null) ...[
                const Icon(Icons.error_outline, color: Colors.red, size: 64),
                const SizedBox(height: 24),
                Text(
                  _error!,
                  style: const TextStyle(color: Colors.white, fontSize: 16),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                ElevatedButton(
                  onPressed: () => Navigator.pop(context),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF1DB954),
                    foregroundColor: Colors.white,
                  ),
                  child: const Text('Retour'),
                ),
              ] else ...[
                const SizedBox(
                  width: 120,
                  height: 120,
                  child: CircularProgressIndicator(
                    color: Color(0xFF1DB954),
                    strokeWidth: 8,
                  ),
                ),
                const SizedBox(height: 32),
                Text(
                  '$_parsedCount',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 48,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  _lookingUp ? 'titres à identifier' : 'titres lus',
                  style: const TextStyle(color: Colors.white54, fontSize: 16),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
