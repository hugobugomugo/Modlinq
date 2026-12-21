import 'zzz_characters.dart';

/// Playable operators in Arknights: Endfield.
///
/// The ids are GameBanana's Skins > Operators subcategory names (category
/// 42770) slugged, so a marketplace mod filed under "Zhuang Fangyi" maps onto
/// `zhuang_fangyi` without a second table.
///
/// Icons live in `packs/endfield/characters_endfield/<id>.png`: each
/// subcategory's `_sIconUrl` from GameBanana.
const List<CharacterData> endfieldCharactersData = [
  CharacterData(id: 'akekuri', displayName: 'Akekuri', assetName: 'akekuri'),
  CharacterData(id: 'alesh', displayName: 'Alesh', assetName: 'alesh'),
  CharacterData(id: 'antal', displayName: 'Antal', assetName: 'antal'),
  CharacterData(id: 'arcane', displayName: 'Arcane', assetName: 'arcane'),
  CharacterData(id: 'arclight', displayName: 'Arclight', assetName: 'arclight'),
  CharacterData(id: 'ardelia', displayName: 'Ardelia', assetName: 'ardelia'),
  CharacterData(id: 'argent_flow', displayName: 'Argent Flow', assetName: 'argent_flow'),
  CharacterData(id: 'avywenna', displayName: 'Avywenna', assetName: 'avywenna'),
  CharacterData(id: 'camille', displayName: 'Camille', assetName: 'camille'),
  CharacterData(id: 'catcher', displayName: 'Catcher', assetName: 'catcher'),
  CharacterData(id: 'chen_qianyu', displayName: 'Chen Qianyu', assetName: 'chen_qianyu'),
  CharacterData(id: 'da_pan', displayName: 'Da Pan', assetName: 'da_pan'),
  CharacterData(id: 'ember', displayName: 'Ember', assetName: 'ember'),
  CharacterData(
    id: 'endministrator_f',
    displayName: 'Endministrator (F)',
    assetName: 'endministrator_f',
  ),
  CharacterData(
    id: 'endministrator_m',
    displayName: 'Endministrator (M)',
    assetName: 'endministrator_m',
  ),
  CharacterData(id: 'estella', displayName: 'Estella', assetName: 'estella'),
  CharacterData(id: 'fluorite', displayName: 'Fluorite', assetName: 'fluorite'),
  CharacterData(id: 'gilberta', displayName: 'Gilberta', assetName: 'gilberta'),
  CharacterData(id: 'kay', displayName: 'Kay', assetName: 'kay'),
  CharacterData(id: 'laevatain', displayName: 'Laevatain', assetName: 'laevatain'),
  CharacterData(id: 'last_rite', displayName: 'Last Rite', assetName: 'last_rite'),
  CharacterData(id: 'lifeng', displayName: 'Lifeng', assetName: 'lifeng'),
  CharacterData(id: 'liino', displayName: 'Liino', assetName: 'liino'),
  CharacterData(id: 'mi_fu', displayName: 'Mi Fu', assetName: 'mi_fu'),
  CharacterData(id: 'mimino', displayName: 'Mimino', assetName: 'mimino'),
  CharacterData(id: 'perlica', displayName: 'Perlica', assetName: 'perlica'),
  CharacterData(id: 'pogranichnik', displayName: 'Pogranichnik', assetName: 'pogranichnik'),
  CharacterData(id: 'purrchena', displayName: 'Purrchena', assetName: 'purrchena'),
  CharacterData(id: 'rossi', displayName: 'Rossi', assetName: 'rossi'),
  CharacterData(id: 'si', displayName: 'Si', assetName: 'si'),
  CharacterData(id: 'snowshine', displayName: 'Snowshine', assetName: 'snowshine'),
  CharacterData(id: 'tangtang', displayName: 'Tangtang', assetName: 'tangtang'),
  CharacterData(id: 'typhoeus', displayName: 'Typhoeus', assetName: 'typhoeus'),
  CharacterData(id: 'wulfgard', displayName: 'Wulfgard', assetName: 'wulfgard'),
  CharacterData(id: 'xaihi', displayName: 'Xaihi', assetName: 'xaihi'),
  CharacterData(id: 'yvonne', displayName: 'Yvonne', assetName: 'yvonne'),
  CharacterData(id: 'zhuang_fangyi', displayName: 'Zhuang Fangyi', assetName: 'zhuang_fangyi'),
];

const List<String> endfieldCharacters = [
  'akekuri', 'alesh', 'antal', 'arcane', 'arclight', 'ardelia', 'argent_flow',
  'avywenna', 'camille', 'catcher', 'chen_qianyu', 'da_pan', 'ember',
  'endministrator_f', 'endministrator_m', 'estella', 'fluorite', 'gilberta',
  'kay', 'laevatain', 'last_rite', 'lifeng', 'liino', 'mi_fu', 'mimino',
  'perlica', 'pogranichnik', 'purrchena', 'rossi', 'si', 'snowshine',
  'tangtang', 'typhoeus', 'wulfgard', 'xaihi', 'yvonne', 'zhuang_fangyi',
];

String getEndfieldCharacterDisplayName(String id) {
  if (id.isEmpty) return id;
  if (endfieldCharactersData.length != endfieldCharacters.length) {
    throw StateError('Endfield roster lists disagree');
  }
  final wanted = id.toLowerCase();
  for (final character in endfieldCharactersData) {
    if (character.id == wanted) return character.displayName;
  }
  return id;
}

/// Names a mod's folder, ini or subfolder can carry for each operator.
///
/// Mod names are lowercased and split into words before matching, so
/// "ZhuangFangyi" and "Zhuang_Fangyi" both read "zhuang fangyi". The
/// two-letter "si" comes last so a longer name always wins.
const Map<String, List<String>> endfieldCharacterAliases = {
  'akekuri': ['akekuri'],
  'alesh': ['alesh'],
  'antal': ['antal'],
  'arcane': ['arcane'],
  'arclight': ['arclight'],
  'ardelia': ['ardelia'],
  'argent_flow': ['argent flow', 'argentflow'],
  'avywenna': ['avywenna'],
  'camille': ['camille'],
  'catcher': ['catcher'],
  'chen_qianyu': ['chen qianyu', 'chenqianyu', 'qianyu'],
  'da_pan': ['da pan', 'dapan'],
  'ember': ['ember'],
  'endministrator_f': ['endministrator f', 'endmin f', 'female endministrator'],
  'endministrator_m': ['endministrator m', 'endmin m', 'male endministrator'],
  'estella': ['estella'],
  'fluorite': ['fluorite'],
  'gilberta': ['gilberta'],
  'kay': ['kay'],
  'laevatain': ['laevatain'],
  'last_rite': ['last rite', 'lastrite'],
  'lifeng': ['lifeng'],
  'liino': ['liino'],
  'mi_fu': ['mi fu', 'mifu'],
  'mimino': ['mimino'],
  'perlica': ['perlica'],
  'pogranichnik': ['pogranichnik'],
  'purrchena': ['purrchena'],
  'rossi': ['rossi'],
  'snowshine': ['snowshine'],
  'tangtang': ['tangtang', 'tang tang'],
  'typhoeus': ['typhoeus'],
  'wulfgard': ['wulfgard'],
  'xaihi': ['xaihi'],
  'yvonne': ['yvonne'],
  'zhuang_fangyi': ['zhuang fangyi', 'zhuangfangyi', 'fangyi'],
  'si': ['si'],
};
