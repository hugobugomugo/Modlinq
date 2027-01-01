/// Character data model for better organization
class CharacterData {
  final String id;
  final String displayName;
  final String assetName;

  const CharacterData({
    required this.id,
    required this.displayName,
    required this.assetName,
  });
}

/// List of all available characters in Zenless Zone Zero
/// IDs are normalized for consistency, asset names match actual file names
const List<CharacterData> zzzCharactersData = [
  CharacterData(id: 'alice', displayName: 'Alice', assetName: 'alice'),
  CharacterData(id: 'anby', displayName: 'Anby', assetName: 'anby'),
  CharacterData(id: 'anton', displayName: 'Anton', assetName: 'anton'),
  CharacterData(id: 'aria', displayName: 'Aria', assetName: 'aria'),
  CharacterData(id: 'astra', displayName: 'Astra', assetName: 'astra'),
  CharacterData(id: 'banyue', displayName: 'Banyue', assetName: 'banyue'),
  CharacterData(id: 'belle', displayName: 'Belle', assetName: 'belle'),
  CharacterData(id: 'ben', displayName: 'Ben', assetName: 'ben'),
  CharacterData(id: 'billy', displayName: 'Billy', assetName: 'billy_herinkton'),
  CharacterData(id: 'burnice', displayName: 'Burnice', assetName: 'burnice'),
  CharacterData(id: 'caesar', displayName: 'Caesar', assetName: 'caesar'),
  CharacterData(id: 'cissia', displayName: 'Cissia', assetName: 'cissia'),
  CharacterData(id: 'claret', displayName: 'Claret', assetName: 'claret'),
  CharacterData(id: 'corin', displayName: 'Corin', assetName: 'corin'),
  CharacterData(id: 'dialyn', displayName: 'Dialyn', assetName: 'dialyn'),
  CharacterData(id: 'ellen', displayName: 'Ellen', assetName: 'ellen'),
  CharacterData(id: 'evelyn', displayName: 'Evelyn', assetName: 'evelyn'),
  CharacterData(id: 'grace', displayName: 'Grace', assetName: 'grace'),
  CharacterData(id: 'harumasa', displayName: 'Harumasa', assetName: 'harumasa'),
  CharacterData(id: 'hugo', displayName: 'Hugo', assetName: 'hugo'),
  CharacterData(id: 'jane', displayName: 'Jane', assetName: 'jane'),
  CharacterData(id: 'jufufu', displayName: 'Jufufu', assetName: 'jufufu'),
  CharacterData(id: 'koleda', displayName: 'Koleda', assetName: 'koleda'),
  CharacterData(id: 'lighter', displayName: 'Lighter', assetName: 'lighter'),
  CharacterData(id: 'lucia', displayName: 'Lucia', assetName: 'lucia'),
  CharacterData(id: 'lucy', displayName: 'Lucy', assetName: 'lucy'),
  CharacterData(id: 'lycaon', displayName: 'Von Lycaon', assetName: 'lycaon'),
  CharacterData(id: 'manato', displayName: 'Manato', assetName: 'manato'),
  CharacterData(id: 'miyabi', displayName: 'Miyabi', assetName: 'miyabi'),
  CharacterData(id: 'nangongyu', displayName: 'Nangong Yu', assetName: 'nangong_yu'),
  CharacterData(id: 'nekomata', displayName: 'Nekomata', assetName: 'nekomata'),
  CharacterData(id: 'nicole', displayName: 'Nicole', assetName: 'nicole'),
  CharacterData(id: 'norma', displayName: 'Norma', assetName: 'norma'),
  CharacterData(id: 'orphie', displayName: 'Orphie', assetName: 'orphie'),
  CharacterData(id: 'panyinhu', displayName: 'Panyinhu', assetName: 'panyinhu'),
  CharacterData(id: 'phoenix', displayName: 'Phoenix', assetName: 'phoenix'),
  CharacterData(id: 'piper', displayName: 'Piper', assetName: 'piper'),
  CharacterData(id: 'promeia', displayName: 'Promeia', assetName: 'promeia'),
  CharacterData(id: 'pulchra', displayName: 'Pulchra', assetName: 'pulchra'),
  CharacterData(id: 'pyrois', displayName: 'Pyrois', assetName: 'pyrois'),
  CharacterData(id: 'quinqiy', displayName: 'Qingyi', assetName: 'quinqiy'),
  CharacterData(id: 'remielle', displayName: 'Remielle', assetName: 'remielle'),
  CharacterData(id: 'rina', displayName: 'Rina', assetName: 'rina'),
  CharacterData(id: 'roxy', displayName: 'Roxy', assetName: 'roxy'),
  CharacterData(id: 'seed', displayName: 'Seed', assetName: 'seed'),
  CharacterData(id: 'seth', displayName: 'Seth', assetName: 'seth'),
  CharacterData(id: 'severian', displayName: 'Severian', assetName: 'severian'),
  CharacterData(id: 'sigrid', displayName: 'Sigrid', assetName: 'sigrid'),
  CharacterData(id: 'solder0anby', displayName: 'Soldier 0 Anby', assetName: 'solder0anby'),
  CharacterData(id: 'solder11', displayName: 'Soldier 11', assetName: 'solder11'),
  CharacterData(id: 'soukaku', displayName: 'Soukaku', assetName: 'soukaku'),
  CharacterData(id: 'starlightbilly', displayName: 'Starlight Billy', assetName: 'starlightbilly'),
  CharacterData(id: 'sunna', displayName: 'Sunna', assetName: 'sunna'),
  CharacterData(id: 'trigger', displayName: 'Trigger', assetName: 'trigger'),
  CharacterData(id: 'velina', displayName: 'Velina', assetName: 'velina'),
  CharacterData(id: 'vivian', displayName: 'Vivian', assetName: 'vivian'),
  CharacterData(id: 'wise', displayName: 'Wise', assetName: 'wise'),
  CharacterData(id: 'yanagi', displayName: 'Yanagi', assetName: 'yanagi'),
  CharacterData(id: 'yeshunguang', displayName: 'Ye Shunguang', assetName: 'ye_shunguang'),
  CharacterData(id: 'yidhari', displayName: 'Yidhari', assetName: 'yidhari'),
  CharacterData(id: 'yixuan', displayName: 'Yixuan', assetName: 'yixuan'),
  CharacterData(id: 'yuzuha', displayName: 'Yuzuha', assetName: 'yuzuha'),
  CharacterData(id: 'zhao', displayName: 'Zhao', assetName: 'zhao'),
  CharacterData(id: 'zhuyuan', displayName: 'Zhu Yuan', assetName: 'zhuyuan'),
];

