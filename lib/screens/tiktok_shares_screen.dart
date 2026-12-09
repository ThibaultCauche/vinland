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

/// Une video partagee, en une ligne compacte : miniature, musique, etat
/// en couleur et boutons en icones (les textes longs sont dans les
/// infobulles et dans le menu ⋮).
class _ShareCard extends StatelessWidget {
  const _ShareCard({required this.share, required this.controller});

  final TikTokShare share;
  final TikTokShareController controller;

  @override
  Widget build(BuildContext context) {
    final showChoices =
        share.status == TikTokShareStatus.toConfirm && share.candidate != null;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      padding: const EdgeInsets.fromLTRB(8, 8, 0, 8),
      decoration: BoxDecoration(
        color: _card,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _Thumbnail(url: share.thumbnailUrl),
              const SizedBox(width: 10),
              Expanded(child: _Summary(share: share)),
              _Actions(share: share, controller: controller),
              _MoreMenu(share: share, controller: controller),
            ],
          ),
          if (showChoices) ...[
            const SizedBox(height: 6),
            _CandidateTile(candidate: share.candidate!, selected: true),
            if (share.alternative != null)
              _CandidateTile(
                candidate: share.alternative!,
                onChoose: () => controller.swapCandidate(share.id),
              ),
          ],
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
      borderRadius: BorderRadius.circular(6),
      child: SizedBox(
        width: 42,
        height: 56,
        child: url == null
            ? placeholder
            : Image.network(url!,
                fit: BoxFit.cover, errorBuilder: (_, __, ___) => placeholder),
      ),
    );
  }
}

/// Musique sur la premiere ligne, etat en couleur + createur sur la
/// seconde.
class _Summary extends StatelessWidget {
  const _Summary({required this.share});

  final TikTokShare share;

  @override
  Widget build(BuildContext context) {
    final String music;
    if (share.isOriginalSound) {
      music = 'Son original';
    } else if (share.musicTitle.isNotEmpty) {
      music = share.musicArtist.isEmpty
          ? share.musicTitle
          : '${share.musicTitle} – ${share.musicArtist}';
    } else if (share.status == TikTokShareStatus.analyzing) {
      music = 'Vidéo TikTok';
    } else {
      music = 'Musique inconnue';
    }
    final (IconData? icon, String label, Color color) = switch (share.status) {
      TikTokShareStatus.analyzing => (null, 'Recherche…', Colors.white60),
      TikTokShareStatus.liked => (Icons.favorite, 'Likée', _green),
      TikTokShareStatus.toConfirm => (
          Icons.help_outline,
          'À valider',
          Colors.amber
        ),
      TikTokShareStatus.downloading => (
          null,
          'Téléchargement…',
          Colors.white60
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
    final by = share.authorNickname.isNotEmpty
        ? share.authorNickname
        : (share.author.isNotEmpty ? '@${share.author}' : '');
    return Tooltip(
      // Le detail (legende, explication) reste accessible sans encombrer.
      message: [
        if (share.caption.isNotEmpty) share.caption,
        if (share.message != null) share.message!,
      ].join('\n'),
      triggerMode: TooltipTriggerMode.longPress,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(music,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 3),
          Row(
            children: [
              if (icon == null)
                const SizedBox(
                  width: 11,
                  height: 11,
                  child: CircularProgressIndicator(
                      strokeWidth: 1.5, color: _green),
                )
              else
                Icon(icon, color: color, size: 13),
              const SizedBox(width: 4),
              Text(label,
                  style: TextStyle(
                      color: color, fontSize: 12, fontWeight: FontWeight.w600)),
              if (by.isNotEmpty)
                Expanded(
                  child: Text(' · $by',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          const TextStyle(color: Colors.white38, fontSize: 12)),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Proposition de morceau, sur une ligne. La premiere est celle que
/// « Télécharger » prendra ; l'autre se choisit d'un tap.
class _CandidateTile extends StatelessWidget {
  const _CandidateTile({
    required this.candidate,
    this.onChoose,
    this.selected = false,
  });

  final TikTokCandidate candidate;
  final VoidCallback? onChoose;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onChoose,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(52, 3, 12, 3),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: SizedBox(
                width: 24,
                height: 24,
                child: candidate.coverUrl == null
                    ? const ColoredBox(
                        color: Colors.white10,
                        child:
                            Icon(Icons.album, color: Colors.white38, size: 16))
                    : Image.network(candidate.coverUrl!,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) =>
                            const ColoredBox(color: Colors.white10)),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '${candidate.title} · ${candidate.artist}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: selected ? Colors.white : Colors.white54,
                  fontSize: 13,
                ),
              ),
            ),
            Icon(
              selected ? Icons.radio_button_checked : Icons.radio_button_off,
              color: selected ? _green : Colors.white38,
              size: 18,
            ),
          ],
        ),
      ),
    );
  }
}

