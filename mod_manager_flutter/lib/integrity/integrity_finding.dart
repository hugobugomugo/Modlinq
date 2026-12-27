/// Which part of an installation a finding is about.
enum IntegrityScope {
  app('App and game files'),
  mods('Installed mods'),
  library('Mod library');

  final String title;

  const IntegrityScope(this.title);
}

/// What "Check files" can find.
enum FindingKind {
  appMissing,
  appChanged,
  appLeftover,
  appNotChecked,
  packMissing,
  packDamaged,
  packOutdated,
  gameNotSet,
  gameFolderMissing,
  modsFolderMissing,
  linkMissing,
  linkDangling,
  linkElsewhere,
  notALink,
  linkedNotRecorded,
  gameFilesMissing,
  gameFilesDiffer,
  copiedNotRecorded,
  partialCopy,
  secondCopy,
  foreignAddon,
  slotWithoutMod,
  modNotChecked,
  libraryMissing,
  libraryModChanged,
  libraryModGone,
  libraryBaseline,
  libraryRebaselined,
  libraryTooLarge,
  findingsCapped;

  /// False for notes: something worth saying, but nothing is wrong.
  bool get isProblem => switch (this) {
    appNotChecked ||
    packOutdated ||
    gameNotSet ||
    libraryBaseline ||
    libraryRebaselined ||
    findingsCapped => false,
    _ => true,
  };
}

/// What can be done about a finding.
///
/// [safe] actions only add what is missing, so one button may run them all.
/// Whatever deletes or overwrites [asks] first, one finding at a time.
enum FindingAction {
  repairPack('Download again', safe: true),
  reinstallApp('Reinstall Modlinq', asks: true),
  relink('Relink', safe: true),
  repoint('Relink', asks: true),
  recordOn('Record as on', safe: true),
  restoreMissing('Put files back', safe: true),
  copyFromLibrary('Copy from library', asks: true),
  removeLeftover('Remove leftover copy', asks: true),
  accept('Accept as is'),
  downloadAgain('Download again', asks: true),
  deleteMod('Delete mod…', asks: true),
  forget('Forget');

  final String label;
  final bool safe;
  final bool asks;

  const FindingAction(this.label, {this.safe = false, this.asks = false});
}

/// One line of the check's result.
class IntegrityFinding {
  final IntegrityScope scope;
  final FindingKind kind;

  /// `GameType.key`, null for the app itself.
  final String? gameKey;

  /// The mod or file it is about.
  final String subject;
  final String? detail;
  final int count;

  /// Files of a library mod that no longer match its record.
  final int changed;
  final int missing;
  final int added;

  /// Whether the mod came from the marketplace, so it can be fetched again.
  final bool marketplace;

  const IntegrityFinding(
    this.scope,
    this.kind, {
    this.gameKey,
    this.subject = '',
    this.detail,
    this.count = 0,
    this.changed = 0,
    this.missing = 0,
    this.added = 0,
    this.marketplace = false,
  });

  String get id => '${scope.name}|${kind.name}|$gameKey|$subject';

  String get text => switch (kind) {
    FindingKind.modNotChecked => '$subject: not checked, $detail',
    FindingKind.findingsCapped => 'Stopped listing after $count problems',
    _ => switch (scope) {
      IntegrityScope.app => _appText,
      IntegrityScope.mods => _modsText,
      IntegrityScope.library => _libraryText,
    },
  };

  String get _appText => switch (kind) {
    FindingKind.appMissing => '$subject is missing',
    FindingKind.appChanged => '$subject was changed',
    FindingKind.appLeftover => '$subject is left over from an older version',
    FindingKind.appNotChecked => 'App files not checked: $detail',
    FindingKind.packMissing => 'Game files are missing',
    FindingKind.packDamaged => 'Game files are damaged: $detail',
    FindingKind.packOutdated =>
      'Game files are outdated ($detail), an update is pending',
    _ => throw StateError('${kind.name} in ${scope.name}'),
  };

