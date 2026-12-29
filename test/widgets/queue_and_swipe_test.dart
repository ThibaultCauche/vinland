import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:vinland/domain/queue.dart';
import 'package:vinland/models/track.dart';
import 'package:vinland/providers/app_state.dart';
import 'package:vinland/widgets/queue_list.dart';
import 'package:vinland/widgets/swipe_to_queue.dart';

import '../fakes/fake_player_engine.dart';

class _State extends ChangeNotifier implements AppState {
  final play = PlayQueue();

  @override
  void addToQueue(Track track) => play.add(track);

  @override
  void clearChosenQueue() {
    play.clearChosen();
    notifyListeners();
  }

  @override
  void reorderQueue(int oldIndex, int newIndex, {bool? chosen}) {
    play.reorder(oldIndex, newIndex, chosen: chosen);
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final a = fakeTrack('a'), b = fakeTrack('b'), c = fakeTrack('c');
  final d = fakeTrack('d'), e = fakeTrack('e');
  late _State state;
  setUp(() => state = _State());

  Future<void> show(WidgetTester tester, Widget child) =>
      tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
          value: state, child: MaterialApp(home: Scaffold(body: child))));

  group('glisser un titre', () {
    // Comme la bibliotheque : une liste de titres dans un onglet.
    Widget tabs({void Function()? onTap}) => DefaultTabController(
          length: 2,
          child: TabBarView(children: [
            ListView(children: [
              SwipeToQueue(
                  track: a,
                  child: ListTile(title: const Text('A'), onTap: onTap)),
            ]),
            const Text('onglet 2'),
          ]),
        );

    testWidgets('vers la droite : a la file, une seule fois', (tester) async {
      var taps = 0;
      await show(tester, tabs(onTap: () => taps++));
      await tester.drag(find.text('A'), const Offset(200, 0));
      await tester.pumpAndSettle();
      expect(state.play.upcoming, [a]);
      expect(taps, 0);
      expect(tester.getTopLeft(find.byType(ListTile)).dx, 0,
          reason: 'la ligne revient a sa place');
      await tester.tap(find.text('A'));
      expect(taps, 1);
    });

    testWidgets('un petit glissement n\'ajoute rien', (tester) async {
      await show(tester, tabs());
      await tester.drag(find.text('A'), const Offset(60, 0));
      await tester.pumpAndSettle();
      expect(state.play.upcoming, isEmpty);
    });

    testWidgets('vers la gauche : change toujours d\'onglet', (tester) async {
      await show(tester, tabs());
      await tester.drag(find.text('A'), const Offset(-600, 0));
      await tester.pumpAndSettle();
      expect(find.text('onglet 2'), findsOneWidget);
      expect(state.play.upcoming, isEmpty);
    });
  });

  group('file en deux parties', () {
    Future<void> showQueue(WidgetTester tester) => show(
        tester,
        Consumer<AppState>(
          builder: (_, __, ___) => QueueReorderableList(
            queue: state.play.upcoming,
            chosenCount: state.play.chosenCount,
            itemBuilder: (_, track, i, listIndex) => ListTile(
              title: Text(track.id),
              trailing: ReorderableDragStartListener(
                  index: listIndex, child: Text('poignee ${track.id}')),
            ),
          ),
        ));

    setUp(() {
      state.play.start(a, [a, b, c], shuffled: false);
      state.play
        ..add(d)
        ..add(e); // d e | b c
    });

    testWidgets('deux intertitres, « Vider » garde la suite', (tester) async {
      await showQueue(tester);
      expect(find.text('Ta file d\'attente (2)'), findsOneWidget);
      expect(find.text('Suite automatique (2)'), findsOneWidget);
      await tester.tap(find.text('Vider'));
      await tester.pumpAndSettle();
      expect(state.play.upcoming, [b, c]);
      expect(find.textContaining('Ta file'), findsNothing);
      expect(find.text('Suite automatique (2)'), findsOneWidget);
    });

    testWidgets('glisser un titre automatique au-dessus de l\'intertitre',
        (tester) async {
      await showQueue(tester);
      final from = tester.getCenter(find.text('poignee b'));
      final to = tester.getCenter(find.text('Suite automatique (2)'));
      final gesture = await tester.startGesture(from);
      await tester.pump(const Duration(milliseconds: 50));
      await gesture.moveBy(const Offset(0, -20));
      await tester.pump(const Duration(milliseconds: 300));
      await gesture.moveTo(to);
      await tester.pump(const Duration(milliseconds: 300));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(state.play.upcoming, [d, e, b, c]);
      expect(state.play.chosenCount, 3);
    });

    test('positions traduites avec l\'intertitre', () {
      // d e | b c : liste affichee 0 1 [2] 3 4
      expect(queueMove(3, 2, divider: 2), (from: 2, to: 2, chosen: true));
      expect(queueMove(1, 2, divider: 2), (from: 1, to: 1, chosen: false));
      expect(queueMove(0, 1, divider: 2), (from: 0, to: 1, chosen: true));
      expect(queueMove(4, 3, divider: 2), (from: 3, to: 2, chosen: false));
      expect(queueMove(1, 0), (from: 1, to: 0, chosen: null));
    });
  });
}
