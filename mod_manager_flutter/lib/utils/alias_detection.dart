/// How much of a word an alias has to own before it counts as that character.
///
/// Mod folders glue words together - `baronessmina`, `silverbase`,
/// `variationgeistcombined` - so matching whole words only filed most of a
/// real library under unknown. How far a match may reach into a word depends
/// on how distinctive the alias is:
///
/// * five letters or more is unmistakable, so it matches anywhere in a word;
/// * four letters must sit at the start or the end of one, which still takes
///   `minaheels` and `baronessmina` while leaving `sparxie main` alone;
/// * three letters have to be the whole word, because "rem" would otherwise
///   claim every remaster and "ivy" every ivory.
RegExp _aliasPattern(String alias) {
  if (alias.isEmpty) {
    throw ArgumentError.value(alias, 'alias', 'must not be empty');
  }
  if (alias != alias.toLowerCase()) {
    // Names are lowercased before matching, so this alias could never hit.
    throw ArgumentError.value(alias, 'alias', 'must be lowercase');
  }

  final body = RegExp.escape(alias);

  if (alias.length >= 5) return RegExp(body);
  if (alias.length == 4) {
    return RegExp('(?:(?<![a-z0-9])$body|$body(?![a-z0-9]))');
  }

  return RegExp('(?<![a-z0-9])$body(?![a-z0-9])');
}

/// Finds the roster id a mod belongs to from its folder name.
///
/// Earliest match wins and a longer alias breaks a tie at the same position,
/// so "Yamato remodel" stays with Yamato. No match returns null and the mod
/// lands in the unknown bucket instead of under a wrong character.
String? detectByAliases(String modName, Map<String, List<String>> aliases) {
  if (aliases.isEmpty) {
    throw ArgumentError.value(aliases, 'aliases', 'must not be empty');
  }

  final normalized = modName.toLowerCase().replaceAll(RegExp(r'[_\-]+'), ' ');
  if (normalized.trim().isEmpty) return null;

  String? bestId;
  var bestIndex = -1;
  var bestLength = 0;

  for (final entry in aliases.entries) {
    for (final alias in entry.value) {
      final match = _aliasPattern(alias).firstMatch(normalized);
      if (match == null) continue;

      final index = match.start;
      final isEarlier = bestId == null || index < bestIndex;
      final isLongerAtSamePosition =
          index == bestIndex && alias.length > bestLength;

      if (isEarlier || isLongerAtSamePosition) {
        bestId = entry.key;
        bestIndex = index;
        bestLength = alias.length;
      }
    }
  }

  return bestId;
}
