import 'dart:math';

import 'package:audio_diaries_flutter/core/utils/fruit_name.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('randomFruitName', () {
    test('is an adjective followed by a fruit', () {
      for (var seed = 0; seed < 200; seed++) {
        final parts = randomFruitName(Random(seed)).split(' ');
        expect(parts, hasLength(2));
        expect(fruitNameAdjectives, contains(parts[0]));
        expect(fruitNameFruits, contains(parts[1]));
      }
    });

    test('the same seed gives the same name', () {
      expect(randomFruitName(Random(7)), randomFruitName(Random(7)));
    });

    test('mixes adjectives and fruits freely', () {
      final names = {for (var s = 0; s < 500; s++) randomFruitName(Random(s))};
      final adjectives = names.map((n) => n.split(' ')[0]).toSet();
      final fruits = names.map((n) => n.split(' ')[1]).toSet();
      expect(adjectives.length, greaterThan(fruitNameAdjectives.length ~/ 2));
      expect(fruits.length, greaterThan(fruitNameFruits.length ~/ 2));
    });

    test('works without a Random', () {
      expect(randomFruitName(), matches(RegExp(r'^[A-Z][a-z]+ [A-Z][a-z]+$')));
    });
  });

  group('word lists', () {
    test('every word is one short, capitalised word', () {
      for (final word in [...fruitNameAdjectives, ...fruitNameFruits]) {
        expect(word, matches(RegExp(r'^[A-Z][a-z]+$')), reason: word);
        expect(word.length, lessThanOrEqualTo(10), reason: word);
      }
    });

    test('no duplicates', () {
      expect(fruitNameAdjectives.toSet(), hasLength(fruitNameAdjectives.length));
      expect(fruitNameFruits.toSet(), hasLength(fruitNameFruits.length));
    });

    test('there is plenty of variety', () {
      expect(fruitNameAdjectives.length * fruitNameFruits.length,
          greaterThan(500));
    });
  });
}
