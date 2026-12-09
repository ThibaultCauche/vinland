import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vinland/services/download_worker_service.dart';
import 'package:vinland/widgets/download_button.dart';

Widget _icon(DownloadUiState? state) => MaterialApp(
      home: Scaffold(
        body: Center(
          child: DownloadStateIcon(
            state: state,
            showDownloadButton: true,
            onDownloadTap: () {},
          ),
        ),
      ),
    );

void main() {
  group('DownloadJobStatus.fromJson lit le pourcentage du worker', () {
    test('nombre ou texte de 0 a 100', () {
      expect(
          DownloadJobStatus.fromJson({'status': 'running', 'progress': 42})
              .progress,
          0.42);
      expect(
          DownloadJobStatus.fromJson({'status': 'running', 'progress': '7.5'})
              .progress,
          closeTo(0.075, 1e-9));
      expect(
          DownloadJobStatus.fromJson({'status': 'running', 'progress': 250})
              .progress,
          1.0);
    });

    test('absent ou illisible : inconnu (worker plus ancien)', () {
      expect(
          DownloadJobStatus.fromJson({'status': 'running'}).progress, isNull);
      expect(
          DownloadJobStatus.fromJson({'status': 'running', 'progress': 'x'})
              .progress,
          isNull);
    });
  });

  test('l egalite ne depend pas du pourcentage', () {
    expect(DownloadUiState.progress(0.3), DownloadUiState.downloading);
    expect(DownloadUiState.progress(null), isNot(DownloadUiState.failed));
  });

  testWidgets('en attente : cercle qui tourne, sans pourcentage',
      (tester) async {
    await tester.pumpWidget(_icon(DownloadUiState.downloading));
    final spinner = tester.widget<CircularProgressIndicator>(
        find.byType(CircularProgressIndicator));
    expect(spinner.value, isNull);
    expect(find.textContaining('%'), findsNothing);
  });

  testWidgets('en telechargement : anneau rempli et pourcentage',
      (tester) async {
    await tester.pumpWidget(_icon(DownloadUiState.progress(0.42)));
    final ring = tester.widget<CircularProgressIndicator>(
        find.byType(CircularProgressIndicator));
    expect(ring.value, 0.42);
    expect(find.text('42 %'), findsOneWidget);
  });
}
