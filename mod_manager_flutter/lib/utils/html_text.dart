/// Longest HTML converted; the rest is cut off before parsing.
const int maxHtmlLength = 512 * 1024;

/// Longest entity looked at between `&` and `;`.
const int _maxEntity = 12;

const int _lt = 0x3C;
const int _amp = 0x26;
const int _semicolon = 0x3B;

/// Tags that start or end a block, so their text goes on its own lines.
const Set<String> _blockTags = {
  'p', 'div', 'ul', 'ol', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'blockquote',
  'table', 'hr', 'pre', 'section', 'article',
};

/// Tags whose content is never text.
const Set<String> _hiddenTags = {'script', 'style', 'head', 'title', 'template'};

const Map<String, String> _namedEntities = {
  'amp': '&', 'lt': '<', 'gt': '>', 'quot': '"', 'apos': "'", 'nbsp': '\u00A0',
  'ndash': '\u2013', 'mdash': '\u2014', 'hellip': '\u2026', 'laquo': '\u00AB',
  'raquo': '\u00BB', 'copy': '\u00A9', 'reg': '\u00AE', 'trade': '\u2122',
  'rarr': '\u2192', 'larr': '\u2190', 'times': '\u00D7', 'deg': '\u00B0',
};

/// Plain text from description HTML such as GameBanana serves.
///
/// Tags are dropped, never interpreted; `br`, `li` and block tags become line
/// breaks and entities are decoded once, after the tags are gone, so escaped
/// markup comes out as literal text.
String htmlToPlainText(String html) {
  final source = html.length > maxHtmlLength ? html.substring(0, maxHtmlLength) : html;
  if (source.length > maxHtmlLength) throw StateError('html was not cut');

  final text = withoutLoneSurrogates(_tidyLines(_decodeEntities(_stripTags(source))));
  if (text.length > source.length * 2) throw StateError('text outgrew its html');
  return text;
}

/// [text] with every unpaired utf-16 surrogate replaced by U+FFFD. Text
/// widgets refuse to lay out a string holding one, and a cut-off file or a
/// stray `\ud800` in JSON carries them in.
String withoutLoneSurrogates(String text) {
  if (text.length > maxHtmlLength * 2) throw ArgumentError.value(text.length, 'text');

  final out = StringBuffer();
  var i = 0;
  // Every pass moves i forward by one or two.
  for (var pass = 0; pass < text.length && i < text.length; pass++) {
    final unit = text.codeUnitAt(i);
    final next = i + 1 < text.length ? text.codeUnitAt(i + 1) : 0;
    final high = unit >= 0xD800 && unit <= 0xDBFF;
    if (high && next >= 0xDC00 && next <= 0xDFFF) {
      out.write(text.substring(i, i + 2));
      i += 2;
      continue;
    }

    final lone = high || (unit >= 0xDC00 && unit <= 0xDFFF);
    out.writeCharCode(lone ? 0xFFFD : unit);
    i++;
  }

  final result = out.toString();
  if (result.length != text.length) throw StateError('surrogate repair changed the length');
  return result;
}

String _stripTags(String html) {
  if (html.length > maxHtmlLength) throw ArgumentError.value(html.length, 'html');

  final out = StringBuffer();
  var lastWasSpace = true;
  var i = 0;
  // Every pass moves i forward by at least one.
  for (var pass = 0; pass < html.length && i < html.length; pass++) {
    final unit = html.codeUnitAt(i);
    if (unit == _lt && _startsTag(html, i)) {
      final (:end, :name, :closing) = _tagAt(html, i);
      final gap = _breakFor(name, closing: closing);
      if (gap.isNotEmpty) {
        out.write(gap);
        lastWasSpace = true;
      }
      if (end <= i) throw StateError('tag at $i did not advance');
      i = end;
      continue;
    }

    if (unit == 0x20 || unit == 0x0A || unit == 0x0D || unit == 0x09 || unit == 0x0C) {
      if (!lastWasSpace) out.write(' ');
      lastWasSpace = true;
    } else {
      out.writeCharCode(unit);
      lastWasSpace = false;
    }
    i++;
  }

  return out.toString();
}

/// A `<` opens a tag only when a name, `/` or `!` follows it.
bool _startsTag(String html, int at) {
  if (at < 0 || at >= html.length) throw RangeError.index(at, html);
  if (at + 1 >= html.length) return false;

  final next = html.codeUnitAt(at + 1);
  final isLetter = (next >= 0x41 && next <= 0x5A) || (next >= 0x61 && next <= 0x7A);
  return isLetter || next == 0x2F || next == 0x21;
}

