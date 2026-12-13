import 'dart:io';
import 'platform_service.dart';
import 'platform_service_linux.dart';
import 'platform_service_windows.dart';
import 'app_log.dart';

class PlatformServiceFactory {
  static PlatformService? _instance;
  
  static PlatformService getInstance() {
    _instance ??= _createService();
    return _instance!;
  }
  
  static PlatformService createNew() {
    return _createService();
  }
  
  static void reset() {
    _instance = null;
  }
  
  static PlatformService _createService() {
    if (Platform.isWindows) {
      AppLog.debug('PlatformServiceFactory: Creating Windows service');
      return WindowsPlatformService();
    } else if (Platform.isLinux) {
      AppLog.debug('PlatformServiceFactory: Creating Linux service');
      return LinuxPlatformService();
    } else if (Platform.isMacOS) {
      throw UnsupportedError('MacOS is not supported yet. Please contribute!');
    } else {
      throw UnsupportedError('Platform ${Platform.operatingSystem} is not supported');
    }
  }
}
