import 'package:path/path.dart' as p;

/// Gives code that copies files a real on-disk path for a pack file.
///
/// Anything that has to hand a path to another process, or simply copy
/// bytes around, resolves through here rather than building paths itself.
abstract class BundledFileSource {
  /// Absolute path of [assetKey]'s on-disk copy.
  Future<String> resolve(String assetKey);

  /// Root all resolved paths share, so it can be passed to a helper process.
  String get rootPath;
}

/// Reads the layout straight from a folder: an installed game pack, the
/// root handed to the elevated helper, or a test fixture.
class DirectoryFileSource implements BundledFileSource {
  DirectoryFileSource(this.rootPath);

  @override
  final String rootPath;

  @override
  Future<String> resolve(String assetKey) async =>
      p.join(rootPath, p.joinAll(p.posix.split(assetKey)));
}
