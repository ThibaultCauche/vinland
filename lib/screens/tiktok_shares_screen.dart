import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../controllers/tiktok_share_controller.dart';
import '../domain/tiktok_share.dart';
import '../providers/app_state.dart';
import '../services/tiktok/shared_text_inbox.dart';
import '../services/tiktok/tiktok_video.dart';
import '../widgets/app_background.dart';
import '../widgets/app_bar_safe_area.dart';
import '../widgets/bottom_bar_reserve.dart';

const _green = Color(0xFF1DB954);
const _card = Color(0x1AFFFFFF);

/// « Partagé à Vinland » : les videos TikTok envoyees depuis le menu
/// Partager du telephone (ou dont on a colle le lien sur PC), et ce que
/// Vinland en a fait. Meme ecran sur mobile (Bibliotheque) et sur PC (menu
/// du profil).
class TikTokSharesScreen extends StatelessWidget {
  const TikTokSharesScreen({super.key});

  static Route<void> route() =>
      MaterialPageRoute(builder: (_) => const TikTokSharesScreen());

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        flexibleSpace: const AppBarBlurBackground(),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: const Text('Partagé à Vinland',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        actions: [
          IconButton(
            tooltip: 'Coller un lien TikTok',
            icon: const Icon(Icons.add_link, color: Colors.white),
            onPressed: () => _pasteLink(context),
          ),
        ],
      ),
      body: PlatformBackground(
        child: Consumer<TikTokShareController>(
          builder: (context, controller, _) {
            final shares = controller.shares;
            return Material(
              type: MaterialType.transparency,
              child: CustomScrollView(
                slivers: [
                  SliverPadding(
                    padding:
                        EdgeInsets.only(top: appBarSafeTopPadding(context)),
                  ),
                  if (shares.isEmpty)
                    const SliverToBoxAdapter(child: _EmptyHint())
                  else
                    SliverList.builder(
                      itemCount: shares.length,
                      itemBuilder: (context, i) =>
                          _ShareCard(share: shares[i], controller: controller),
                    ),
                  SliverToBoxAdapter(
                    child: SizedBox(height: bottomBarReserve(context) + 24),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

Future<void> _pasteLink(BuildContext context) async {
  final controller = context.read<TikTokShareController>();
  final clip = await Clipboard.getData(Clipboard.kTextPlain);
  final clipText = clip?.text ?? '';
  final field = TextEditingController(
      text: extractTikTokUrl(clipText) != null ? clipText.trim() : '');
  if (!context.mounted) return;
  final text = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: const Color(0xFF1E1E1E),
      title: const Text('Ajouter une vidéo TikTok',
          style: TextStyle(color: Colors.white)),
      content: TextField(
        controller: field,
        autofocus: true,
        style: const TextStyle(color: Colors.white),
        decoration: const InputDecoration(
          hintText: 'https://vm.tiktok.com/…',
          hintStyle: TextStyle(color: Colors.white38),
        ),
        onSubmitted: (v) => Navigator.pop(ctx, v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Annuler', style: TextStyle(color: Colors.white54)),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, field.text),
          child: const Text('Ajouter'),
        ),
      ],
    ),
  );
  field.dispose();
  if (text == null || text.trim().isEmpty) return;
  final ok = await controller.addFromText(text);
  if (!ok && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content: Text("Ce n'est pas un lien TikTok."),
      backgroundColor: Color(0xFF2A2A2A),
    ));
  }
}

Future<void> _editMusic(BuildContext context, TikTokShareController controller,
    TikTokShare share) async {
  final title = TextEditingController(
      text: share.isOriginalSound ? '' : share.musicTitle);
  final artist = TextEditingController(
      text: share.isOriginalSound ? '' : share.musicArtist);
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: const Color(0xFF1E1E1E),
      title: const Text('Quelle est cette musique ?',
          style: TextStyle(color: Colors.white)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (share.caption.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(share.caption,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white54, fontSize: 13)),
            ),
          TextField(
            controller: title,
            autofocus: true,
            style: const TextStyle(color: Colors.white),
            decoration: const InputDecoration(
              labelText: 'Titre',
              labelStyle: TextStyle(color: Colors.white54),
            ),
          ),
          TextField(
            controller: artist,
            style: const TextStyle(color: Colors.white),
            decoration: const InputDecoration(
              labelText: 'Artiste',
              labelStyle: TextStyle(color: Colors.white54),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Annuler', style: TextStyle(color: Colors.white54)),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Chercher'),
        ),
      ],
    ),
  );
  if (result == true &&
      title.text.trim().isNotEmpty &&
      artist.text.trim().isNotEmpty) {
    await controller.correct(share.id, artist: artist.text, title: title.text);
  }
  title.dispose();
  artist.dispose();
}

class _EmptyHint extends StatelessWidget {
  const _EmptyHint();

