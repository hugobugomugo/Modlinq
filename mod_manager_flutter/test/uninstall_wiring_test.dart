import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:modlinq/services/config_service.dart';
import 'package:modlinq/services/uninstall_service.dart';
import 'package:modlinq/services/uninstall_wiring.dart';
import 'package:modlinq/utils/path_helper.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the settings go, every library stays', () async {
    SharedPreferences.setMockInitialValues({});
    final tmp = Directory.systemTemp.createTempSync('uninstall_wiring_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final data = p.join(tmp.path, 'data');
    PathHelper.useAppDataPath(data);
    final ours = [
      for (final name in const ['nte_mods', 'silver_palace_mods', 'deadlock_mods'])
        p.join(data, name),
      p.join(data, 'mods', 'zzz'),
    ];
    final picked = p.join(tmp.path, 'picked by hand');
    for (final library in [...ours, picked]) {
      File(p.join(library, 'Mod', 'a.pak')).createSync(recursive: true);
    }
    File(p.join(data, 'config.json')).writeAsStringSync('{}');
    final config = ConfigService(
      await SharedPreferences.getInstance(),
      configDirectory: data,
    );
    final links = p.join(tmp.path, 'mi', 'Mods');
    expect(await config.setXxmiPaths('zzz', ours.last, links), isTrue);
    expect(await config.setXxmiPaths('ww', picked, links), isTrue);

    final service = await UninstallWiring.forApp(config);
    final plan = service.plan();
    final libraries = plan.tasks.singleWhere(
      (task) => task.step == UninstallStep.modLibrary,
    );
    expect(libraries.paths, unorderedEquals(ours));

    final outcome = await service.run(plan, {UninstallStep.appData});
    expect(outcome.clean, isTrue);
    for (final library in [...ours, picked]) {
      expect(File(p.join(library, 'Mod', 'a.pak')).existsSync(), isTrue);
    }
    expect(File(p.join(data, 'config.json')).existsSync(), isFalse);
  });
}
