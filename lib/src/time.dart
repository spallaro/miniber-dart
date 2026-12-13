// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

// Times are kept in ticks, tenths of a microsecond, as the .NET library keeps them: a DateTime
// alone would lose what is beyond the microsecond (the millisecond, on the web), and the offset
// from UTC the value was written with.

final BigInt _ticksPerMillisecond = BigInt.from(10000);
final BigInt _ticksPerSecond = BigInt.from(10000000);
final BigInt _minTicks = BigInt.parse('-621355968000000000');
final BigInt _maxTicks = BigInt.parse('2534023007999999999');

/// A moment in time, as UTCTime and GeneralizedTime hold it.
final class Asn1Time {
  /// The moment [unixTicks] tenths of a microsecond after 1970-01-01T00:00:00Z, in the years 1
  /// to 9999, written with an offset from UTC of [offsetMinutes].
  Asn1Time(this.unixTicks, [this.offsetMinutes = 0]) {
    if (unixTicks < _minTicks || unixTicks > _maxTicks) {
      throw RangeError('The time must be in the years 1 to 9999.');
    }
    if (offsetMinutes < -840 || offsetMinutes > 840) {
      throw RangeError.value(offsetMinutes, 'offsetMinutes', 'The offset must be within 14 hours.');
    }
  }

  /// The moment of a [DateTime].
  factory Asn1Time.fromDateTime(DateTime value) {
    final micro = BigInt.from(value.millisecondsSinceEpoch) * BigInt.from(1000) +
        BigInt.from(value.microsecond);
    return Asn1Time(micro * BigInt.from(10));
  }

  /// Tenths of a microsecond since 1970-01-01T00:00:00Z.
  final BigInt unixTicks;

  /// The offset from UTC the value was written with, in minutes. It doesn't change the moment.
  final int offsetMinutes;

  /// The moment as a [DateTime] in UTC, without what a DateTime can't hold.
  DateTime get dateTime {
    final ms = floorDiv(unixTicks, _ticksPerMillisecond);
    final micro = floorDiv(unixTicks - ms * _ticksPerMillisecond, BigInt.from(10));
    return DateTime.fromMillisecondsSinceEpoch(ms.toInt(), isUtc: true)
        .add(Duration(microseconds: micro.toInt()));
  }

  /// The part of the moment after the whole second, in ticks: 0 to 9,999,999.
  int get fractionTicks =>
      (unixTicks - floorDiv(unixTicks, _ticksPerSecond) * _ticksPerSecond).toInt();

  /// Two times are equal when they are the same moment, whatever offset they were written with.
  @override
  bool operator ==(Object other) => other is Asn1Time && other.unixTicks == unixTicks;

  @override
  int get hashCode => unixTicks.hashCode;

  /// The moment in UTC, as `2026-12-10T07:30:00.1234567Z`.
  @override
  String toString() {
    final whole = wholeSeconds;
    final text = '${pad(whole.year, 4)}-${pad(whole.month, 2)}-${pad(whole.day, 2)}'
        'T${pad(whole.hour, 2)}:${pad(whole.minute, 2)}:${pad(whole.second, 2)}';
    final fraction = fractionTicks;
    return '$text${fraction == 0 ? '' : '.${fractionDigits(fraction)}'}Z';
  }

  /// The moment in UTC without the fraction of a second.
  DateTime get wholeSeconds => DateTime.fromMillisecondsSinceEpoch(
      (floorDiv(unixTicks, _ticksPerSecond) * BigInt.from(1000)).toInt(),
      isUtc: true);
}

/// The quotient rounded down, for a positive divisor.
BigInt floorDiv(BigInt a, BigInt b) => (a - a % b) ~/ b;

/// The digits of a fraction of a second, without the zeros at the end.
String fractionDigits(int fractionTicks) {
  final digits = pad(fractionTicks, 7);
  var end = digits.length;
  while (end > 0 && digits[end - 1] == '0') {
    end--;
  }
  return digits.substring(0, end);
}

String pad(int value, int digits) => value.toString().padLeft(digits, '0');

int _daysInMonth(int year, int month) {
  if (month == 2) {
    return (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 ? 29 : 28;
  }
  return month == 4 || month == 6 || month == 9 || month == 11 ? 30 : 31;
}

/// The time with these parts, or null when they are not a time of the years 1 to 9999.
Asn1Time? buildTime(int year, int month, int day, int hour, int minute, int second,
    BigInt fractionTicks, int? offsetMinutes) {
  final offset = offsetMinutes ?? 0;
  if (year < 1 ||
      year > 9999 ||
      month < 1 ||
      month > 12 ||
      day < 1 ||
      day > _daysInMonth(year, month) ||
      hour > 23 ||
      minute > 59 ||
      second > 59 ||
      offset < -840 ||
      offset > 840) {
    return null;
  }
  final ms = DateTime.utc(year, month, day, hour, minute, second).millisecondsSinceEpoch;
  final ticks = (BigInt.from(ms) - BigInt.from(offset) * BigInt.from(60000)) * _ticksPerMillisecond;
  // The time itself must be in the years 1 to 9999, and so must it be with the fraction.
  if (ticks < _minTicks || ticks > _maxTicks || ticks + fractionTicks > _maxTicks) {
    return null;
  }
  return Asn1Time(ticks + fractionTicks, offset);
}
