import 'alias_detection.dart';
import 'zzz_characters.dart';

/// Playable heroes in Deadlock.
///
/// Mirrors the roster files of the other games. The ids are GameBanana's
/// subcategory names slugged, so a marketplace mod tagged "Grey Talon" maps
/// onto `grey_talon` without a second table.
///
/// Icons live in `packs/deadlock/characters_deadlock/<id>.png`. Valve's hero art sits
/// in the game's VPKs as compiled textures, so GameBanana's 40x40 category
/// icons are no help; `scripts/fetch_deadlock_icons.py` pulls the same
/// portraits Valve uses in the hero picker and squares them off. Rerun it
/// after adding a hero here.
const List<CharacterData> deadlockCharactersData = [
  CharacterData(id: 'abrams', displayName: 'Abrams', assetName: 'abrams'),
  CharacterData(id: 'apollo', displayName: 'Apollo', assetName: 'apollo'),
  CharacterData(id: 'baba', displayName: 'Baba', assetName: 'baba'),
  CharacterData(id: 'bebop', displayName: 'Bebop', assetName: 'bebop'),
  CharacterData(id: 'billy', displayName: 'Billy', assetName: 'billy'),
  CharacterData(id: 'calico', displayName: 'Calico', assetName: 'calico'),
  CharacterData(id: 'celeste', displayName: 'Celeste', assetName: 'celeste'),
  CharacterData(id: 'deadman_danny', displayName: 'Deadman Danny', assetName: 'deadman_danny'),
  CharacterData(id: 'doorman', displayName: 'Doorman', assetName: 'doorman'),
  CharacterData(id: 'drifter', displayName: 'Drifter', assetName: 'drifter'),
  CharacterData(id: 'dynamo', displayName: 'Dynamo', assetName: 'dynamo'),
  CharacterData(id: 'graves', displayName: 'Graves', assetName: 'graves'),
  CharacterData(id: 'grey_talon', displayName: 'Grey Talon', assetName: 'grey_talon'),
  CharacterData(id: 'haze', displayName: 'Haze', assetName: 'haze'),
  CharacterData(id: 'holliday', displayName: 'Holliday', assetName: 'holliday'),
  CharacterData(id: 'infernus', displayName: 'Infernus', assetName: 'infernus'),
  CharacterData(id: 'ivy', displayName: 'Ivy', assetName: 'ivy'),
  CharacterData(id: 'kelvin', displayName: 'Kelvin', assetName: 'kelvin'),
  CharacterData(id: 'lady_geist', displayName: 'Lady Geist', assetName: 'lady_geist'),
  CharacterData(id: 'lash', displayName: 'Lash', assetName: 'lash'),
  CharacterData(id: 'mcginnis', displayName: 'McGinnis', assetName: 'mcginnis'),
  CharacterData(id: 'mina', displayName: 'Mina', assetName: 'mina'),
  CharacterData(id: 'mirage', displayName: 'Mirage', assetName: 'mirage'),
  CharacterData(id: 'mo_krill', displayName: 'Mo & Krill', assetName: 'mo_krill'),
  CharacterData(id: 'nurse_harrow', displayName: 'Nurse Harrow', assetName: 'nurse_harrow'),
  CharacterData(id: 'paige', displayName: 'Paige', assetName: 'paige'),
  CharacterData(id: 'paradox', displayName: 'Paradox', assetName: 'paradox'),
  CharacterData(id: 'pocket', displayName: 'Pocket', assetName: 'pocket'),
  CharacterData(id: 'ratking', displayName: 'RatKing', assetName: 'ratking'),
  CharacterData(id: 'rem', displayName: 'Rem', assetName: 'rem'),
  CharacterData(id: 'seven', displayName: 'Seven', assetName: 'seven'),
  CharacterData(id: 'shiv', displayName: 'Shiv', assetName: 'shiv'),
  CharacterData(id: 'silver', displayName: 'Silver', assetName: 'silver'),
  CharacterData(id: 'sinclair', displayName: 'Sinclair', assetName: 'sinclair'),
  CharacterData(id: 'solomon', displayName: 'Solomon', assetName: 'solomon'),
  CharacterData(id: 'venator', displayName: 'Venator', assetName: 'venator'),
  CharacterData(id: 'victor', displayName: 'Victor', assetName: 'victor'),
  CharacterData(id: 'vindicta', displayName: 'Vindicta', assetName: 'vindicta'),
  CharacterData(id: 'violet', displayName: 'Violet', assetName: 'violet'),
  CharacterData(id: 'viscous', displayName: 'Viscous', assetName: 'viscous'),
  CharacterData(id: 'vyper', displayName: 'Vyper', assetName: 'vyper'),
  CharacterData(id: 'warden', displayName: 'Warden', assetName: 'warden'),
  CharacterData(id: 'wraith', displayName: 'Wraith', assetName: 'wraith'),
  CharacterData(id: 'yamato', displayName: 'Yamato', assetName: 'yamato'),
];