  @override
  Widget build(BuildContext context) {
    final onPhone = SharedTextInbox.isSupported;
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 48, 32, 0),
      child: Column(
        children: [
          const Icon(Icons.music_video, color: Colors.white24, size: 64),
          const SizedBox(height: 16),
          const Text('Aucune vidéo partagée pour l\'instant',
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          Text(
            onPhone
                ? 'Dans TikTok, appuie sur « Partager » puis sur « Vinland ». '
                    'Vinland retrouve la musique, la like si tu l\'as déjà, '
                    'et te propose de la télécharger sinon.'
                : 'Colle le lien d\'une vidéo TikTok avec le bouton en haut à '
                    'droite. Sur ton téléphone, utilise « Partager » puis '
                    '« Vinland » directement dans TikTok.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white60),
          ),
        ],
      ),
    );
  }
}

class _ShareCard extends StatelessWidget {
  const _ShareCard({required this.share, required this.controller});

  final TikTokShare share;
  final TikTokShareController controller;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: _card,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Thumbnail(url: share.thumbnailUrl),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _MusicLine(share: share),
                if (share.caption.isNotEmpty || share.author.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      [
                        if (share.author.isNotEmpty) '@${share.author}',
                        if (share.caption.isNotEmpty) share.caption,
                      ].join(' · '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style:
                          const TextStyle(color: Colors.white54, fontSize: 12),
                    ),
                  ),
                const SizedBox(height: 6),
                _StatusLine(share: share),
                if (share.message != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(share.message!,
                        style: const TextStyle(
                            color: Colors.white60, fontSize: 12)),
                  ),
                if (share.status == TikTokShareStatus.toConfirm &&
                    share.candidate != null)
                  _CandidateTile(candidate: share.candidate!),
                if (share.status == TikTokShareStatus.toConfirm &&
                    share.alternative != null) ...[
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text('Ou peut-être :',
                        style: TextStyle(color: Colors.white54, fontSize: 12)),
                  ),
                  _CandidateTile(
                    candidate: share.alternative!,
                    onChoose: () => controller.swapCandidate(share.id),
                  ),
                ],
                _Actions(share: share, controller: controller),
              ],
            ),
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert, color: Colors.white54),
            color: const Color(0xFF1E1E1E),
            onSelected: (value) {
              switch (value) {
                case 'open':
                  launchUrl(Uri.parse(share.url),
                      mode: LaunchMode.externalApplication);
                case 'edit':
                  _editMusic(context, controller, share);
                case 'delete':
                  controller.remove(share.id);
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                  value: 'open',
                  child: Text('Voir la vidéo',
                      style: TextStyle(color: Colors.white))),
              PopupMenuItem(
                  value: 'edit',
                  child: Text('Corriger la musique',
                      style: TextStyle(color: Colors.white))),
              PopupMenuItem(
                  value: 'delete',
                  child: Text('Retirer de la liste',
                      style: TextStyle(color: Colors.white))),
            ],
          ),
        ],
      ),
    );
  }
}

class _Thumbnail extends StatelessWidget {
  const _Thumbnail({required this.url});

  final String? url;

  @override
  Widget build(BuildContext context) {
    const placeholder = ColoredBox(
      color: Colors.white10,
      child: Center(child: Icon(Icons.music_video, color: Colors.white38)),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: 60,
        height: 80,
        child: url == null
            ? placeholder
            : Image.network(url!,
                fit: BoxFit.cover, errorBuilder: (_, __, ___) => placeholder),
      ),
    );
  }
}

class _MusicLine extends StatelessWidget {
  const _MusicLine({required this.share});

  final TikTokShare share;

  @override
  Widget build(BuildContext context) {
    final String text;
    if (share.isOriginalSound) {
      text = 'Son original';
    } else if (share.musicTitle.isNotEmpty) {
      text = share.musicArtist.isEmpty
          ? share.musicTitle
          : '${share.musicTitle} – ${share.musicArtist}';
    } else if (share.status == TikTokShareStatus.analyzing) {
      text = 'Vidéo TikTok';
    } else {
      text = 'Musique inconnue';
    }
    return Row(
      children: [
        const Icon(Icons.music_note, color: _green, size: 16),
        const SizedBox(width: 4),
        Expanded(
          child: Text(text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  color: Colors.white, fontWeight: FontWeight.bold)),
        ),
      ],
    );
  }
}

