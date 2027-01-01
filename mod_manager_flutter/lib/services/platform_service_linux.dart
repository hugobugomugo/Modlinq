import 'dart:io';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as path;
import 'package:url_launcher/url_launcher.dart';
import '../utils/path_helper.dart';
import 'platform_service.dart';
import 'app_log.dart';

class LinuxPlatformService implements PlatformService {
  
  @override
  Future<bool> sendF10ToGame() async {
    AppLog.debug('LinuxPlatformService: sending f10...');
    
    final displayServer = getDisplayServerType();
    AppLog.debug('LinuxPlatformService: Display server: $displayServer');
    
    bool success = false;
    
    if (displayServer == 'x11') {
      if (await _sendF10ViaXdotool()) {
        success = true;
      }
    } else if (displayServer == 'wayland') {
      if (await _sendF10ViaYdotool()) {
        success = true;
      }
    }
    
    if (!success) {
      if (await _sendF10ViaXdotool() || await _sendF10ViaYdotool()) {
        success = true;
      }
    }
    
    if (success) {
      AppLog.debug('LinuxPlatformService: f10 sent');
    } else {
      AppLog.warn('LinuxPlatformService: could not send f10');
    }
    
    return success;
  }
  
  @override
  Future<bool> createModLink(String sourcePath, String linkPath) async {
    try {
      final link = Link(linkPath);
      
      if (await link.exists() || await FileSystemEntity.isLink(linkPath)) {
        await removeModLink(linkPath);
      }
      
      await link.create(sourcePath, recursive: false);
      AppLog.debug('LinuxPlatformService: symlink created: $linkPath -> $sourcePath');
      return true;
    } catch (e) {
      AppLog.error('LinuxPlatformService: symlink creation failed: $e');
      return false;
    }
  }
  
  @override
  Future<bool> removeModLink(String linkPath) async {
    try {
      final isLink = await FileSystemEntity.isLink(linkPath);
      if (!isLink) {
        AppLog.warn('LinuxPlatformService: $linkPath is not a symlink');
        return false;
      }
      
      await Link(linkPath).delete();
      AppLog.debug('LinuxPlatformService: symlink deleted: $linkPath');
      return true;
    } catch (e) {
      AppLog.error('LinuxPlatformService: symlink delete failed: $e');
      return false;
    }
  }
  
  @override
  Future<bool> isModLink(String linkPath) async {
    try {
      return await FileSystemEntity.isLink(linkPath);
    } catch (e) {
      return false;
    }
  }
  
  @override
  String getAppDataPath() => PathHelper.getAppDataPath();

  
  @override
  Future<bool> checkDependencies() async {
    AppLog.debug('LinuxPlatformService: checking dependencies...');
    
    final displayServer = getDisplayServerType();
    bool hasTools = false;
    
    if (displayServer == 'x11') {
      final result = await Process.run('which', ['xdotool']);
      hasTools = result.exitCode == 0;
      if (hasTools) {
        AppLog.debug('LinuxPlatformService: xdotool installed');
      } else {
        AppLog.warn('LinuxPlatformService: xdotool not installed');
      }
    } else if (displayServer == 'wayland') {
      final result = await Process.run('which', ['ydotool']);
      hasTools = result.exitCode == 0;
      if (hasTools) {
        AppLog.debug('LinuxPlatformService: ydotool installed');
      } else {
        AppLog.warn('LinuxPlatformService: ydotool not installed');
      }
    }
    
    return hasTools;
  }
  
  @override
  Future<List<String>> findGameProcesses() async {
    try {
      final result = await Process.run('ps', ['aux']);
      final processes = <String>[];
      
      if (result.exitCode == 0) {
        final lines = result.stdout.toString().split('\n');
        for (final line in lines) {
          if (line.toLowerCase().contains('zenless') || 
              line.toLowerCase().contains('zzz') ||
              line.contains('ZenlessZoneZero.exe')) {
            processes.add(line.trim());
          }
        }
      }
      
      AppLog.debug('LinuxPlatformService: found game processes: ${processes.length}');
      return processes;
    } catch (e) {
      AppLog.error('LinuxPlatformService: process search failed: $e');
      return [];
    }
  }
  
  @override
  String getDisplayServerType() {
    final sessionType = Platform.environment['XDG_SESSION_TYPE'];
    final waylandDisplay = Platform.environment['WAYLAND_DISPLAY'];
    final display = Platform.environment['DISPLAY'];
    
    if (sessionType == 'wayland' || waylandDisplay != null) {
      return 'wayland';
    } else if (display != null) {
      return 'x11';
    }
    
    return 'unknown';
  }
  
