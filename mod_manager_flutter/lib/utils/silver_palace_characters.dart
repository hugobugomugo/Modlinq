import 'alias_detection.dart';
import 'zzz_characters.dart';

/// Playable characters in Silver Palace.
///
/// The ids are GameBanana's Skins subcategory names (category 52707) slugged,
/// so a marketplace mod tagged "Captain Kaboom" maps onto `captain_kaboom`
/// without a second table.
///
/// Icons live in `packs/sp/characters_sp/<id>.png`: each subcategory's
/// `_sIconUrl` from GameBanana. They are 40x40; no source with larger square
/// portraits for all twenty existed when this was written.
const List<CharacterData> silverPalaceCharactersData = [
  CharacterData(id: 'alf', displayName: 'Alf', assetName: 'alf'),
  CharacterData(id: 'argos', displayName: 'Argos', assetName: 'argos'),
  CharacterData(id: 'bentham', displayName: 'Bentham', assetName: 'bentham'),
  CharacterData(
    id: 'captain_kaboom',
    displayName: 'Captain Kaboom',
    assetName: 'captain_kaboom',
  ),
  CharacterData(id: 'cinderella', displayName: 'Cinderella', assetName: 'cinderella'),
  CharacterData(id: 'cordelia', displayName: 'Cordelia', assetName: 'cordelia'),
  CharacterData(id: 'cynthia_ii', displayName: 'Cynthia II', assetName: 'cynthia_ii'),
  CharacterData(id: 'feys', displayName: 'Feys', assetName: 'feys'),
  CharacterData(id: 'firtho', displayName: 'Firtho', assetName: 'firtho'),
  CharacterData(id: 'gratia', displayName: 'Gratia', assetName: 'gratia'),
  CharacterData(id: 'grimm', displayName: 'Grimm', assetName: 'grimm'),
  CharacterData(id: 'gucia', displayName: 'Gucia', assetName: 'gucia'),
  CharacterData(id: 'hugin', displayName: 'Hugin', assetName: 'hugin'),
  CharacterData(id: 'lorin', displayName: 'Lorin', assetName: 'lorin'),
  CharacterData(id: 'morgane', displayName: 'Morgane', assetName: 'morgane'),
  CharacterData(id: 'munin', displayName: 'Munin', assetName: 'munin'),
  CharacterData(id: 'red_rose', displayName: 'Red Rose', assetName: 'red_rose'),
  CharacterData(id: 'skink', displayName: 'Skink', assetName: 'skink'),
  CharacterData(id: 'susan', displayName: 'Susan', assetName: 'susan'),
  CharacterData(id: 'tinsley', displayName: 'Tinsley', assetName: 'tinsley'),
];

const List<String> silverPalaceCharacters = [
  'alf', 'argos', 'bentham', 'captain_kaboom', 'cinderella', 'cordelia',
  'cynthia_ii', 'feys', 'firtho', 'gratia', 'grimm', 'gucia', 'hugin',
  'lorin', 'morgane', 'munin', 'red_rose', 'skink', 'susan', 'tinsley',
];

/// Name fragments that identify a character in a mod folder name.
///
/// Mod names are lowercased and `_` / `-` turned into spaces before matching,
/// so "Red_Rose" is caught by "red rose" and "RedRose" by "redrose".
const Map<String, List<String>> silverPalaceCharacterAliases = {
  'alf': ['alf'],
  'argos': ['argos'],
  'bentham': ['bentham'],
  'captain_kaboom': ['captainkaboom', 'captain kaboom', 'kaboom'],
  'cinderella': ['cinderella'],
  'cordelia': ['cordelia'],
  'cynthia_ii': ['cynthia'],
  'feys': ['feys'],
  'firtho': ['firtho'],
  'gratia': ['gratia'],
  'grimm': ['grimm'],
  'gucia': ['gucia'],
  'hugin': ['hugin'],
  'lorin': ['lorin'],
  'morgane': ['morgane'],
  'munin': ['munin'],
  'red_rose': ['redrose', 'red rose'],
  'skink': ['skink'],
  'susan': ['susan'],
  'tinsley': ['tinsley'],
};

String getSilverPalaceCharacterDisplayName(String id) {
  final wanted = id.toLowerCase();
  for (final character in silverPalaceCharactersData) {
    if (character.id == wanted) return character.displayName;
  }
  return id;
}

/// Finds the character a mod belongs to from its folder name.
String? detectSilverPalaceCharacter(String modName) =>
    detectByAliases(modName, silverPalaceCharacterAliases);
