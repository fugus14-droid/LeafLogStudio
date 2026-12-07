import 'package:flutter_test/flutter_test.dart';

import '../lib/journal_editor.dart';
import '../lib/results.dart';

void main() {
  test('place choices are limited to facilities supporting the selected crop',
      () {
    final farms = [
      {
        'id': 'campus',
        'units': [
          {
            'id': 'strawberry-house',
            'supported_crops': ['딸기']
          },
          {
            'id': 'tomato-house',
            'supported_crops': ['토마토']
          },
        ],
      },
      {
        'id': 'naju',
        'units': [
          {
            'id': 'grape-field',
            'supported_crops': ['포도']
          },
        ],
      },
    ];

    final strawberryFarms = farmsForCrop(farms, '딸기');

    expect(strawberryFarms.map((farm) => farm['id']), ['campus']);
    expect(objects(strawberryFarms.single['units']).single['id'],
        'strawberry-house');
    expect(farmsForCrop(farms, ''), hasLength(2));
  });
}
