import 'dart:async';
import 'dart:io';
import 'dart:math';

/// Connections per file. GameBanana's file caches cap each connection well
/// below a home downlink. Measured 2026-12-22 on a 8.2 MB/s line against
/// filecache47: one connection 0.56 MB/s, four 6.0 MB/s, eight 7.7 MB/s,
/// sixteen 7.9 MB/s. Eight fill the line with one file alone.
const int downloadSegments = 8;

/// Below this one connection is done before more would have warmed up. At
/// 0.56 MB/s per connection even a 2 MB file waits seconds on a single one.
const int minSegmentedSize = 2 * 1024 * 1024;

/// A connection that sends nothing for this long is dropped and its range is
/// asked for again.
const Duration stallTimeout = Duration(seconds: 20);

const int _maxReconnects = 3;

/// Fetches [url] into [path], several ranges at once when the server allows.
///
/// Pure dart:io, so it runs in an isolate of its own. On Linux the main
/// isolate shares its thread with GTK, and while the window is covered every
/// frame waits about a second for the compositor: a download there moved one
/// 8 KB chunk per frame. [onProgress] gets 0..1 when the size is known.
///
/// Completing [abort] ends the download at once, a stalled connection too,
/// deletes what was written and throws a [StateError].
///
/// With [maxBytes] set, a size above it that the server announces ends the
/// download with an [HttpException] before a byte is written, and a body that
/// runs past it ends with a [StateError]. Null puts no limit on the size.
Future<void> downloadFile(
  String url,
  String path,
  void Function(double progress) onProgress, {
  int segments = downloadSegments,
  int minSegmented = minSegmentedSize,
  Future<void>? abort,
  int? maxBytes,
}) async {
  if (url.isEmpty) throw ArgumentError.value(url, 'url', 'must not be empty');
  if (maxBytes != null && maxBytes <= 0) {
    throw ArgumentError.value(maxBytes, 'maxBytes', 'must be positive');
  }
  if (path.isEmpty) throw ArgumentError.value(path, 'path', 'must not be empty');
  final client = HttpClient()..userAgent = 'modlinq-marketplace';
  var aborted = false;
  // Closing the client drops every connection, so a stalled one does not
  // wait for its next chunk or for stallTimeout.
  abort
      ?.whenComplete(() {
        aborted = true;
        client.close(force: true);
      })
      .ignore();
  try {
    await _download(
      client,
      url,
      path,
      onProgress,
      segments,
      minSegmented,
      maxBytes,
    );
    if (aborted) throw StateError('download aborted');
  } on Object {
    if (!aborted) rethrow;
    await _deleteQuietly(path);
    throw StateError('download aborted');
  } finally {
    client.close(force: true);
  }
}

/// [downloadFile]'s work on a [client] the caller closes.
Future<void> _download(
  HttpClient client,
  String url,
  String path,
  void Function(double progress) onProgress,
  int segments,
  int minSegmented,
  int? maxBytes,
) async {
  if (segments < 1) throw ArgumentError.value(segments, 'segments');
  if (minSegmented < 0) throw ArgumentError.value(minSegmented, 'minSegmented');
  RandomAccessFile? file;

  // A RandomAccessFile takes one operation at a time and has one position,
  // so the connections queue their writes here.
  var writes = Future<void>.value();
  Future<void> writeAt(int position, List<int> bytes) =>
      writes = writes.then((_) async {
        final open = file;
        if (open == null) throw StateError('output file is not open');
        await open.setPosition(position);
        await open.writeFrom(bytes);
      });

  var received = 0;
  var total = 0;
  void count(int bytes) {
    received += bytes;
    if (maxBytes != null && received > maxBytes) {
      throw StateError('download is larger than $maxBytes bytes');
    }
    if (total > 0) onProgress(received / total);
  }

  try {
    // The first request asks for everything as a range: a server that
    // honours ranges answers 206 with the size, one that does not sends the
    // whole file with 200 and gets one connection.
    final uri = Uri.parse(url);
    final first = await _open(client, uri, 0, null);
    if (first.statusCode == HttpStatus.ok) {
      total = first.contentLength;
      _checkSize(total, maxBytes, uri);
      file = await File(path).open(mode: FileMode.write);
      await _fill(client, null, first, 0, null, writeAt, count);
      return;
    }

    total = _totalOf(first);
    _checkSize(total, maxBytes, uri);
    file = await File(path).open(mode: FileMode.write);
    // The other ranges go to the cache node the redirects ended on, so every
    // part comes from the same copy of the file.
    final node = first.redirects.isEmpty
        ? uri
        : uri.resolveUri(first.redirects.last.location);
    final part = (total / (total < minSegmented ? 1 : segments)).ceil();

    await Future.wait(eagerError: true, [
      _fill(client, node, first, 0, min(part, total), writeAt, count),
      for (var start = part; start < total; start += part)
        _fill(client, node, null, start, min(start + part, total), writeAt, count),
    ]);
  } finally {
    await writes.catchError((_) {});
    await file?.close();
  }
}

