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

  group('DownloadProgressEstimator', () {
    late DateTime now;
    late DownloadProgressEstimator estimator;
    DownloadJobStatus running(String stage, {double? progress}) =>
        DownloadJobStatus(
            state: DownloadJobState.running, stage: stage, progress: progress);

    setUp(() {
      now = DateTime(2026, 12, 9, 18);
      estimator = DownloadProgressEstimator(clock: () => now);
    });

    test('en attente : pas de pourcentage (cercle)', () {
      expect(
          estimator.update(const DownloadJobStatus(
              state: DownloadJobState.queued, stage: 'queued')),
          isNull);
    });

    test(
        'avance par etapes et avec le temps, sans depasser 75 % avant '
        'les tags', () {
      expect(estimator.update(running('lidarr_searching_album')), 0.05);
      final start = estimator.update(running('spotdl_downloading'))!;
      expect(start, closeTo(0.2, 1e-9));
      now = now.add(const Duration(seconds: 45));
      final later = estimator.update(running('spotdl_downloading'))!;
      expect(later, greaterThan(start));
      now = now.add(const Duration(hours: 1));
      expect(estimator.update(running('spotdl_downloading')),
          lessThanOrEqualTo(0.75));
      expect(estimator.update(running('tagging')), 0.85);
      expect(estimator.update(running('scanning_library')), 0.93);
    });

    test('ne recule jamais', () {
      expect(estimator.update(running('tagging')), 0.85);
      expect(estimator.update(running('spotdl_downloading')), 0.85);
    });

    test('un vrai pourcentage du worker remplace l estimation', () {
      expect(estimator.update(running('spotdl_downloading', progress: 1)),
          closeTo(0.75, 1e-9));
    });
  });
}