  @override
  Future<bool> openUrlInBrowser(String url) async {
    try {
      final uri = Uri.parse(url);
      final canOpen = await canLaunchUrl(uri);
      
      if (canOpen) {
        final result = await launchUrl(
          uri,
          mode: LaunchMode.externalApplication,
        );
        if (result) {
          AppLog.debug('LinuxPlatformService: browser opened: $url');
          return true;
        }
      }
      
      final xdgResult = await Process.run('xdg-open', [url]);
      if (xdgResult.exitCode == 0) {
        AppLog.debug('LinuxPlatformService: browser opened via xdg-open: $url');
        return true;
      }
      
      AppLog.warn('LinuxPlatformService: could not open browser');
      return false;
    } catch (e) {
      AppLog.error('LinuxPlatformService: browser open failed: $e');
      return false;
    }
  }
  
  @override
  String? getSystemDownloadsPath() {
    try {
      final homeDir = Platform.environment['HOME'];
      if (homeDir == null) return null;
      
      final xdgDownloadDir = Platform.environment['XDG_DOWNLOAD_DIR'];
      if (xdgDownloadDir != null && xdgDownloadDir.isNotEmpty) {
        return xdgDownloadDir;
      }
      
      final downloadsDir = path.join(homeDir, 'Downloads');
      if (Directory(downloadsDir).existsSync()) {
        return downloadsDir;
      }
      
      return downloadsDir;
    } catch (e) {
      AppLog.warn('LinuxPlatformService: could not resolve downloads dir: $e');
      return null;
    }
  }
  
  
  Future<bool> _sendF10ViaXdotool() async {
    try {
      final checkResult = await Process.run('which', ['xdotool']);
      if (checkResult.exitCode != 0) {
        return false;
      }

      String? windowId;
      final windowNames = ['Zenless', 'ZZZ', 'zenless'];
      
      for (final name in windowNames) {
        try {
          final windowResult = await Process.run('xdotool', [
            'search', '--name', '--onlyvisible', name
          ]);
          
          if (windowResult.exitCode == 0 && windowResult.stdout.toString().trim().isNotEmpty) {
            windowId = windowResult.stdout.toString().trim().split('\n').first;
            AppLog.debug('LinuxPlatformService: found game window: $name (ID: $windowId)');
            break;
          }
        } catch (e) {
          continue;
        }
      }

      if (windowId == null) {
        await Process.run('xdotool', ['key', 'F10']);
        return true;
      }

      await Process.run('xdotool', ['windowactivate', windowId]);
      await Future.delayed(const Duration(milliseconds: 200));

      final keyResult = await Process.run('xdotool', [
        'key', '--window', windowId, 'F10'
      ]);

      return keyResult.exitCode == 0;
    } catch (e) {
      AppLog.error('LinuxPlatformService: xdotool error: $e');
      return false;
    }
  }
  
  /// Linux key code of F10, see `linux/input-event-codes.h`.
  static const int _keyF10 = 68;

  /// Holds F10 for 100 ms. 3DMigoto looks at the keys once per frame, so a
  /// shorter tap can fall between two of them.
  @visibleForTesting
  static const List<String> ydotoolF10 = [
    'key',
    '--key-delay',
    '100',
    '$_keyF10:1',
    '$_keyF10:0',
  ];

  Future<bool> _sendF10ViaYdotool() async {
    try {
      final checkResult = await Process.run('which', ['ydotool']);
      if (checkResult.exitCode != 0) {
        return false;
      }

      await _focusGameWindow();
      await Future.delayed(const Duration(milliseconds: 200));

      final result = await Process.run('ydotool', ydotoolF10);
      if (result.exitCode != 0) {
        AppLog.warn('LinuxPlatformService: ydotool failed', details: '${result.stderr}');
        return false;
      }

      AppLog.debug('LinuxPlatformService: f10 sent via ydotool');
      return true;
    } catch (e) {
      AppLog.error('LinuxPlatformService: ydotool error: $e');
      return false;
    }
  }
  
  Future<void> _focusGameWindow() async {
    try {
      final wmctrlCheck = await Process.run('which', ['wmctrl']);
      if (wmctrlCheck.exitCode == 0) {
        final windowNames = ['Zenless', 'ZZZ', 'zenless'];
        for (final name in windowNames) {
          try {
            await Process.run('wmctrl', ['-a', name]);
            AppLog.debug('LinuxPlatformService: window activated via wmctrl: $name');
            return;
          } catch (e) {
            continue;
          }
        }
      }

      final xdotoolCheck = await Process.run('which', ['xdotool']);
      if (xdotoolCheck.exitCode == 0) {
        final windowNames = ['Zenless', 'ZZZ', 'zenless'];
        for (final name in windowNames) {
          try {
            final result = await Process.run('xdotool', ['search', '--name', name]);
            
            if (result.exitCode == 0 && result.stdout.toString().trim().isNotEmpty) {
              final windowId = result.stdout.toString().trim().split('\n').first;
              await Process.run('xdotool', ['windowactivate', windowId]);
              AppLog.debug('LinuxPlatformService: window activated via xdotool: $name');
              return;
            }
          } catch (e) {
            continue;
          }
        }
      }
    } catch (e) {
      AppLog.warn('LinuxPlatformService: could not activate game window: $e');
    }
  }
}