/// Character ids in roster order.
final List<String> zzzCharacters =
    List.unmodifiable([for (final c in zzzCharactersData) c.id]);

/// Get display name for a character by ID
String getCharacterDisplayName(String id) {
  final character = zzzCharactersData.firstWhere(
    (char) => char.id == id.toLowerCase(),
    orElse: () => CharacterData(id: id, displayName: id, assetName: id),
  );
  return character.displayName;
}

/// Get asset path for a character by ID
String getCharacterAssetName(String id) {
  final character = zzzCharactersData.firstWhere(
    (char) => char.id == id.toLowerCase(),
    orElse: () => CharacterData(id: id, displayName: id, assetName: id),
  );
  return character.assetName;
}

/// Names an agent goes by in mod names, mod files and on GameBanana.
const Map<String, List<String>> zzzCharacterAliases = {
  'alice': ['alice', 'alice thymefield'],
  'anby': ['anby', 'anby demara'],
  'anton': ['anton', 'anton ivanov'],
  'aria': ['aria'],
  'astra': ['astra', 'astrayao', 'astra yao'],
  'banyue': ['banyue'],
  'belle': ['belle'],
  'ben': ['ben', 'ben bigger'],
  'starlightbilly': ['starlightbilly', 'starlight billy', 'starlight-billy'],
  'billy': ['billy', 'billyherinkton', 'billy kid'],
  'burnice': ['burnice', 'burnice white'],
  'caesar': ['caesar', 'caesar king'],
  'cissia': ['cissia'],
  'claret': ['claret', 'claret flint'],
  'corin': ['corin', 'corin wickes'],
  'dialyn': ['dialyn'],
  'ellen': ['ellen', 'ellen joe'],
  'evelyn': ['evelyn', 'evelyn chevalier'],
  'grace': ['grace', 'grace howard'],
  'harumasa': ['harumasa', 'asaba harumasa'],
  'hugo': ['hugo', 'hugo vlad'],
  'jane': ['jane', 'janedoe', 'jane doe'],
  'jufufu': ['jufufu', 'ju fufu'],
  'koleda': ['koleda', 'koleda belobog'],
  'lighter': ['lighter', 'lighter lorenz'],
  'lucia': ['lucia', 'lucia elowen'],
  'lucy': ['lucy', 'luciana de montefio'],
  'lycaon': ['lycaon', 'von lycaon', 'vonlycaon'],
  'manato': ['manato', 'komano manato'],
  'miyabi': ['miyabi', 'hoshimi miyabi'],
  'nangongyu': ['nangongyu', 'nangong yu'],
  'nekomata': ['nekomata', 'nekomiya mana'],
  'nicole': ['nicole', 'nicole demara'],
  'norma': ['norma', 'norma hollowell'],
  'orphie': ['orphie', 'orphiemagus', 'orphie magus', 'orphie magnusson'],
  'panyinhu': ['panyinhu', 'pan yinhu'],
  'phoenix': ['phoenix', 'phoenix reffaella', 'reffaella'],
  'piper': ['piper', 'piper wheel'],
  'promeia': ['promeia'],
  'pulchra': ['pulchra', 'pulchra fellini'],
  'pyrois': ['pyrois'],
  'quinqiy': ['quinqiy', 'qingyi'],
  'remielle': ['remielle', 'remielle dan'],
  'rina': ['rina', 'alexandrina', 'alexandrina sebastiane'],
  'roxy': ['roxy', 'roxy ifrita', 'roxy ifrita pryce'],
  'seed': ['seed'],
  'seth': ['seth', 'seth lowell'],
  'severian': ['severian', 'severian lowell'],
  'sigrid': ['sigrid'],
  'solder0anby': ['solder0anby', 'soldier 0', 'soldier0'],
  'solder11': ['solder11', 'soldier 11', 'soldier11'],
  'soukaku': ['soukaku'],
  'sunna': ['sunna'],
  'trigger': ['trigger'],
  'velina': ['velina', 'velina airgid'],
  'vivian': ['vivian', 'vivian banshee'],
  'wise': ['wise'],
  'yanagi': ['yanagi', 'tsukishiro yanagi'],
  'yeshunguang': ['yeshunguang', 'ye shunguang', 'shunguang'],
  'yidhari': ['yidhari', 'yidhari murphy'],
  'yixuan': ['yixuan'],
  'yuzuha': ['yuzuha', 'ukinami yuzuha'],
  'zhao': ['zhao'],
  'zhuyuan': ['zhuyuan', 'zhu yuan'],
};