/// Boutons en icones seules (infobulle au survol / appui long).
class _Actions extends StatelessWidget {
  const _Actions({required this.share, required this.controller});

  final TikTokShare share;
  final TikTokShareController controller;

  @override
  Widget build(BuildContext context) {
    final buttons = <Widget>[
      if (share.status == TikTokShareStatus.liked)
        _icon(Icons.play_arrow, 'Écouter', () => _play(context)),
      if (share.status == TikTokShareStatus.toConfirm)
        _icon(Icons.download, 'Télécharger', () => controller.confirm(share.id),
            primary: true),
      if (share.status == TikTokShareStatus.failed ||
          share.status == TikTokShareStatus.needsInfo)
        _icon(Icons.refresh, 'Réessayer', () => controller.retry(share.id)),
      if (share.status == TikTokShareStatus.toConfirm ||
          share.status == TikTokShareStatus.failed ||
          share.status == TikTokShareStatus.needsInfo)
        _icon(Icons.edit, 'Corriger la musique',
            () => _editMusic(context, controller, share),
            primary: share.status == TikTokShareStatus.needsInfo),
    ];
    return Row(mainAxisSize: MainAxisSize.min, children: buttons);
  }

  void _play(BuildContext context) {
    final state = context.read<AppState>();
    final track =
        state.allTracks.where((t) => t.id == share.trackId).firstOrNull;
    if (track != null) state.playTrack(track);
  }

  Widget _icon(IconData icon, String tooltip, VoidCallback onPressed,
      {bool primary = false}) {
    return IconButton(
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      onPressed: onPressed,
      style: primary
          ? IconButton.styleFrom(
              backgroundColor: _green, foregroundColor: Colors.black)
          : null,
      icon: Icon(icon, size: 20, color: primary ? Colors.black : Colors.white),
    );
  }
}

class _MoreMenu extends StatelessWidget {
  const _MoreMenu({required this.share, required this.controller});

  final TikTokShare share;
  final TikTokShareController controller;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      icon: const Icon(Icons.more_vert, color: Colors.white54, size: 20),
      color: const Color(0xFF1E1E1E),
      onSelected: (value) {
        switch (value) {
          case 'open':
            launchUrl(Uri.parse(share.url),
                mode: LaunchMode.externalApplication);
          case 'edit':
            _editMusic(context, controller, share);
          case 'retry':
            controller.retry(share.id);
          case 'delete':
            controller.remove(share.id);
        }
      },
      itemBuilder: (_) => [
        if (share.caption.isNotEmpty || share.message != null)
          PopupMenuItem(
            enabled: false,
            child: Text(
              [
                if (share.caption.isNotEmpty) share.caption,
                if (share.message != null) share.message!,
              ].join('\n\n'),
              maxLines: 6,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white60, fontSize: 12),
            ),
          ),
        const PopupMenuItem(
            value: 'open',
            child:
                Text('Voir la vidéo', style: TextStyle(color: Colors.white))),
        const PopupMenuItem(
            value: 'edit',
            child: Text('Corriger la musique',
                style: TextStyle(color: Colors.white))),
        const PopupMenuItem(
            value: 'retry',
            child:
                Text('Relire la vidéo', style: TextStyle(color: Colors.white))),
        const PopupMenuItem(
            value: 'delete',
            child: Text('Retirer de la liste',
                style: TextStyle(color: Colors.white))),
      ],
    );
  }
}
