// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/results.dart';

void main() {
  testWidgets('held diagnosis can open the catalog from its top candidate',
      (tester) async {
    var openedCatalog = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PredictionView(
            result: {
              'guarded': {
                'status': 'held',
                'message': '첫 후보 점수가 낮아요.',
                'candidates': [
                  {
                    'label': 'Strawberry___healthy',
                    'name': '딸기 건강한 잎',
                    'score': 0.582,
                  },
                ],
              },
            },
            onCatalog: () => openedCatalog = true,
          ),
        ),
      ),
    );

    await tester.tap(find.text('병해 도감에서 보기'));
    await tester.pump();

    expect(openedCatalog, isTrue);
  });
}
