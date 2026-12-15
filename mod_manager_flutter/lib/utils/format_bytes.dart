/// Human-readable size, e.g. `3.2 GB`, `140.0 MB`, `12 KB`.
String formatBytes(int bytes) {
  if (bytes < 0) throw ArgumentError.value(bytes, 'bytes', 'must not be negative');
  const gb = 1024 * 1024 * 1024;
  const mb = 1024 * 1024;
  if (gb <= 0 || mb <= 0) throw StateError('size units overflowed');

  if (bytes >= gb) return '${(bytes / gb).toStringAsFixed(1)} GB';
  if (bytes >= mb) return '${(bytes / mb).toStringAsFixed(1)} MB';
  return '${(bytes / 1024).toStringAsFixed(0)} KB';
}
