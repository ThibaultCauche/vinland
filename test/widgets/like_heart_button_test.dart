import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vinland/widgets/like_heart_button.dart';

void main() {
  testWidgets('apres un super-like, le tap suivant n\'est plus avale',
      (tester) async {
    final calls = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: Material(
        child: Center(
          child: LikeHeartButton(
            liked: true,
            superLiked: false,
            onTap: () => calls.add('like'),
            onLongPress: () => calls.add('super'),
          ),
        ),
      ),
    ));
    await tester.longPress(find.byType(LikeHeartButton));
    await tester.pumpAndSettle();
    expect(calls, ['super'], reason: 'un appui long ne like pas en plus');
    await tester.tap(find.byType(LikeHeartButton));
    await tester.pumpAndSettle();
    expect(calls, ['super', 'like']);
  });
}
