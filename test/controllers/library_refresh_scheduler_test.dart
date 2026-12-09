import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vinland/controllers/library_refresh_scheduler.dart';

void main() {
  test('likes faits sur un autre appareil : resynchro toutes les 5 min', () {
    fakeAsync((async) {
      var syncs = 0;
      final scheduler = LibraryRefreshScheduler(
        refresh: () async => syncs++,
        canRefresh: () => true,
        clock: () => async.getClock(DateTime(2026)).now(),
      )
        ..markSynced()
        ..start();

      async.elapse(const Duration(minutes: 4));
      expect(syncs, 0);
      async.elapse(const Duration(minutes: 1));
      expect(syncs, 1);
      async.elapse(const Duration(minutes: 10));
      expect(syncs, 3);
      scheduler.dispose();
      async.elapse(const Duration(minutes: 10));
      expect(syncs, 3);
    });
  });

  test('retour au premier plan : synchro, sauf si la derniere est recente', () {
    fakeAsync((async) {
      var syncs = 0;
      final scheduler = LibraryRefreshScheduler(
        refresh: () async => syncs++,
        canRefresh: () => true,
        clock: () => async.getClock(DateTime(2026)).now(),
      )..markSynced();

      async.elapse(const Duration(seconds: 30));
      scheduler.onResumed();
      async.flushMicrotasks();
      expect(syncs, 0, reason: 'synchro du lancement il y a 30 s');

      async.elapse(const Duration(minutes: 2));
      scheduler.onResumed();
      async.flushMicrotasks();
      expect(syncs, 1);
    });
  });

  test('NAS injoignable ou synchro deja en cours : on attend', () {
    fakeAsync((async) {
      var syncs = 0;
      var reachable = false;
      final scheduler = LibraryRefreshScheduler(
        refresh: () async => syncs++,
        canRefresh: () => reachable,
        clock: () => async.getClock(DateTime(2026)).now(),
      );
      scheduler.onResumed();
      async.flushMicrotasks();
      expect(syncs, 0);
      reachable = true;
      scheduler.onResumed();
      async.flushMicrotasks();
      expect(syncs, 1);
    });
  });

  test('pas deux synchros en meme temps', () {
    fakeAsync((async) {
      var started = 0;
      final scheduler = LibraryRefreshScheduler(
        refresh: () async {
          started++;
          await Future<void>.delayed(const Duration(minutes: 3));
        },
        canRefresh: () => true,
        clock: () => async.getClock(DateTime(2026)).now(),
      );
      scheduler.onResumed();
      async.elapse(const Duration(seconds: 1));
      scheduler.onResumed();
      async.elapse(const Duration(minutes: 5));
      expect(started, 1);
    });
  });
}
