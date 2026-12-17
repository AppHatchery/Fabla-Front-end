import 'dart:math';

/// Short, positive adjectives for names made up during onboarding.
const List<String> fruitNameAdjectives = [
  'Happy',
  'Sunny',
  'Brave',
  'Bright',
  'Calm',
  'Clever',
  'Cozy',
  'Gentle',
  'Jolly',
  'Joyful',
  'Kind',
  'Lucky',
  'Merry',
  'Mighty',
  'Bold',
  'Breezy',
  'Bubbly',
  'Cheery',
  'Friendly',
  'Glowing',
  'Hopeful',
  'Lively',
  'Peppy',
  'Playful',
  'Radiant',
  'Sparkly',
  'Sweet',
  'Swift',
  'Warm',
  'Witty',
  'Zesty',
  'Zippy',
];

/// Fruits for names made up during onboarding, kept to one short word.
const List<String> fruitNameFruits = [
  'Apple',
  'Apricot',
  'Banana',
  'Berry',
  'Cherry',
  'Coconut',
  'Fig',
  'Grape',
  'Guava',
  'Kiwi',
  'Lemon',
  'Lime',
  'Lychee',
  'Mango',
  'Melon',
  'Orange',
  'Papaya',
  'Peach',
  'Pear',
  'Plum',
  'Pineapple',
  'Raspberry',
  'Strawberry',
  'Tangerine',
];

/// A friendly name such as "Happy Banana", for a participant who leaves the
/// name field empty: a random adjective followed by a random fruit.
String randomFruitName([Random? random]) {
  final r = random ?? Random();
  final adjective = fruitNameAdjectives[r.nextInt(fruitNameAdjectives.length)];
  final fruit = fruitNameFruits[r.nextInt(fruitNameFruits.length)];
  return '$adjective $fruit';
}
