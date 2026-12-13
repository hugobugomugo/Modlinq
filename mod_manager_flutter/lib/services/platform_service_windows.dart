import 'dart:io';
import 'dart:ffi';
import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as path;
import 'package:win32/win32.dart';
import 'package:url_launcher/url_launcher.dart';
import '../utils/path_helper.dart';
import 'platform_service.dart';
import 'app_log.dart';

class WindowsPlatformService implements PlatformService {
  
  @override
  Future<bool> sendF10ToGame() async {
    AppLog.debug('WindowsPlatformService: sending f10...');
    
    try {
      final windowNames = [
        'Zenless Zone Zero',
        'ZenlessZoneZero',
        'Zenless',
        'ZZZ'
      ];
      
      int hwnd = 0;
      for (final name in windowNames) {
        final namePtr = name.toNativeUtf16();
        try {
          hwnd = FindWindow(nullptr, namePtr);
          if (hwnd != 0) {
            AppLog.debug('WindowsPlatformService: found game window: $name (HWND: $hwnd)');
            break;
          }
        } finally {
          calloc.free(namePtr);
        }
      }
      
      if (hwnd == 0) {
        AppLog.warn('WindowsPlatformService: game window not found');
        return await _sendF10ToForegroundWindow();
      }
      
      final isVisible = IsWindowVisible(hwnd);
      if (isVisible == FALSE) {
        AppLog.warn('WindowsPlatformService: game window not visible');
        return false;
      }
      
      SetForegroundWindow(hwnd);
      await Future.delayed(const Duration(milliseconds: 100));
      
      PostMessage(hwnd, WM_KEYDOWN, VK_F10, 0);
      await Future.delayed(const Duration(milliseconds: 50));
      PostMessage(hwnd, WM_KEYUP, VK_F10, 0);
      
      AppLog.debug('WindowsPlatformService: f10 sent');
      return true;
    } catch (e) {
      AppLog.error('WindowsPlatformService: f10 send failed: $e');
      return false;
    }
  }
  
  @override
  Future<bool> createModLink(String sourcePath, String linkPath) async {
    try {
      AppLog.debug('WindowsPlatformService: creating link: $linkPath -> $sourcePath');
      
      if (await Directory(linkPath).exists() || await File(linkPath).exists()) {
        await removeModLink(linkPath);
      }
      
      try {
        final link = Link(linkPath);
        await link.create(sourcePath, recursive: false);
        AppLog.debug('WindowsPlatformService: symlink created');
        return true;
      } catch (e) {
        AppLog.warn('WindowsPlatformService: symlink creation failed: $e');
        AppLog.debug('WindowsPlatformService: trying junction...');
      }
      
      final result = await Process.run(
        'cmd',
        ['/c', 'mklink', '/J', linkPath, sourcePath],
        runInShell: true,
      );
      
      if (result.exitCode == 0) {
        AppLog.debug('WindowsPlatformService: junction created');
        return true;
      } else {
        AppLog.error('WindowsPlatformService: junction creation failed: ${result.stderr}');
        return false;
      }
    } catch (e) {
      AppLog.error('WindowsPlatformService: link creation failed: $e');
      return false;
    }
  }
  
  @override
  Future<bool> removeModLink(String linkPath) async {
    try {
      final isLink = await isModLink(linkPath);
      if (!isLink) {
        final dir = Directory(linkPath);
        if (await dir.exists()) {
          await dir.delete(recursive: false);
          AppLog.debug('WindowsPlatformService: directory deleted: $linkPath');
          return true;
        }
        return false;
      }
      
      final link = Link(linkPath);
      if (await link.exists()) {
        await link.delete();
        AppLog.debug('WindowsPlatformService: link deleted: $linkPath');
        return true;
      }
      
      return false;
    } catch (e) {
      AppLog.error('WindowsPlatformService: link delete failed: $e');
      return false;
    }
  }
  
  @override
  Future<bool> isModLink(String linkPath) async {
    try {
      final isLink = await FileSystemEntity.isLink(linkPath);
      if (isLink) return true;
      
      return await _isJunction(linkPath);
    } catch (e) {
      return false;
    }
  }
  
  @override
  String getAppDataPath() => PathHelper.getAppDataPath();

  
  @override
  Future<bool> checkDependencies() async {
    AppLog.debug('WindowsPlatformService: checking dependencies...');
    
    try {
      final hwnd = GetForegroundWindow();
      if (hwnd != 0) {
        AppLog.debug('WindowsPlatformService: windows api available');
        return true;
      }
    } catch (e) {
      AppLog.error('WindowsPlatformService: windows api access failed: $e');
      return false;
    }
    
    AppLog.debug('WindowsPlatformService: all dependencies available');
    return true;
  }
  
  @override
  Future<List<String>> findGameProcesses() async {
    try {
      final result = await Process.run('tasklist', ['/FI', 'IMAGENAME eq ZenlessZoneZero.exe']);
      final processes = <String>[];
      
      if (result.exitCode == 0) {
        final lines = result.stdout.toString().split('\n');
        for (final line in lines) {
          if (line.toLowerCase().contains('zenless') || 
              line.toLowerCase().contains('zzz')) {
            processes.add(line.trim());
          }
        }
      }
      
      AppLog.debug('WindowsPlatformService: found game processes: ${processes.length}');
      return processes;
    } catch (e) {
      AppLog.error('WindowsPlatformService: process search failed: $e');
      return [];
    }
  }
  
  @override
  String getDisplayServerType() {
    return 'windows-dwm';
  }
  
  @override
  Future<bool> openUrlInBrowser(String url) async {
    try {
      final uri = Uri.parse(url);
      final result = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (result) {
        AppLog.debug('WindowsPlatformService: browser opened: $url');
        return true;
      }
      
      AppLog.warn('WindowsPlatformService: could not open browser');
      return false;
    } catch (e) {
      AppLog.error('WindowsPlatformService: browser open failed: $e');
      return false;
    }
  }
  
  @override
  String? getSystemDownloadsPath() {
    try {
      final userProfile = Platform.environment['USERPROFILE'];
      if (userProfile == null) return null;
      
      return path.join(userProfile, 'Downloads');
    } catch (e) {
      AppLog.warn('WindowsPlatformService: could not resolve downloads dir: $e');
      return null;
    }
  }
  
  
  Future<bool> _sendF10ToForegroundWindow() async {
    try {
      final hwnd = GetForegroundWindow();
      if (hwnd == 0) {
        AppLog.warn('WindowsPlatformService: could not get active window');
        return false;
      }
      
      PostMessage(hwnd, WM_KEYDOWN, VK_F10, 0);
      await Future.delayed(const Duration(milliseconds: 50));
      PostMessage(hwnd, WM_KEYUP, VK_F10, 0);
      
      AppLog.debug('WindowsPlatformService: f10 sent to active window');
      return true;
    } catch (e) {
      AppLog.error('WindowsPlatformService: error: $e');
      return false;
    }
  }
  
  Future<bool> _isJunction(String dirPath) async {
    try {
      final result = await Process.run(
        'cmd',
        ['/c', 'dir', '/AL', dirPath],
        runInShell: true,
      );
      
      return result.stdout.toString().contains('JUNCTION');
    } catch (e) {
      return false;
    }
  }
}