  String get _modsText => switch (kind) {
    FindingKind.gameNotSet =>
      "Mods not checked: set the folders on this game's settings page",
    FindingKind.gameFolderMissing =>
      'Mods not checked: game folder $detail is missing',
    FindingKind.modsFolderMissing => 'Mods folder $detail is missing',
    FindingKind.linkMissing => '$subject: link in the game folder is missing',
    FindingKind.linkDangling =>
      '$subject: link points to $detail, which is gone',
    FindingKind.linkElsewhere =>
      '$subject: link points to $detail instead of the library',
    FindingKind.notALink =>
      '$subject: a real folder sits where its link belongs',
    FindingKind.linkedNotRecorded =>
      '$subject: linked in the game folder but not recorded as on',
    FindingKind.gameFilesMissing =>
      '$subject: $count of its files ${count == 1 ? 'is' : 'are'} missing '
          'from the game folder',
    FindingKind.gameFilesDiffer =>
      '$subject: $detail in the game folder differs from the library'
          '${count > 1 ? ' and ${count - 1} more' : ''}',
    FindingKind.copiedNotRecorded =>
      '$subject: in the game folder but not recorded as on',
    FindingKind.partialCopy =>
      '$subject: $_files of a partial copy ${count == 1 ? 'is' : 'are'} '
          'left in the game folder',
    FindingKind.secondCopy =>
      '$subject: $_files of a second copy ${count == 1 ? 'is' : 'are'} '
          'left in $detail',
    FindingKind.foreignAddon => '$subject in addons belongs to no Modlinq mod',
    FindingKind.slotWithoutMod =>
      '$subject: holds load-order slot $count but is not in the library',
    _ => throw StateError('${kind.name} in ${scope.name}'),
  };

  String get _libraryText => switch (kind) {
    FindingKind.libraryMissing => 'Mod library folder $detail is missing',
    FindingKind.libraryModChanged =>
      '$subject: ${[if (changed > 0) '$changed changed', if (missing > 0) '$missing missing', if (added > 0) '$added added'].join(', ')}: $detail',
    FindingKind.libraryModGone => '$subject: mod folder is gone',
    FindingKind.libraryBaseline =>
      'Baseline recorded for $_mods, nothing to compare yet',
    FindingKind.libraryRebaselined =>
      '$detail, baseline recorded again for $_mods',
    FindingKind.libraryTooLarge =>
      'Stopped after $count files, the rest of the library was not checked',
    _ => throw StateError('${kind.name} in ${scope.name}'),
  };

  String get _files => count == 1 ? '1 file' : '$count files';

  String get _mods => count == 1 ? '1 mod' : '$count mods';
}

/// What the user can do about [f], the gentlest first. [appRepairable] is
/// false where Modlinq cannot replace itself: local builds and package
/// managers.
List<FindingAction> actionsFor(
  IntegrityFinding f, {
  required bool appRepairable,
}) => switch (f.kind) {
  FindingKind.appMissing ||
  FindingKind.appChanged ||
  FindingKind.appLeftover => [if (appRepairable) FindingAction.reinstallApp],
  FindingKind.packMissing ||
  FindingKind.packDamaged => const [FindingAction.repairPack],
  FindingKind.modsFolderMissing ||
  FindingKind.linkMissing ||
  FindingKind.linkDangling => const [FindingAction.relink],
  FindingKind.linkElsewhere => const [FindingAction.repoint],
  FindingKind.linkedNotRecorded ||
  FindingKind.copiedNotRecorded => const [FindingAction.recordOn],
  FindingKind.gameFilesMissing => const [FindingAction.restoreMissing],
  FindingKind.gameFilesDiffer => const [FindingAction.copyFromLibrary],
  FindingKind.partialCopy ||
  FindingKind.secondCopy => const [FindingAction.removeLeftover],
  FindingKind.libraryModChanged => [
    FindingAction.accept,
    if (f.marketplace) FindingAction.downloadAgain,
    FindingAction.deleteMod,
  ],
  FindingKind.libraryModGone => const [FindingAction.forget],
  _ => const [],
};
