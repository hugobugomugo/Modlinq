import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:modlinq/theme/hud_text.dart';

void main() {
  testWidgets('the licences of the bundled fonts are listed', (tester) async {
    HudText.registerLicenses();

    final entries = await tester.runAsync(LicenseRegistry.licenses.toList);
    final packages = {for (final entry in entries!) ...entry.packages};

    expect(packages, containsAll(['IBM Plex', 'Silkscreen']));
  });
}