const List<String> deadlockCharacters = [
  'abrams', 'apollo', 'baba', 'bebop', 'billy', 'calico', 'celeste',
  'deadman_danny', 'doorman', 'drifter', 'dynamo', 'graves', 'grey_talon',
  'haze', 'holliday', 'infernus', 'ivy', 'kelvin', 'lady_geist', 'lash',
  'mcginnis', 'mina', 'mirage', 'mo_krill', 'nurse_harrow', 'paige',
  'paradox', 'pocket', 'ratking', 'rem', 'seven', 'shiv', 'silver',
  'sinclair', 'solomon', 'venator', 'victor', 'vindicta', 'violet',
  'viscous', 'vyper', 'warden', 'wraith', 'yamato',
];

/// Name fragments that identify a hero in a mod folder name.
///
/// Longer aliases come first so "Grey Talon" is not claimed by a hero whose
/// name is a substring of it.
const Map<String, List<String>> deadlockCharacterAliases = {
  'deadman_danny': ['deadman danny', 'danny'],
  'nurse_harrow': ['nurse harrow', 'harrow'],
  'grey_talon': ['grey talon', 'talon'],
  'lady_geist': ['lady geist', 'geist'],
  'mo_krill': ['mo & krill', 'mo krill', 'krill'],
  'holliday': ['holliday'],
  'infernus': ['infernus'],
  'mcginnis': ['mcginnis'],
  'sinclair': ['sinclair'],
  'vindicta': ['vindicta', 'dicta'],
  'celeste': ['celeste'],
  'doorman': ['doorman'],
  'drifter': ['drifter'],
  'paradox': ['paradox'],
  'ratking': ['ratking'],
  'solomon': ['solomon'],
  'venator': ['venator'],
  'viscous': ['viscous'],
  'abrams': ['abrams'],
  'apollo': ['apollo'],
  'calico': ['calico'],
  'dynamo': ['dynamo'],
  'graves': ['graves'],
  'kelvin': ['kelvin'],
  'mirage': ['mirage'],
  'pocket': ['pocket'],
  'silver': ['silver'],
  'victor': ['victor'],
  'violet': ['violet'],
  'warden': ['warden'],
  'wraith': ['wraith'],
  'yamato': ['yamato'],
  'bebop': ['bebop'],
  'billy': ['billy'],
  'paige': ['paige'],
  'seven': ['seven'],
  'vyper': ['vyper'],
  'baba': ['baba'],
  'haze': ['haze'],
  'lash': ['lash'],
  'mina': ['mina'],
  'shiv': ['shiv'],
  'ivy': ['ivy'],
  'rem': ['rem'],
};

String getDeadlockCharacterDisplayName(String id) {
  final character = deadlockCharactersData.firstWhere(
    (char) => char.id == id.toLowerCase(),
    orElse: () => CharacterData(id: id, displayName: id, assetName: id),
  );
  return character.displayName;
}

/// Finds the hero a mod belongs to from its folder name.
String? detectDeadlockCharacter(String modName) {
  final onto = modName.split(_ontoHero).last;
  return detectByAliases(onto, deadlockCharacterAliases) ??
      detectByAliases(modName, deadlockCharacterAliases);
}

/// What stands before the hero in "Feys from Silver Palace over Nurse Harrow".
/// The part in front of it can hold the name of another hero.
final RegExp _ontoHero = RegExp(
  r'[\s_\-]+(?:over|as|replaces)[\s_\-]+',
  caseSensitive: false,
);
