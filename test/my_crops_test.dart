import 'package:flutter_test/flutter_test.dart';

import '../lib/journal_home.dart';
import '../lib/my_crops.dart';

void main() {
  Map<String, dynamic> entry(String status, [String? label]) => {
        'prediction': {
          'guarded': {
            'status': status,
            'first': label == null ? null : {'label': label},
          },
        },
      };

  test('leaf state follows the newest diagnosis', () {
    expect(
        leafState([
          {'prediction': null},
          entry('shown', 'Strawberry___Leaf_scorch'),
          entry('shown', 'Strawberry___healthy'),
        ]),
        LeafState.warning);
    expect(leafState([entry('shown', 'Strawberry___healthy')]),
        LeafState.healthy);
    expect(leafState([entry('held')]), LeafState.unknown);
  });

  test('only leaves that are not healthy come back after three days', () {
    final now = DateTime(2026, 12, 7, 23);
    expect(needsRevisit(LeafState.warning, '2026-12-04', now), isTrue);
    expect(needsRevisit(LeafState.warning, '2026-12-05', now), isFalse);
    expect(needsRevisit(LeafState.healthy, '2026-12-01', now), isFalse);
  });

  test('change mark replaces the previous one and keeps the memo', () {
    final first = withChange('반점 있음', '비슷');
    final second = withChange(first, '번짐');
    expect(second, '[변화: 번짐] 반점 있음');
    expect(changeOf(second), '번짐');
    expect(changeOf('반점 있음'), isNull);
  });
}
