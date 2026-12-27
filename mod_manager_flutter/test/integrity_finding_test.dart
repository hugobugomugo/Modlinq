import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/integrity/integrity_finding.dart';

/// What "Check files" says about each problem and what it offers to do.
void main() {
  const app = IntegrityScope.app;
  const mods = IntegrityScope.mods;
  const library = IntegrityScope.library;

  IntegrityFinding find(
    IntegrityScope scope,
    FindingKind kind, {
    String subject = 'Skin',
    String? detail,
    int count = 0,
    int changed = 0,
    int missing = 0,
    int added = 0,
    bool marketplace = false,
  }) => IntegrityFinding(
    scope,
    kind,
    gameKey: 'nte',
    subject: subject,
    detail: detail,
    count: count,
    changed: changed,
    missing: missing,
    added: added,
    marketplace: marketplace,
  );

  final samples = <(IntegrityFinding, String)>[
    (
      find(app, FindingKind.appMissing, subject: 'modlinq'),
      'modlinq is missing',
    ),
    (
      find(app, FindingKind.appChanged, subject: 'lib/libapp.so'),
      'lib/libapp.so was changed',
    ),
    (
      find(app, FindingKind.appLeftover, subject: 'data/x.png'),
      'data/x.png is left over from an older version',
    ),
    (
      find(app, FindingKind.appNotChecked, detail: 'needs network'),
      'App files not checked: needs network',
    ),
    (find(app, FindingKind.packMissing), 'Game files are missing'),
    (
      find(app, FindingKind.packDamaged, detail: 'changed a.png'),
      'Game files are damaged: changed a.png',
    ),
    (
      find(app, FindingKind.packOutdated, detail: 'pack 2.1.9'),
      'Game files are outdated (pack 2.1.9), an update is pending',
    ),
    (
      find(mods, FindingKind.gameNotSet),
      "Mods not checked: set the folders on this game's settings page",
    ),
    (
      find(mods, FindingKind.gameFolderMissing, detail: '/games/x'),
      'Mods not checked: game folder /games/x is missing',
    ),
    (
      find(mods, FindingKind.modsFolderMissing, detail: '/xxmi/Mods'),
      'Mods folder /xxmi/Mods is missing',
    ),
    (
      find(mods, FindingKind.linkMissing),
      'Skin: link in the game folder is missing',
    ),
    (
      find(mods, FindingKind.linkDangling, detail: '/old/Skin'),
      'Skin: link points to /old/Skin, which is gone',
    ),
    (
      find(mods, FindingKind.linkElsewhere, detail: '/other/Skin'),
      'Skin: link points to /other/Skin instead of the library',
    ),
    (
      find(mods, FindingKind.notALink),
      'Skin: a real folder sits where its link belongs',
    ),
    (
      find(mods, FindingKind.linkedNotRecorded),
      'Skin: linked in the game folder but not recorded as on',
    ),
    (
      find(mods, FindingKind.gameFilesMissing, count: 1),
      'Skin: 1 of its files is missing from the game folder',
    ),
    (
      find(mods, FindingKind.gameFilesMissing, count: 2),
      'Skin: 2 of its files are missing from the game folder',
    ),
    (
      find(mods, FindingKind.gameFilesDiffer, detail: 'a.pak', count: 1),
      'Skin: a.pak in the game folder differs from the library',
    ),
    (
      find(mods, FindingKind.gameFilesDiffer, detail: 'a.pak', count: 3),
      'Skin: a.pak in the game folder differs from the library and 2 more',
    ),
    (
      find(mods, FindingKind.copiedNotRecorded),
      'Skin: in the game folder but not recorded as on',
    ),
    (
      find(mods, FindingKind.partialCopy, count: 2),
      'Skin: 2 files of a partial copy are left in the game folder',
    ),
    (
      find(mods, FindingKind.secondCopy, detail: '~mods/Skin', count: 1),
      'Skin: 1 file of a second copy is left in ~mods/Skin',
    ),
    (
      find(mods, FindingKind.foreignAddon, subject: 'pak07_dir.vpk'),
      'pak07_dir.vpk in addons belongs to no Modlinq mod',
    ),
    (
      find(mods, FindingKind.slotWithoutMod, count: 4),
      'Skin: holds load-order slot 4 but is not in the library',
    ),
    (
      find(library, FindingKind.modNotChecked, detail: 'cannot read /mods/a'),
      'Skin: not checked, cannot read /mods/a',
    ),
    (
      find(library, FindingKind.libraryMissing, detail: '/mods'),
      'Mod library folder /mods is missing',
    ),
    (
      find(
        library,
        FindingKind.libraryModChanged,
        changed: 1,
        missing: 2,
        added: 3,
        detail: 'a.pak, b.pak, c.pak',
      ),
      'Skin: 1 changed, 2 missing, 3 added: a.pak, b.pak, c.pak',
    ),
    (
      find(library, FindingKind.libraryModChanged, missing: 1, detail: 'a.pak'),
      'Skin: 1 missing: a.pak',
    ),
    (find(library, FindingKind.libraryModGone), 'Skin: mod folder is gone'),
    (
      find(library, FindingKind.libraryBaseline, count: 3),
      'Baseline recorded for 3 mods, nothing to compare yet',
    ),
    (
      find(library, FindingKind.libraryBaseline, count: 1),
      'Baseline recorded for 1 mod, nothing to compare yet',
    ),
    (
      find(
        library,
        FindingKind.libraryRebaselined,
        detail: 'Library folder changed',
        count: 2,
      ),
      'Library folder changed, baseline recorded again for 2 mods',
    ),
    (
      find(library, FindingKind.libraryTooLarge, count: 200000),
      'Stopped after 200000 files, the rest of the library was not checked',
    ),
    (
      find(library, FindingKind.findingsCapped, count: 2000),
      'Stopped listing after 2000 problems',
    ),
  ];

  test('every kind has its exact text', () {
    for (final (finding, text) in samples) {
      expect(finding.text, text, reason: '${finding.kind}');
      expect(finding.text, isNot(contains('·')), reason: '${finding.kind}');
    }
    expect(
      samples.map((s) => s.$1.kind).toSet(),
      FindingKind.values.toSet(),
      reason: 'a kind without a sample',
    );
  });

  test('notes are not problems', () {
    final notes = samples
        .map((s) => s.$1.kind)
        .where((kind) => !kind.isProblem)
        .toSet();

    expect(notes, {
      FindingKind.appNotChecked,
      FindingKind.packOutdated,
      FindingKind.gameNotSet,
      FindingKind.libraryBaseline,
      FindingKind.libraryRebaselined,
      FindingKind.findingsCapped,
    });
  });

  test('the id tells findings of one mod in two games apart', () {
    const a = IntegrityFinding(
      mods,
      FindingKind.linkMissing,
      gameKey: 'zzz',
      subject: 'A',
    );
    const b = IntegrityFinding(
      mods,
      FindingKind.linkMissing,
      gameKey: 'ww',
      subject: 'A',
    );

    expect(a.id, isNot(b.id));
    expect(
      a.id,
      const IntegrityFinding(
        mods,
        FindingKind.linkMissing,
        gameKey: 'zzz',
        subject: 'A',
      ).id,
    );
  });

  group('actions', () {
    List<FindingAction> actions(
      IntegrityFinding f, {
      bool appRepairable = true,
    }) => actionsFor(f, appRepairable: appRepairable);

    test('missing files go back without asking, changed ones ask', () {
      final missing = actions(
        find(mods, FindingKind.gameFilesMissing, count: 1),
      );
      expect(missing, [FindingAction.restoreMissing]);
      expect(missing.single.safe, isTrue);
      expect(missing.single.asks, isFalse);

      final differ = actions(find(mods, FindingKind.gameFilesDiffer, count: 1));
      expect(differ, [FindingAction.copyFromLibrary]);
      expect(differ.single.safe, isFalse);
      expect(differ.single.asks, isTrue);
    });

    test('a link that points elsewhere asks before it is changed', () {
      expect(actions(find(mods, FindingKind.linkMissing)).single.safe, isTrue);
      expect(
        actions(find(mods, FindingKind.linkElsewhere)).single.asks,
        isTrue,
      );
    });

    test('a changed library mod can be kept, fetched again or deleted', () {
      expect(actions(find(library, FindingKind.libraryModChanged)), [
        FindingAction.accept,
        FindingAction.deleteMod,
      ]);
      expect(
        actions(
          find(library, FindingKind.libraryModChanged, marketplace: true),
        ),
        [
          FindingAction.accept,
          FindingAction.downloadAgain,
          FindingAction.deleteMod,
        ],
      );
    });

    test('app files offer a reinstall only where one is possible', () {
      final changed = find(app, FindingKind.appChanged);
      expect(actions(changed), [FindingAction.reinstallApp]);
      expect(actions(changed, appRepairable: false), isEmpty);
    });

    test('nothing that deletes or overwrites is safe', () {
      for (final action in FindingAction.values) {
        if (action.asks) expect(action.safe, isFalse, reason: action.name);
        expect(action.label, isNot(contains('·')), reason: action.name);
      }
      expect(FindingAction.values.where((a) => a.safe).toSet(), {
        FindingAction.repairPack,
        FindingAction.relink,
        FindingAction.recordOn,
        FindingAction.restoreMissing,
      });
    });
  });
}
