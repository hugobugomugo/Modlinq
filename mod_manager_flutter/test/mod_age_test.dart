import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/utils/mod_age.dart';

void main() {
  test('counts back in days, months and years', () {
    final now = DateTime(2027, 1, 15, 14, 30);
    DateTime since(int count, AgeUnit unit) => ModAge(count, unit).since(now);

    expect(since(7, AgeUnit.days), DateTime(2027, 1, 8, 14, 30));
    expect(since(30, AgeUnit.days), DateTime(2026, 12, 16, 14, 30));
    expect(since(1, AgeUnit.months), DateTime(2026, 12, 15, 14, 30));
    expect(since(14, AgeUnit.months), DateTime(2025, 11, 15, 14, 30));
    expect(since(2, AgeUnit.years), DateTime(2025, 1, 15, 14, 30));
  });

  test('a day the month does not have becomes its last one', () {
    const month = ModAge(1, AgeUnit.months);
    expect(month.since(DateTime(2027, 3, 31)), DateTime(2027, 2, 28));
    expect(month.since(DateTime(2027, 12, 31)), DateTime(2027, 11, 30));
    expect(
      const ModAge(1, AgeUnit.years).since(DateTime(2028, 2, 29)),
      DateTime(2027, 2, 28),
    );
  });

  test('takes numbers from 1 to 999 only', () {
    expect(ModAge.countIn(' 30 '), 30);
    expect(ModAge.countIn('999'), 999);
    for (final text in ['', '0', '-3', '1000', '1.5', 'x']) {
      expect(ModAge.countIn(text), isNull, reason: text);
    }
    expect(() => const ModAge(0, AgeUnit.days).since(DateTime(2027)), throwsRangeError);
  });

  test('reads like a sentence', () {
    expect(const ModAge(1, AgeUnit.years).label, 'Last 1 year');
    expect(const ModAge(3, AgeUnit.months).label, 'Last 3 months');
  });
}