class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.share});

  final TikTokShare share;

  @override
  Widget build(BuildContext context) {
    final (IconData? icon, String label, Color color) = switch (share.status) {
      TikTokShareStatus.analyzing => (
          null,
          'Recherche de la musique…',
          Colors.white70
        ),
      TikTokShareStatus.liked => (Icons.favorite, 'Trouvée et likée', _green),
      TikTokShareStatus.toConfirm => (
          Icons.help_outline,
          'Pas dans ta bibliothèque',
          Colors.amber
        ),
      TikTokShareStatus.downloading => (
          null,
          'Téléchargement sur le NAS…',
          Colors.white70
        ),
      TikTokShareStatus.needsInfo => (
          Icons.edit_note,
          'À compléter',
          Colors.amber
        ),
      TikTokShareStatus.failed => (
          Icons.error_outline,
          'À revoir',
          Colors.redAccent
        ),
    };
    return Row(
      children: [
        if (icon == null)
          const SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 2, color: _green),
          )
        else
          Icon(icon, color: color, size: 16),
        const SizedBox(width: 6),
        Flexible(
          child: Text(label,
              style: TextStyle(
                  color: color, fontSize: 13, fontWeight: FontWeight.w600)),
        ),
      ],
    );
  }
}

class _CandidateTile extends StatelessWidget {
  const _CandidateTile({required this.candidate, this.onChoose});

  final TikTokCandidate candidate;

  /// Pour l'autre proposition : la choisir a la place de la premiere.
  final VoidCallback? onChoose;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: Colors.black26,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: SizedBox(
              width: 40,
              height: 40,
              child: candidate.coverUrl == null
                  ? const ColoredBox(
                      color: Colors.white10,
                      child: Icon(Icons.album, color: Colors.white38))
                  : Image.network(candidate.coverUrl!,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) =>
                          const ColoredBox(color: Colors.white10)),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(candidate.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white)),
                Text(
                  [
                    candidate.artist,
                    if (candidate.album != null) candidate.album!
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white54, fontSize: 12),
                ),
              ],
            ),
          ),
          if (onChoose != null)
            TextButton(
              onPressed: onChoose,
              child: const Text('Choisir'),
            ),
        ],
      ),
    );
  }
}

class _Actions extends StatelessWidget {
  const _Actions({required this.share, required this.controller});

  final TikTokShare share;
  final TikTokShareController controller;

  @override
  Widget build(BuildContext context) {
    final buttons = <Widget>[
      switch (share.status) {
        TikTokShareStatus.liked => _button(
            icon: Icons.play_arrow,
            label: 'Écouter',
            onPressed: () => _play(context),
          ),
        TikTokShareStatus.toConfirm => _button(
            icon: Icons.download,
            label: 'Télécharger',
            primary: true,
            onPressed: () => controller.confirm(share.id),
          ),
        TikTokShareStatus.needsInfo => _button(
            icon: Icons.edit,
            label: 'Indiquer la musique',
            primary: true,
            onPressed: () => _editMusic(context, controller, share),
          ),
        TikTokShareStatus.failed => _button(
            icon: Icons.refresh,
            label: 'Réessayer',
            onPressed: () => controller.retry(share.id),
          ),
        _ => const SizedBox.shrink(),
      },
      if (share.status == TikTokShareStatus.needsInfo)
        _button(
          icon: Icons.refresh,
          label: 'Relire la vidéo',
          onPressed: () => controller.retry(share.id),
        ),
      if (share.status == TikTokShareStatus.toConfirm ||
          share.status == TikTokShareStatus.failed)
        _button(
          icon: Icons.edit,
          label: 'Corriger',
          onPressed: () => _editMusic(context, controller, share),
        ),
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Wrap(spacing: 8, runSpacing: 4, children: buttons),
    );
  }

  void _play(BuildContext context) {
    final state = context.read<AppState>();
    final track =
        state.allTracks.where((t) => t.id == share.trackId).firstOrNull;
    if (track != null) state.playTrack(track);
  }

  Widget _button({
    required IconData icon,
    required String label,
    required VoidCallback onPressed,
    bool primary = false,
  }) {
    final style = primary
        ? FilledButton.styleFrom(
            backgroundColor: _green,
            foregroundColor: Colors.black,
            visualDensity: VisualDensity.compact,
          )
        : OutlinedButton.styleFrom(
            foregroundColor: Colors.white,
            side: const BorderSide(color: Colors.white24),
            visualDensity: VisualDensity.compact,
          );
    return primary
        ? FilledButton.icon(
            style: style,
            onPressed: onPressed,
            icon: Icon(icon, size: 18),
            label: Text(label))
        : OutlinedButton.icon(
            style: style,
            onPressed: onPressed,
            icon: Icon(icon, size: 18),
            label: Text(label));
  }
}
