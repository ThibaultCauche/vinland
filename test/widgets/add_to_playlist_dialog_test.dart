import 'package:flutter_test/flutter_test.dart';
import 'package:vinland/widgets/add_to_playlist_dialog.dart';

void main() {
  test('message apres ajout d un album entier', () {
    expect(addedToPlaylistMessage(12, 12, 'Soirée'),
        '12 titres ajoutés à « Soirée »');
    expect(
        addedToPlaylistMessage(1, 1, 'Soirée'), '1 titre ajouté à « Soirée »');
    expect(addedToPlaylistMessage(10, 12, 'Soirée'),
        '10 titres ajoutés à « Soirée » (2 déjà présents)');
    expect(addedToPlaylistMessage(0, 12, 'Soirée'),
        'Ces titres sont déjà dans « Soirée »');
    expect(addedToPlaylistMessage(0, 1, 'Soirée'), 'Déjà dans « Soirée »');
  });
}
