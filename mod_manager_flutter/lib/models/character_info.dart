import 'keybind_info.dart';

class CharacterInfo {
  final String id;
  final String name;
  final String? iconPath;
  final List<ModInfo> skins;
  final CharacterKeybinds? keybinds;

  CharacterInfo({
    required this.id,
    required this.name,
    this.iconPath,
    this.skins = const [],
    this.keybinds,
  });

  CharacterInfo copyWith({
    String? id,
    String? name,
    String? iconPath,
    List<ModInfo>? skins,
    CharacterKeybinds? keybinds,
  }) {
    return CharacterInfo(
      id: id ?? this.id,
      name: name ?? this.name,
      iconPath: iconPath ?? this.iconPath,
      skins: skins ?? this.skins,
      keybinds: keybinds ?? this.keybinds,
    );
  }
}

class ModInfo {
  final String id;
  final String name;
  final String characterId;
  final bool isActive;
  final String? imagePath;
  final String? description;
  final bool isFavorite;
  final List<KeybindInfo>? keybinds;

  /// Readme files inside a pak mod, relative to its folder: where those
  /// authors write their keys, since there is no ini to read. Null for
  /// mods without any and for the 3DMigoto games.
  final List<String>? notes;

  /// The pak files of a mod that end in `_NN_P`, in lower case without their
  /// extension. Of two files that replace the same thing, the game takes the
  /// one with the higher number.
  final Set<String> numberedPaks;

  ModInfo({
    required this.id,
    required this.name,
    required this.characterId,
    required this.isActive,
    this.imagePath,
    this.description,
    this.isFavorite = false,
    this.keybinds,
    this.notes,
    this.numberedPaks = const {},
  });

  factory ModInfo.fromJson(Map<String, dynamic> json) {
    return ModInfo(
      id: json['id'] as String,
      name: json['name'] as String,
      characterId: json['character_id'] as String? ?? '',
      isActive: json['is_active'] as bool,
      imagePath: json['image_path'] as String?,
      description: json['description'] as String?,
      isFavorite: json['is_favorite'] as bool? ?? false,
      keybinds: json['keybinds'] != null
          ? (json['keybinds'] as List)
              .map((e) => KeybindInfo.fromJson(e as Map<String, dynamic>))
              .toList()
          : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'character_id': characterId,
      'is_active': isActive,
      'image_path': imagePath,
      'description': description,
      'is_favorite': isFavorite,
      'keybinds': keybinds?.map((e) => e.toJson()).toList(),
    };
  }

  ModInfo copyWith({
    String? id,
    String? name,
    String? characterId,
    bool? isActive,
    String? imagePath,
    String? description,
    bool? isFavorite,
    List<KeybindInfo>? keybinds,
    List<String>? notes,
    Set<String>? numberedPaks,
  }) {
    return ModInfo(
      id: id ?? this.id,
      name: name ?? this.name,
      characterId: characterId ?? this.characterId,
      isActive: isActive ?? this.isActive,
      imagePath: imagePath ?? this.imagePath,
      description: description ?? this.description,
      isFavorite: isFavorite ?? this.isFavorite,
      keybinds: keybinds ?? this.keybinds,
      notes: notes ?? this.notes,
      numberedPaks: numberedPaks ?? this.numberedPaks,
    );
  }
}