/// Refuses a size the server announced that is above [maxBytes]. A size of
/// zero or less means the server did not announce one.
void _checkSize(int size, int? maxBytes, Uri uri) {
  if (maxBytes != null && maxBytes <= 0) {
    throw ArgumentError.value(maxBytes, 'maxBytes', 'must be positive');
  }
  if (uri.host.isEmpty) throw ArgumentError.value(uri, 'uri', 'needs a host');
  if (maxBytes != null && size > maxBytes) {
    throw HttpException('Download is larger than $maxBytes bytes', uri: uri);
  }
}

Future<void> _deleteQuietly(String path) async {
  if (path.isEmpty) throw ArgumentError.value(path, 'path');
  if (!await File(path).exists()) return;
  try {
    final _ = await File(path).delete();
  } on FileSystemException {
    // The caller's own cleanup or the next start sweeps it.
  }
}

/// Writes bytes [start] up to [end] (the whole body when null), reconnecting
/// from where it stopped when a ranged connection drops or stalls.
Future<void> _fill(
  HttpClient client,
  Uri? node,
  HttpClientResponse? response,
  int start,
  int? end,
  Future<void> Function(int position, List<int> bytes) writeAt,
  void Function(int bytes) count,
) async {
  var position = start;
  for (var attempt = 0; ; attempt++) {
    try {
      response ??= await _open(client, node!, position, end! - 1);
      await for (final chunk in response.timeout(stallTimeout)) {
        final bytes = end != null && chunk.length > end - position
            ? chunk.sublist(0, end - position)
            : chunk;
        await writeAt(position, bytes);
        position += bytes.length;
        count(bytes.length);
        // Leaving the loop drops the rest of an open-ended first response.
        if (position == end) break;
      }
      if (end == null || position == end) return;
      throw HttpException('Connection closed at byte $position of $end');
    } on Exception catch (e) {
      // Only a ranged part can pick up where it stopped, and a disk error
      // would only fail again.
      if (e is FileSystemException || node == null || end == null) rethrow;
      if (attempt >= _maxReconnects) rethrow;
      response = null;
    }
  }
}

/// Sends a GET for bytes [from] to [to] (to the end when null).
///
/// Anything but the range asked for is an error, except a plain 200 for an
/// open-ended request from the start: a server without ranges sends that.
Future<HttpClientResponse> _open(
  HttpClient client,
  Uri uri,
  int from,
  int? to,
) async {
  var response = await _requestRange(client, uri, from, to);
  if (response.redirects.isNotEmpty &&
      response.headers.value(HttpHeaders.contentEncodingHeader) != null) {
    // Following a redirect, dart:io asks for gzip again. Ask the final address
    // itself, without a redirect in between.
    await response.listen(null).cancel();
    final last = uri.resolveUri(response.redirects.last.location);
    response = await _requestRange(client, last, from, to);
  }

  final whole = response.statusCode == HttpStatus.ok && from == 0 && to == null;
  final ranged =
      response.statusCode == HttpStatus.partialContent &&
      (response.headers.value(HttpHeaders.contentRangeHeader) ?? '').startsWith(
        'bytes $from-',
      );
  if (whole || ranged) return response;

  // Cancelling closes the connection instead of reading a body nobody wants.
  await response.listen(null).cancel();
  throw HttpException('Download failed (${response.statusCode})', uri: uri);
}

/// One GET for bytes [from] to [to]. Uncompressed, because the range of a
/// compressed answer counts compressed bytes and not the file's own.
Future<HttpClientResponse> _requestRange(
  HttpClient client,
  Uri uri,
  int from,
  int? to,
) async {
  if (from < 0) throw ArgumentError.value(from, 'from');
  if (to != null && to < from) throw ArgumentError.value(to, 'to');
  final request = await client.getUrl(uri);
  request.headers.set(HttpHeaders.rangeHeader, 'bytes=$from-${to ?? ''}');
  request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
  return request.close();
}

/// The full size from a 206's `Content-Range: bytes 0-N/TOTAL`.
int _totalOf(HttpClientResponse response) {
  final range = response.headers.value(HttpHeaders.contentRangeHeader)!;
  final total = int.tryParse(range.substring(range.indexOf('/') + 1));
  if (total == null || total <= 0) {
    throw HttpException('Download failed (no size in "$range")');
  }
  return total;
}
