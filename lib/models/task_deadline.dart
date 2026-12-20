/// Resolves wall-clock fields in the current device timezone.
/// A gap has no instant. A repeated time yields both instants in UTC order.
List<DateTime> resolveLocalDeadline(
  DateTime wallTime, {
  Duration Function(DateTime utc)? offsetAt,
}) {
  final offset = offsetAt ?? (utc) => utc.toLocal().timeZoneOffset;
  final wall = DateTime.utc(
    wallTime.year,
    wallTime.month,
    wallTime.day,
    wallTime.hour,
    wallTime.minute,
  );
  // Sample both sides of any nearby offset transition, including fractional
  // shifts, then validate candidates against the offset at the exact instant.
  final offsets = {
    offset(wall.subtract(const Duration(days: 1))),
    offset(wall),
    offset(wall.add(const Duration(days: 1))),
  };
  return [
    for (final candidate in offsets)
      if (offset(wall.subtract(candidate)) == candidate)
        wall.subtract(candidate),
  ]..sort();
}

Map<String, Object?> deadlineApiFields(DateTime? deadline) {
  final local = deadline?.toLocal();
  return {
    'dueDate': local?.toIso8601String(),
    'dueDateUtc': deadline?.toUtc().toIso8601String(),
    'dueDateOffsetSeconds': local?.timeZoneOffset.inSeconds,
  };
}

final _absoluteDeadlinePattern = RegExp(
  r'^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(?:\.(\d{1,9}))?'
  r'(?:[Zz]|([+-])(\d{2}):?(\d{2}))$',
);

DateTime parseAbsoluteDeadline(String value) {
  final match = _absoluteDeadlinePattern.firstMatch(value);
  if (match == null) {
    throw const FormatException('Invalid absolute deadline');
  }

  int part(int index) => int.parse(match[index]!);
  final fraction = (match[7] ?? '').padRight(6, '0');
  final microseconds = int.parse(fraction.substring(0, 6));
  final wall = DateTime.utc(
    part(1),
    part(2),
    part(3),
    part(4),
    part(5),
    part(6),
    microseconds ~/ 1000,
    microseconds % 1000,
  );

  // DateTime normally normalizes impossible fields. Reject them on the wire.
  if (wall.year < 1 ||
      wall.year != part(1) ||
      wall.month != part(2) ||
      wall.day != part(3) ||
      wall.hour != part(4) ||
      wall.minute != part(5) ||
      wall.second != part(6)) {
    throw const FormatException('Invalid absolute deadline');
  }
  if (match[8] == null) return wall;

  final hours = part(9);
  final minutes = part(10);
  if (minutes > 59 || hours > 18 || (hours == 18 && minutes != 0)) {
    throw const FormatException('Invalid deadline offset');
  }
  final total = (hours * 60 + minutes) * (match[8] == '-' ? -1 : 1);
  final utc = wall.subtract(Duration(minutes: total));
  if (utc.year < 1 || utc.year > 9999) {
    throw const FormatException('Invalid absolute deadline year');
  }
  return utc;
}
