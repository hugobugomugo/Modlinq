import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/l10n/app_localizations.dart';
import 'package:modlinq/models/update_info.dart';
import 'package:modlinq/screens/components/update_dialog.dart';
import 'package:modlinq/services/update_service.dart';

const _info = UpdateInfo(
  version: '9.9.9',
  tag: 'v9.9.9',
  notes: 'What is new',
  assetName: 'modlinq-9.9.9-linux-x64.zip',
  assetUrl: 'https://dl/app',
  assetSize: 1048576,
);

/// A release without a sum for its files.
class _FakeService extends UpdateService {
  int downloads = 0;

  @override
  Future<String?> fetchExpectedChecksum(
    UpdateInfo info, {
    String? fileName,
  }) async => null;

  @override
  Future<File> downloadAsset(
    UpdateInfo info, {
    void Function(int received, int total)? onProgress,
  }) async {
    downloads++;
    throw const HttpException('no download in this test');
  }
}

/// The update dialog when it puts the running version back.
void main() {
  // A language file cached by one test never arrives in the next one.
  setUp(rootBundle.clear);

  Future<_FakeService> pump(
    WidgetTester tester, {
    bool reinstall = true,
  }) async {
    final service = _FakeService();
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        home: Scaffold(
          body: UpdateDialog(
            info: _info,
            service: service,
            reinstall: reinstall,
          ),
        ),
      ),
    );
    // The language file is real i/o.
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    return service;
  }

  testWidgets('says what a reinstall does and keeps', (tester) async {
    final _ = await pump(tester);
    expect(find.text('Reinstall Modlinq 9.9.9'), findsOneWidget);
    expect(
      find.text(
        'Downloads version 9.9.9 again, checks its sha256 and restarts '
        'Modlinq. Settings, game files and mods stay as they are.',
      ),
      findsOneWidget,
    );
    expect(find.text('What is new'), findsNothing);
    expect(find.text('Cancel'), findsOneWidget);
    expect(find.textContaining('·'), findsNothing);
  });

  testWidgets('nothing is replaced without a sum', (tester) async {
    final service = await pump(tester);
    await tester.tap(find.text('Reinstall'));
    await tester.pumpAndSettle();
    expect(
      find.text('no sha256 for modlinq-9.9.9-linux-x64.zip'),
      findsOneWidget,
    );
    expect(service.downloads, 0);
  });

  testWidgets('an update shows its notes and needs a sum too', (tester) async {
    final service = await pump(tester, reinstall: false);
    expect(find.text('What is new'), findsOneWidget);
    await tester.tap(find.text('Update now'));
    await tester.pumpAndSettle();
    expect(
      find.text('no sha256 for modlinq-9.9.9-linux-x64.zip'),
      findsOneWidget,
    );
    expect(service.downloads, 0);
  });
}
