import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:vinland/controllers/tiktok_share_controller.dart';
import 'package:vinland/domain/tiktok_share.dart';
import 'package:vinland/providers/app_state.dart';
import 'package:vinland/screens/tiktok_shares_screen.dart';
import 'package:vinland/services/tiktok/tiktok_video.dart';
import 'package:vinland/theme/mobile_theme.dart';
import 'package:vinland/theme/solid_color_effect.dart';

import '../fakes/fake_app_state.dart';
import '../fakes/fake_screen_deps.dart';

class _Library extends ChangeNotifier implements TikTokLibrary {
  @override
  bool get isReady => true;
  @override
  String? get accountName => 'moi';
  @override
  Future<String?> findTrack(String artist, String title) async => null;
  @override
  Future<void> ensureLiked(String trackId) async {}
  @override
  Future<String?> adoptDownloadedTrack(String artist, String title) async =>
      null;
}

class _State extends FakeAppState {
  _State() : super(FakeLibrary());

  @override
  MobileThemeMode get mobileThemeMode => MobileThemeMode.solid;
  @override
  Color get mobileThemeColor => const Color(0xFF121212);
  @override
  SolidColorEffect get mobileSolidEffect => SolidColorEffect.values.first;
}

class _Store implements TikTokShareStore {
  @override
  Future<List<TikTokShare>> load(String account) async => [];
  @override
  Future<void> save(String account, List<TikTokShare> shares) async {}
}

void main() {
  testWidgets('liste vide puis proposition a valider', (tester) async {
    final controller = TikTokShareController(
      library: _Library(),
      lookup: (_) async => const TikTokVideoInfo(
          caption: 'légende',
          author: 'dj',
          musicTitle: 'Titre',
          musicArtist: 'Artiste'),
      searchCandidate: (a, t) async =>
          const TikTokCandidate(title: 'Titre', artist: 'Artiste'),
      worker: FakeDownloadWorker(),
      store: _Store(),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AppState>.value(value: _State()),
        ChangeNotifierProvider.value(value: controller),
      ],
      child: const MaterialApp(home: TikTokSharesScreen()),
    ));
    await tester.pump();
    expect(find.text('Aucune vidéo partagée pour l\'instant'), findsOneWidget);

    await controller.addFromText('https://vm.tiktok.com/ZMabc/');
    for (var i = 0; i < 5; i++) {
      await tester.pump();
    }

    expect(find.text('Titre – Artiste'), findsOneWidget);
    // Carte compacte : etat court, boutons en icones (infobulles).
    expect(find.text('À valider'), findsOneWidget);
    expect(find.byTooltip('Télécharger'), findsOneWidget);
    expect(find.byTooltip('Corriger la musique'), findsOneWidget);
    expect(find.text('Télécharger'), findsNothing);
  });
}
