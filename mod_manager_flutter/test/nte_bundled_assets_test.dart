import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:modlinq/services/nte_loader_installer.dart';

/// The install code resolves these by key inside the NTE pack, so a path
/// renamed in packs/nte would only surface as a failed install on a user's
/// machine.
void main() {
  const keys = [
    NteLoaderInstaller.loaderAsiAsset,
    NteLoaderInstaller.subloaderAsset,
    NteLoaderInstaller.proxyDllAsset,
    'nte_bundled/Anticensor/Anticensor.asi',
    'nte_bundled/Hide_UID/Hide_UID_P.pak',
    'nte_bundled/Hide_UID/Hide_UID_P.ucas',
    'nte_bundled/Hide_UID/Hide_UID_P.utoc',
  ];

  for (final key in keys) {
    test('$key ships in the nte pack', () {
      final file = File(p.join('packs', 'nte', p.joinAll(p.posix.split(key))));
      expect(file.existsSync(), isTrue);
      expect(file.lengthSync(), greaterThan(0));
    });
  }
}
