import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/track.dart';
import '../providers/app_state.dart';
import 'app_messenger.dart';

/// Choix de la playlist cible : une existante, ou une nouvelle a creer
/// ([newName] rempli).
class PlaylistChoice {
  final String? playlistId;
  final String? newName;
  const PlaylistChoice.existing(String id)
      : playlistId = id,
        newName = null;
  const PlaylistChoice.create(String name)
      : playlistId = null,
        newName = name;
}

/// Ajoute tous les [tracks] (un album entier, un titre seul...) a une
/// playlist choisie dans une petite fenetre, avec la possibilite d'en creer
/// une nouvelle sur place. Meme fenetre sur telephone et sur PC.
///
/// Retourne le nombre de titres ajoutes (0 si annule ou deja tous presents).
Future<int> addTracksToPlaylistFlow(
    BuildContext context, List<Track> tracks) async {
  if (tracks.isEmpty) {
    showAppMessage('Aucun titre de cet album sur le NAS pour l\'instant.');
    return 0;
  }
  final state = context.read<AppState>();
  final choice = await showDialog<PlaylistChoice>(
    context: context,
    builder: (ctx) => _PlaylistPickerDialog(
      playlists: [
        for (final p in state.playlists) (p.id, p.name, p.trackIds.length)
      ],
      trackCount: tracks.length,
    ),
  );
  if (choice == null) return 0;

  final String playlistId;
  final String playlistName;
  if (choice.newName != null) {
    playlistName = choice.newName!;
    playlistId = await state.createPlaylist(playlistName);
  } else {
    playlistId = choice.playlistId!;
    playlistName = state.playlists.firstWhere((p) => p.id == playlistId).name;
  }
  final added = await state.addTracksToPlaylist(playlistId, tracks);
  if (context.mounted) {
    showAppMessage(addedToPlaylistMessage(added, tracks.length, playlistName));
  }
  return added;
}

/// Message affiche apres l'ajout.
String addedToPlaylistMessage(int added, int requested, String playlistName) {
  if (added == 0) {
    return requested == 1
        ? 'Déjà dans « $playlistName »'
        : 'Ces titres sont déjà dans « $playlistName »';
  }
  final titles = '$added titre${added > 1 ? 's' : ''}';
  final skipped = requested - added;
  return skipped > 0
      ? '$titles ajouté${added > 1 ? 's' : ''} à « $playlistName » '
          '($skipped déjà présent${skipped > 1 ? 's' : ''})'
      : '$titles ajouté${added > 1 ? 's' : ''} à « $playlistName »';
}

class _PlaylistPickerDialog extends StatefulWidget {
  /// (id, nom, nombre de titres)
  final List<(String, String, int)> playlists;
  final int trackCount;

  const _PlaylistPickerDialog(
      {required this.playlists, required this.trackCount});

  @override
  State<_PlaylistPickerDialog> createState() => _PlaylistPickerDialogState();
}

class _PlaylistPickerDialogState extends State<_PlaylistPickerDialog> {
  bool _creating = false;
  final _nameController = TextEditingController();

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  void _submitNew() {
    final name = _nameController.text.trim();
    if (name.isEmpty) return;
    Navigator.pop(context, PlaylistChoice.create(name));
  }

  @override
  Widget build(BuildContext context) {
    const green = Color(0xFF1DB954);
    final title = widget.trackCount > 1
        ? 'Ajouter ${widget.trackCount} titres à une playlist'
        : 'Ajouter à une playlist';
    return AlertDialog(
      backgroundColor: const Color(0xFF1E1E1E),
      title: Text(title, style: const TextStyle(color: Colors.white)),
      content: SizedBox(
        width: 360,
        child: _creating
            ? TextField(
                controller: _nameController,
                autofocus: true,
                style: const TextStyle(color: Colors.white),
                cursorColor: green,
                decoration: const InputDecoration(
                  hintText: 'Nom de la playlist',
                  hintStyle: TextStyle(color: Colors.white38),
                  focusedBorder: UnderlineInputBorder(
                      borderSide: BorderSide(color: green)),
                ),
                onSubmitted: (_) => _submitNew(),
              )
            : ListView(
                shrinkWrap: true,
                children: [
                  ListTile(
                    leading: const Icon(Icons.add, color: green),
                    title: const Text('Nouvelle playlist',
                        style: TextStyle(color: green)),
                    onTap: () => setState(() => _creating = true),
                  ),
                  for (final (id, name, count) in widget.playlists)
                    ListTile(
                      leading:
                          const Icon(Icons.queue_music, color: Colors.white54),
                      title: Text(name,
                          style: const TextStyle(color: Colors.white)),
                      subtitle: Text('$count titre${count > 1 ? 's' : ''}',
                          style: const TextStyle(color: Colors.white54)),
                      onTap: () =>
                          Navigator.pop(context, PlaylistChoice.existing(id)),
                    ),
                ],
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler', style: TextStyle(color: Colors.white54)),
        ),
        if (_creating)
          TextButton(
            onPressed: _submitNew,
            child:
                const Text('Créer et ajouter', style: TextStyle(color: green)),
          ),
      ],
    );
  }
}
