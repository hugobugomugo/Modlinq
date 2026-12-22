import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:modlinq/services/gamebanana_client.dart';

void main() {
  test('an empty answer is retried once and the second one is used', () async {
    var calls = 0;
    final client = GameBananaClient(
      client: MockClient((_) async {
        calls++;
        final body = calls == 1 ? '' : jsonEncode({'_aRecords': []});
        return http.Response(body, 200);
      }),
    );

    final page = await client.index(gameId: 1);

    expect(calls, 2);
    expect(page.mods, isEmpty);
  });

  test('answers that stay empty or broken end in a readable error', () async {
    for (final body in ['', '   ', '{"_aRecords": [', '[]']) {
      var calls = 0;
      final client = GameBananaClient(
        client: MockClient((_) async {
          calls++;
          return http.Response(body, 200);
        }),
      );

      await expectLater(
        client.index(gameId: 1),
        throwsA(
          isA<http.ClientException>().having(
            (e) => e.message,
            'message',
            contains('empty or broken answer'),
          ),
        ),
      );
      expect(calls, 2, reason: 'body ${jsonEncode(body)}');
    }
  });

  test('an error status is not retried', () async {
    var calls = 0;
    final client = GameBananaClient(
      client: MockClient((_) async {
        calls++;
        return http.Response('', 503);
      }),
    );

    await expectLater(
      client.index(gameId: 1),
      throwsA(isA<http.ClientException>()),
    );
    expect(calls, 1);
  });
}
