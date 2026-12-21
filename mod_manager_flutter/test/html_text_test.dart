import 'package:flutter_test/flutter_test.dart';

import 'package:modlinq/utils/html_text.dart';

void main() {
  group('htmlToPlainText', () {
    test('strips tags and keeps the words', () {
      expect(htmlToPlainText('Press <b>F1</b> to open the <a href="x">menu</a>'),
          'Press F1 to open the menu');
    });

    test('br, p and li become line breaks', () {
      const html = '<p>Keys:</p><ul><li>Numpad 1 hat</li><li>Numpad 2 coat</li></ul>'
          'line one<br>line two<br/>end';

      expect(
        htmlToPlainText(html),
        'Keys:\n\n- Numpad 1 hat\n- Numpad 2 coat\n\nline one\nline two\nend',
      );
    });

    test('decodes named and numeric entities once', () {
      expect(htmlToPlainText('a &amp; b &lt;c&gt; &quot;d&quot; &#39;e&#39;'),
          'a & b <c> "d" \'e\'');
      expect(htmlToPlainText('&#x5C0F;&#38190;&#30424;'), '小键盘');
      expect(htmlToPlainText('&amp;lt;script&amp;gt;'), '&lt;script&gt;');
    });

    test('escaped markup stays text and is never turned into tags', () {
      expect(htmlToPlainText('&lt;img src=x onerror=alert(1)&gt;'),
          '<img src=x onerror=alert(1)>');
    });

    test('drops script, style and comments with their content', () {
      const html = 'a<script>alert("x")</SCRIPT>b<style>p{color:red}</style>c'
          '<!-- hidden > still hidden -->d';

      expect(htmlToPlainText(html), 'abcd');
    });

    test('broken or unknown entities stay as written', () {
      expect(htmlToPlainText('AT&T &bogus; &#xD800; & done'), 'AT&T &bogus; \uFFFD & done');
    });

    test('an unclosed tag swallows nothing before it', () {
      expect(htmlToPlainText('keep this <b unclosed'), 'keep this');
    });

    test('a lone less-than sign is text', () {
      expect(htmlToPlainText('1 < 2 and 3 > 2'), '1 < 2 and 3 > 2');
    });

    test('source whitespace collapses like a browser would', () {
      expect(htmlToPlainText('  Numpad\n\n   1\t toggles  '), 'Numpad 1 toggles');
    });

    test('a lone surrogate from the json becomes a replacement character', () {
      expect(htmlToPlainText('a\uD800b \uDC00'), 'a\uFFFDb \uFFFD');
      expect(htmlToPlainText('ok \u{1F600}'), 'ok \u{1F600}');
    });

    test('empty in, empty out', () {
      expect(htmlToPlainText(''), '');
    });

    test('very long input is cut, not choked on', () {
      final text = htmlToPlainText('<b>${'x' * (maxHtmlLength + 10)}');

      expect(text.length, lessThanOrEqualTo(maxHtmlLength));
    });
  });
}