/// The tag starting at [start]: where the text resumes, its lower-case name
/// and whether it closes. Hidden tags and comments swallow their content.
({int end, String name, bool closing}) _tagAt(String html, int start) {
  if (html.codeUnitAt(start) != _lt) throw ArgumentError.value(start, 'start', 'not a tag');

  if (html.startsWith('<!--', start)) {
    final close = html.indexOf('-->', start + 4);
    return (end: close < 0 ? html.length : close + 3, name: '', closing: false);
  }

  final gt = html.indexOf('>', start + 1);
  if (gt < 0) return (end: html.length, name: '', closing: false);

  final inner = html.substring(start + 1, gt).trim();
  final closing = inner.startsWith('/');
  final body = closing ? inner.substring(1) : inner;
  final stop = body.indexOf(RegExp(r'[\s/]'));
  final name = (stop < 0 ? body : body.substring(0, stop)).toLowerCase();

  if (closing || !_hiddenTags.contains(name)) return (end: gt + 1, name: name, closing: closing);

  final closer = RegExp('</$name\\s*>', caseSensitive: false).allMatches(html, gt + 1).iterator;
  final end = closer.moveNext() ? closer.current.end : html.length;
  if (end <= start) throw StateError('hidden tag at $start did not advance');
  return (end: end, name: '', closing: false);
}

String _breakFor(String name, {required bool closing}) {
  if (name.length > 64) return '';
  if (name.isEmpty) return '';

  if (name == 'br' || name == 'tr') return '\n';
  if (name == 'li') return closing ? '' : '\n- ';
  return _blockTags.contains(name) ? '\n\n' : '';
}

String _decodeEntities(String text) {
  if (text.length > maxHtmlLength) throw ArgumentError.value(text.length, 'text');

  final out = StringBuffer();
  var i = 0;
  for (var pass = 0; pass < text.length && i < text.length; pass++) {
    final unit = text.codeUnitAt(i);
    final semi = unit == _amp ? _semicolonNear(text, i) : -1;
    final decoded = semi < 0 ? null : _entity(text.substring(i + 1, semi));
    if (decoded == null) {
      out.writeCharCode(unit);
      i++;
    } else {
      out.write(decoded);
      i = semi + 1;
    }
  }

  return out.toString();
}

/// Index of the `;` closing an entity that starts at [amp], or -1.
int _semicolonNear(String text, int amp) {
  if (amp < 0 || amp >= text.length) throw RangeError.index(amp, text);

  final last = amp + _maxEntity < text.length ? amp + _maxEntity : text.length - 1;
  for (var i = amp + 1; i <= last; i++) {
    if (text.codeUnitAt(i) == _semicolon) return i;
  }
  return -1;
}

/// The character an entity name stands for, U+FFFD for a number that is not
/// a character, or null when it is no entity at all.
String? _entity(String name) {
  if (name.isEmpty || name.length > _maxEntity) return null;

  final named = _namedEntities[name];
  if (named != null) return named;
  if (!name.startsWith('#') || name.length < 2) return null;

  final hex = name[1] == 'x' || name[1] == 'X';
  final digits = name.substring(hex ? 2 : 1);
  if (!RegExp(hex ? r'^[0-9a-fA-F]{1,6}$' : r'^[0-9]{1,7}$').hasMatch(digits)) return null;

  final code = int.parse(digits, radix: hex ? 16 : 10);
  final valid = code > 0 && code <= 0x10FFFF && (code < 0xD800 || code > 0xDFFF);
  return String.fromCharCode(valid ? code : 0xFFFD);
}

/// Trims every line and keeps at most one empty line in a row.
String _tidyLines(String text) {
  if (text.length > maxHtmlLength * 2) throw ArgumentError.value(text.length, 'text');

  final lines = text.split('\n');
  final kept = <String>[];
  for (final line in lines) {
    final trimmed = line.trim();
    if (trimmed.isEmpty && (kept.isEmpty || kept.last.isEmpty)) continue;
    kept.add(trimmed);
  }
  // Empty lines are only kept after text, so at most one trails.
  if (kept.isNotEmpty && kept.last.isEmpty) kept.removeLast();

  if (kept.length > lines.length) throw StateError('kept more lines than there were');
  return kept.join('\n');
}
