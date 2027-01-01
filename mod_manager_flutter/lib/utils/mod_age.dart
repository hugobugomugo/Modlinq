/// What the age filter of the marketplace counts in.
enum AgeUnit { days, months, years }

/// How old a mod may be: uploaded in the last [count] [unit].
class ModAge {
  /// The three digits the filter has room for.
  static const int maxCount = 999;

  final int count;
  final AgeUnit unit;

  const ModAge(this.count, this.unit);

  /// [text] as a count, or null when it is none.
  static int? countIn(String text) {
    final count = int.tryParse(text.trim());
    return count == null || count < 1 || count > maxCount ? null : count;
  }

  /// "Last 3 months", "Last 1 year".
  String get label {
    final name = unit.name;
    return 'Last $count ${count == 1 ? name.substring(0, name.length - 1) : name}';
  }

  /// The earliest upload that still counts at [now]. A day the month does not
  /// have becomes its last one: a month before 31 March is 28 February.
  DateTime since(DateTime now) {
    if (count < 1 || count > maxCount) throw RangeError.range(count, 1, maxCount, 'count');
    if (unit == AgeUnit.days) {
      return DateTime(now.year, now.month, now.day - count, now.hour, now.minute);
    }
    final months = unit == AgeUnit.years ? count * 12 : count;
    final lastDay = DateTime(now.year, now.month - months + 1, 0).day;
    final day = now.day > lastDay ? lastDay : now.day;
    return DateTime(now.year, now.month - months, day, now.hour, now.minute);
  }
}
