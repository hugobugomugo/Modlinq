import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/services/platform_service_linux.dart';

void main() {
  test('ydotool holds F10, not its neighbour F9', () {
    expect(LinuxPlatformService.ydotoolF10, [
      'key',
      '--key-delay',
      '100',
      '68:1',
      '68:0',
    ]);
  });
}
