import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:modlinq/services/xxmi_mods_detection.dart';

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('xxmi_detect_'));
  tearDown(() {
    Process.runSync('chmod', ['-R', 'u+rwx', tmp.path]);
    tmp.deleteSync(recursive: true);
  });

  /// Builds `<parent>/<launcher>/<sub>/Mods` and returns the Mods path.
  String makeXxmi(String parent, String launcher, String sub, {bool ini = true}) {
    final subDir = Directory(p.join(parent, launcher, sub))..createSync(recursive: true);
    final mods = Directory(p.join(subDir.path, 'Mods'))..createSync();
    if (ini) File(p.join(subDir.path, 'd3dx.ini')).writeAsStringSync('[Constants]');
    return mods.path;
  }

  List<String> scan(String gameKey, List<String> roots, {List<String> bases = const []}) =>
      XxmiModsDetection.findIn(XxmiModsDetection.subfolderOf(gameKey), bases: bases, roots: roots);

  test('each game picks its own subfolder, case-insensitively', () {
    final drive = p.join(tmp.path, 'drive');
    final zzz = makeXxmi(p.join(drive, 'Games'), 'XXMI Launcher', 'ZZMI');
    final ww = makeXxmi(p.join(drive, 'Games'), 'XXMI Launcher', 'WWMI');
    final endfield = makeXxmi(p.join(drive, 'other'), 'xxmi', 'efmi');

    expect(scan('zzz', [drive]), [zzz]);
    expect(scan('ww', [drive]), [ww]);
    expect(scan('endfield', [drive]), [endfield]);
    expect(() => XxmiModsDetection.subfolderOf('nte'), throwsArgumentError);
  });

  test('the subfolder may sit six levels below a root, not seven', () {
    final shallow = p.join(tmp.path, 'shallow');
    final deep = p.join(tmp.path, 'deep');
    final found = makeXxmi(p.join(shallow, 'a', 'b', 'c', 'd'), 'xxmi', 'zzmi');
    makeXxmi(p.join(deep, 'a', 'b', 'c', 'd', 'e'), 'xxmi', 'zzmi');

    expect(scan('zzz', [shallow]), [found]);
    expect(scan('zzz', [deep]), isEmpty);
  });

  test('a Mods folder without d3dx.ini next to it does not count', () {
    final drive = p.join(tmp.path, 'drive');
    makeXxmi(drive, 'XXMI Launcher', 'ZZMI', ini: false);
    Directory(p.join(drive, 'loose', 'zzmi', 'Mods')).createSync(recursive: true);
    File(p.join(drive, 'loose', 'zzmi', 'd3dx.ini')).writeAsStringSync('');

    expect(scan('zzz', [drive]), isEmpty);
  });

  test('symlinks are never followed, loops included', () {
    final drive = Directory(p.join(tmp.path, 'drive'))..createSync();
    final outside = p.join(tmp.path, 'outside');
    makeXxmi(outside, 'xxmi', 'zzmi');
    Link(p.join(drive.path, 'linked')).createSync(outside);
    Link(p.join(drive.path, 'loop')).createSync(drive.path);

    expect(scan('zzz', [drive.path]), isEmpty);
  });

  test('an unreadable folder is skipped and the scan goes on', () {
    final drive = p.join(tmp.path, 'drive');
    final locked = Directory(p.join(drive, 'locked', 'inner'))..createSync(recursive: true);
    final found = makeXxmi(p.join(drive, 'open'), 'xxmi', 'zzmi');
    expect(Process.runSync('chmod', ['000', p.dirname(locked.path)]).exitCode, 0);

    expect(scan('zzz', [drive]), [found]);
  });

  test('every hit comes back once, even under nested roots', () {
    final first = p.join(tmp.path, 'first');
    final second = p.join(tmp.path, 'second');
    final a = makeXxmi(first, 'XXMI Launcher', 'ZZMI');
    final b = makeXxmi(p.join(second, 'nested'), 'xxmi', 'zzmi');

    final hits = scan('zzz', [tmp.path, first, second]);
    expect(hits, unorderedEquals([a, b]));
    expect(hits.toSet().length, hits.length);
  });

  test('a hit on the fast path wins over the drive scan', () {
    final share = p.join(tmp.path, 'home', '.local', 'share');
    final fast = makeXxmi(share, 'xxmi', 'wwmi');
    final drive = p.join(tmp.path, 'drive');
    makeXxmi(drive, 'XXMI Launcher', 'WWMI');

    expect(scan('ww', [drive], bases: [share]), [fast]);
    expect(scan('ww', [drive], bases: [p.join(tmp.path, 'missing')]), hasLength(1));
  });

  test('the scan stops at the visit cap', () {
    final drive = p.join(tmp.path, 'drive');
    makeXxmi(p.join(drive, 'a', 'b'), 'xxmi', 'zzmi');

    final capped = XxmiModsDetection.findIn('zzmi', bases: const [], roots: [drive], maxVisited: 2);
    expect(capped, isEmpty);
  });

  test('mount points keep real drives only, once each', () {
    const mounts = '''
/dev/nvme0n1p2 / btrfs rw,relatime 0 0
proc /proc proc rw 0 0
/dev/nvme0n1p2 /home btrfs rw 0 0
/dev/nvme0n1p2 /home btrfs rw 0 0
/dev/nvme0n1p1 /boot vfat rw 0 0
/dev/sda1 /mnt/my\\040games ntfs3 rw 0 0
/dev/sdb1 /run/media/me/usb exfat rw 0 0
/dev/sde1 /run/other ext4 rw 0 0
/dev/sdc1 /var/lib/docker ext4 rw 0 0
tmpfs /tmp tmpfs rw 0 0
remote: /mnt/cloud fuse.rclone rw 0 0
/dev/sdd1 /data fuseblk rw 0 0
''';

    expect(XxmiModsDetection.mountPointsFrom(mounts), [
      '/',
      '/home',
      '/mnt/my games',
      '/run/media/me/usb',
      '/data',
    ]);
    expect(XxmiModsDetection.otherMountsFrom(mounts), ['/proc', '/tmp', '/mnt/cloud']);
    expect(XxmiModsDetection.mountPointsFrom(''), isEmpty);
  });

  test('the walk never enters other mounts or Windows system folders', () {
    final drive = p.join(tmp.path, 'drive');
    final cloud = p.join(drive, 'cloud');
    makeXxmi(cloud, 'xxmi', 'zzmi');
    makeXxmi(p.join(drive, 'Windows'), 'xxmi', 'zzmi');
    makeXxmi(p.join(drive, r'$Recycle.Bin'), 'xxmi', 'zzmi');
    final kept = makeXxmi(p.join(drive, 'Games', 'Windows'), 'xxmi', 'zzmi');

    final hits = XxmiModsDetection.findIn('zzmi', bases: const [], roots: [drive], stops: [cloud]);
    expect(hits, [kept]);
  });
}
