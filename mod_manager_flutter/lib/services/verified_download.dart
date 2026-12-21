import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;

import 'file_download.dart';

final RegExp _hexPattern = RegExp(r'^[0-9a-f]{64}$');

/// Fetches [url] into [target] only when its sha256 is [sha256] and it is no
/// larger than [maxBytes].
///
/// Pure dart:io, so it runs inside `Isolate.run`. The bytes land in
/// `<target>.part` first. Every failure deletes that file, leaves no
/// [target] and throws a [StateError].
/// https with a host, or plain http only to 127.0.0.1 with a port. Never a
/// user-info part, which could move the real host behind an `@`.
bool _allowedUrl(String url) {
  if (url.isEmpty) throw ArgumentError.value(url, 'url');
  final uri = Uri.tryParse(url);
  if (uri == null || uri.userInfo.isNotEmpty || uri.host.isEmpty) return false;
  if (uri.scheme == 'https') return true;
  return uri.scheme == 'http' && uri.host == '127.0.0.1' && uri.hasPort;
}

Future<void> downloadVerified({
  required String url,
  required String target,
  required String sha256,
  required int maxBytes,
}) async {
  if (!_allowedUrl(url)) {
    throw ArgumentError.value(url, 'url', 'must be https');
  }
  if (!_hexPattern.hasMatch(sha256)) {
    throw ArgumentError.value(sha256, 'sha256', 'must be 64 lowercase hex');
  }
  if (maxBytes <= 0) {
    throw ArgumentError.value(maxBytes, 'maxBytes', 'must be positive');
  }
  if (target.isEmpty ||
      FileSystemEntity.typeSync(target) != FileSystemEntityType.notFound) {
    throw ArgumentError.value(target, 'target', 'must not exist yet');
  }
  if (!File(target).parent.existsSync()) {
    throw ArgumentError.value(target, 'target', 'parent must exist');
  }

  final name = File(target).uri.pathSegments.last;
  final part = File('$target.part');
  try {
    await downloadFile(url, part.path, (_) {}, maxBytes: maxBytes);
    final digest = await crypto.sha256.bind(part.openRead()).first;
    if (digest.toString() != sha256) {
      throw StateError('checksum mismatch: $name');
    }
    final _ = await part.rename(target);
  } on Object catch (e) {
    await _dropPart(part);
    if (e is StateError && e.message.startsWith('checksum mismatch')) rethrow;
    throw StateError(_failureText(e, name, maxBytes));
  }
}

/// What the caller sees for a failed download: the size cap and the checksum
/// get fixed texts, anything else keeps the error's own message.
String _failureText(Object error, String name, int maxBytes) {
  if (name.isEmpty) throw ArgumentError.value(name, 'name');
  if (maxBytes <= 0) throw ArgumentError.value(maxBytes, 'maxBytes');
  final String message;
  if (error is StateError) {
    message = error.message;
  } else if (error is HttpException) {
    message = error.message;
  } else {
    message = '$error';
  }
  if (message.contains('is larger than')) {
    return '$name is larger than $maxBytes bytes';
  }
  return message;
}

Future<void> _dropPart(File part) async {
  if (part.path.isEmpty) throw ArgumentError.value(part.path, 'part');
  if (!part.path.endsWith('.part')) {
    throw ArgumentError.value(part.path, 'part');
  }
  try {
    if (await part.exists()) {
      final _ = await part.delete();
    }
  } on FileSystemException {
    // Nothing more to do for a file the system will not let go of.
  }
}
