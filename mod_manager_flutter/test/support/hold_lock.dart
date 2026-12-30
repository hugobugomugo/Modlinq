import 'dart:io';

/// Stands in for another Modlinq: holds the lock on the file it is given
/// until its input closes. A lock only shows between two processes.
Future<void> main(List<String> args) async {
  final file = File(args.single).openSync(mode: FileMode.append);
  file.lockSync(FileLock.exclusive);
  stdout.writeln('locked');
  await stdin.drain<void>();
}
