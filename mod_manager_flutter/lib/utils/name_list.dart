/// [names] as they read in a sentence: "A", "A and B", "A, B and C". Of more
/// than [most] only the first ones are named.
String inWords(List<String> names, {int most = 4}) {
  if (names.isEmpty) throw ArgumentError.value(names, 'names');
  if (most < 1) throw ArgumentError.value(most, 'most');
  if (names.length == 1) return names.single;
  if (names.length <= most) {
    return '${names.take(names.length - 1).join(', ')} and ${names.last}';
  }
  return '${names.take(most).join(', ')} and ${names.length - most} more';
}
