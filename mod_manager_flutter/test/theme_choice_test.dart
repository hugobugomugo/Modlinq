import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/services/api_service.dart';
import 'package:modlinq/services/config_service.dart';
import 'package:modlinq/services/mod_manager_service.dart';
import 'package:modlinq/utils/state_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// What the app shows after a start on these settings.
  Future<bool> startsDark(Map<String, Object> saved) async {
    SharedPreferences.setMockInitialValues(saved);
    final folder = Directory.systemTemp.createTempSync('theme_choice');
    addTearDown(() => folder.deleteSync(recursive: true));
    final config = ConfigService(
      await SharedPreferences.getInstance(),
      configDirectory: folder.path,
    );
    final container = ProviderContainer();
    addTearDown(container.dispose);
    ApiService.useServices(
      config,
      ModManagerService(config, container),
      container,
    );
    await ApiService.initialize(container: container);
    return container.read(isDarkModeProvider);
  }

  test('the app starts in the look that was picked', () async {
    expect(await startsDark({'theme': 'light'}), isFalse);
    expect(await startsDark({'theme': 'dark'}), isTrue);
  });

  test('without a choice, or with one of an old version, it is dark', () async {
    expect(await startsDark({}), isTrue);
    expect(await startsDark({'theme': 'dark-blue'}), isTrue);
  });
}
