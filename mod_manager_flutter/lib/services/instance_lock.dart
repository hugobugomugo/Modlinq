import 'dart:io';

import 'package:path/path.dart' as p;

import '../utils/path_helper.dart';
import 'app_log.dart';

/// Lets only one Modlinq work on the settings, the libraries and the games.
///
/// Settings are read at the start and written back whole, so a second copy
/// would undo what the first one saved. The operating system holds the lock
/// and drops it with the process: a crash leaves nothing to clean up.
class InstanceLock {
  InstanceLock._();

  static const String fileName = 'instance.lock';

  /// "Held by somebody else": EAGAIN and EACCES, and ERROR_LOCK_VIOLATION.
  static final Set<int> _taken = Platform.isWindows ? {33} : {11, 13, 35};

  static RandomAccessFile? _held;

  /// Takes the lock in [directory], the app's data folder if not given.
  /// False while another Modlinq has it. A folder that cannot be locked at
  /// all does not keep the app from starting.
  static bool acquire({String? directory}) {
    if (_held != null) return true;
    final folder = directory ?? PathHelper.getAppDataPath();
    if (folder.isEmpty) throw ArgumentError.value(folder, 'directory');

    final RandomAccessFile file;
    try {
      Directory(folder).createSync(recursive: true);
      file = File(p.join(folder, fileName)).openSync(mode: FileMode.append);
    } on FileSystemException catch (e) {
      AppLog.warn('Starting without the instance lock', details: e);
      return true;
    }
    try {
      file.lockSync(FileLock.exclusive);
    } on FileSystemException catch (e) {
      file.closeSync();
      if (_taken.contains(e.osError?.errorCode)) return false;
      AppLog.warn('Starting without the instance lock', details: e);
      return true;
    }
    _held = file;
    return true;
  }

  /// Lets go of the file, so the data folder can be deleted.
  static void release() {
    _held?.closeSync();
    _held = null;
  }
}
