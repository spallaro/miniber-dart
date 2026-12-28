// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

part of 'tree.dart';

// ---------------------------------------------------------------
// Contents.
// ---------------------------------------------------------------

final BigInt _int32Min = BigInt.from(-2147483648);
final BigInt _int32Max = BigInt.from(2147483647);
final BigInt _safeMax = BigInt.parse('9007199254740991');
final BigInt _safeMin = -_safeMax;
final BigInt _byteMask = BigInt.from(0xff);
final BigInt _ticksPerSecond = BigInt.from(10000000);
final BigInt _ticksPerMinute = BigInt.from(600000000);
final BigInt _ticksPerHour = BigInt.parse('36000000000');

final List<String> _hexOfOctet = List.generate(256, (octet) => octet.toRadixString(16).padLeft(2, '0'));

BigInt _twosComplement(Uint8List c, int start) {
  var value = BigInt.zero;
  if (c.length - start <= 16) {
    for (var i = start; i < c.length; i++) {
      value = (value << 8) | BigInt.from(c[i]);
    }
  } else {
    value = _unsigned(c, start, c.length);
  }
  return (c[start] & 0x80) != 0 ? value - (BigInt.one << (8 * (c.length - start))) : value;
}

// The octets read at once from their hexadecimal digits: more are read in two halves.
const int _octetsAtOnce = 2048;

/// The number the octets from [from] to [to] are, without a sign. A shift for every octet takes
/// a time that grows with the square of the length: a long value is read from its hexadecimal
/// digits, a part at a time (the digits of a value of megabytes, all at once, are more than
/// BigInt.parse takes), and the parts are put together two by two.
BigInt _unsigned(Uint8List c, int from, int to) {
  if (to - from <= _octetsAtOnce) {
    final digits = StringBuffer();
    for (var i = from; i < to; i++) {
      digits.write(_hexOfOctet[c[i]]);
    }
    return BigInt.parse(digits.toString(), radix: 16);
  }
  final middle = from + ((to - from) >> 1);
  return (_unsigned(c, from, middle) << (8 * (to - middle))) | _unsigned(c, middle, to);
}

// Two's complement, in the fewest octets.
Uint8List _integerContents(BigInt value) {
  final octets = value.bitLength ~/ 8 + 1;
  final ret = Uint8List(octets);
  if (octets <= 16) {
    var rest = value.toUnsigned(8 * octets);
    for (var i = octets - 1; i >= 0; i--) {
      ret[i] = (rest & _byteMask).toInt();
      rest >>= 8;
    }
    return ret;
  }
  // A shift for every octet takes a time that grows with the square of the length: the octets of
  // a long value are taken from its hexadecimal digits, all at once. A negative value is the
  // complement of -value - 1, which has the same number of octets.
  final digits = (value.isNegative ? -value - BigInt.one : value).toRadixString(16);
  // The digits fill the octets from the last one: the first octets, and half of one, can be left 0.
  var at = 2 * octets - digits.length;
  for (var i = 0; i < digits.length; i++, at++) {
    final code = digits.codeUnitAt(i);
    final digit = code <= 0x39 ? code - 0x30 : code - 0x57;
    ret[at >> 1] |= at.isEven ? digit << 4 : digit;
  }
  if (value.isNegative) {
    for (var i = 0; i < octets; i++) {
      ret[i] ^= 0xff;
    }
  }
  return ret;
}

BitString _bitStringSegment(Uint8List c, Node node) {
  if (c.isEmpty) {
    throw node._error('BIT STRING must have at least the unused bits octet');
  }
  final unusedBits = c[0];
  if (unusedBits > 7 || (c.length == 1 && unusedBits != 0)) {
    throw node._error('invalid BIT STRING unused bits: $unusedBits');
  }
  return BitString(c.sublist(1), unusedBits);
}

final RegExp _digits = RegExp(r'^[0-9]+$');

// The digits of the largest number that Node.maxOidSubidentifierOctets octets hold (2^448 - 1).
const int _maxOidArcDigits = 135;

Uint8List _oidContents(String value, bool relative) {
  final typeName = relative ? 'RELATIVE-OID' : 'OBJECT IDENTIFIER';
  final arcs = _oidArcs(value, typeName);
  List<BigInt> subidentifiers;
  if (relative) {
    subidentifiers = arcs;
  } else {
    // X.660: first arc 0, 1 or 2; under 0 and 1, the second arc is at most 39.
    final two = BigInt.two;
    if (arcs.length < 2 || arcs[0] > two || (arcs[0] < two && arcs[1] > BigInt.from(39))) {
      throw _invalidOid(typeName, value);
    }
    subidentifiers = [arcs[0] * BigInt.from(40) + arcs[1], ...arcs.skip(2)];
  }
  final ret = ByteWriter();
  final mask = BigInt.from(0x7f);
  for (final sub in subidentifiers) {
    _pushSubidentifier(ret, sub, mask, value, typeName);
  }
  return ret.toBytes();
}

/// The error for a text that is not an OBJECT IDENTIFIER or a RELATIVE-OID.
ArgumentError _invalidOid(String typeName, String value) =>
    ArgumentError('Invalid $typeName "${shortened(value)}".');

/// The arcs written in the text of an OBJECT IDENTIFIER or a RELATIVE-OID, as numbers.
List<BigInt> _oidArcs(String value, String typeName) {
  final arcs = <BigInt>[];
  for (final part in value.split('.')) {
    if (!_digits.hasMatch(part) || (part.length > 1 && part[0] == '0')) {
      throw _invalidOid(typeName, value);
    }
    if (part.length > _maxOidArcDigits) {
      // Before it is read: reading a number takes a time that grows with the square of its
      // digits.
      throw ArgumentError.value(shortened(value), 'value',
          '$typeName arc too large (maximum ${Node.maxOidSubidentifierOctets} octets).');
    }
    arcs.add(BigInt.parse(part));
  }
  return arcs;
}

/// Writes one subidentifier in base 128, with bit 8 set on all its octets but the last.
void _pushSubidentifier(ByteWriter ret, BigInt sub, BigInt mask, String value, String typeName) {
  final groups = <int>[];
  var v = sub;
  do {
    groups.add((v & mask).toInt());
    v >>= 7;
  } while (v > BigInt.zero);
  if (groups.length > Node.maxOidSubidentifierOctets) {
    throw ArgumentError.value(shortened(value), 'value',
        '$typeName arc too large (maximum ${Node.maxOidSubidentifierOctets} octets).');
  }
  for (var i = groups.length - 1; i >= 0; i--) {
    ret.push(groups[i] | (i > 0 ? 0x80 : 0));
  }
}

Uint8List _stringContents(UniversalTypes stringType, String value) {
  switch (stringType) {
    case UniversalTypes.utf8String:
      // The encoder would write U+FFFD in its place, changing the text silently.
      if (_hasUnpairedSurrogate(value)) {
        throw ArgumentError.value(value, 'value', "UTF8String can't hold an unpaired surrogate.");
      }
      return const Utf8Encoder().convert(value);
    case UniversalTypes.bmpString:
      return _bmpContents(value);
    case UniversalTypes.universalString:
      return _universalStringContents(value);
    case UniversalTypes.numericString:
      return _oneOctet(stringType, value, _isNumeric);
    case UniversalTypes.printableString:
      return _oneOctet(stringType, value, _isPrintable);
    case UniversalTypes.ia5String:
      return _oneOctet(stringType, value, _isIa5);
    case UniversalTypes.visibleString:
    case UniversalTypes.utcTime:
    case UniversalTypes.generalizedTime:
      return _oneOctet(stringType, value, _isVisible);
    case UniversalTypes.t61String:
    case UniversalTypes.videotexString:
    case UniversalTypes.graphicString:
    case UniversalTypes.generalString:
    case UniversalTypes.objectDescriptor:
      return _oneOctet(stringType, value, _isOneOctet);
    default:
      throw ArgumentError.value(
          stringType, 'stringType', '${stringType.label} is not a character string type.');
  }
}

/// The contents of a BMPString, which is UCS-2: no characters outside the Basic Multilingual Plane.
Uint8List _bmpContents(String value) {
  final ret = Uint8List(value.length * 2);
  for (var i = 0; i < value.length; i++) {
    final unit = value.codeUnitAt(i);
    if (unit >= 0xd800 && unit <= 0xdfff) {
      throw ArgumentError.value(
          value, 'value', "BMPString can't hold characters outside the Basic Multilingual Plane.");
    }
    ret[i * 2] = unit >> 8;
    ret[i * 2 + 1] = unit & 0xff;
  }
  return ret;
}

/// The contents of a UniversalString: four octets for each character.
Uint8List _universalStringContents(String value) {
  if (_hasUnpairedSurrogate(value)) {
    throw ArgumentError.value(value, 'value', "UniversalString can't hold an unpaired surrogate.");
  }
  final ret = ByteWriter(value.length * 4);
  for (final point in value.runes) {
    ret.push(0);
    ret.push(point >> 16);
    ret.push((point >> 8) & 0xff);
    ret.push(point & 0xff);
  }
  return ret.toBytes();
}

/// Whether a character is one of NumericString: a digit or a space.
bool _isNumeric(int ch) => (ch >= 0x30 && ch <= 0x39) || ch == 0x20;

/// Whether a character is one of IA5String.
bool _isIa5(int ch) => ch <= 0x7f;

/// Whether a character is one of VisibleString.
bool _isVisible(int ch) => ch >= 0x20 && ch <= 0x7e;

/// Whether a character fits one octet.
bool _isOneOctet(int ch) => ch <= 0xff;

bool _hasUnpairedSurrogate(String value) {
  for (var i = 0; i < value.length; i++) {
    final unit = value.codeUnitAt(i);
    if (unit >= 0xd800 && unit <= 0xdbff) {
      if (i + 1 >= value.length) {
        return true;
      }
      final next = value.codeUnitAt(i + 1);
      if (next < 0xdc00 || next > 0xdfff) {
        return true;
      }
      i++;
    } else if (unit >= 0xdc00 && unit <= 0xdfff) {
      return true;
    }
  }
  return false;
}

bool _isPrintable(int ch) =>
    (ch >= 0x41 && ch <= 0x5a) ||
    (ch >= 0x61 && ch <= 0x7a) ||
    (ch >= 0x30 && ch <= 0x39) ||
    (ch < 0x80 && " '()+,-./:=?".contains(String.fromCharCode(ch)));

Uint8List _oneOctet(UniversalTypes stringType, String value, bool Function(int ch) allowed) {
  final ret = Uint8List(value.length);
  for (var i = 0; i < value.length; i++) {
    final ch = value.codeUnitAt(i);
    if (!allowed(ch)) {
      throw ArgumentError.value(
          value,
          'value',
          "Character '${value[i]}' (U+${ch.toRadixString(16).toUpperCase().padLeft(4, '0')}) "
              'is not allowed in ${stringType.label}.');
    }
    ret[i] = ch;
  }
  return ret;
}

// UTF-8, strict. A byte order mark is a character like the others: it is kept.
String _utf8(Uint8List c) {
  var start = 0;
  final text = StringBuffer();
  while (
      c.length - start >= 3 && c[start] == 0xef && c[start + 1] == 0xbb && c[start + 2] == 0xbf) {
    text.writeCharCode(0xfeff);
    start += 3;
  }
  text.write(const Utf8Decoder().convert(c, start));
  return text.toString();
}

// A decimal number of ISO 6093 (NR1, NR2, NR3), with "." as the decimal mark: a sign, digits
// with a point somewhere, an exponent. Null if the text is not one: nothing else is a number
// here, not the names of the infinities.
double? _parseDecimal(String text) {
  final decimal = _decimalOf(text);
  return decimal == null ? null : double.parse(decimal);
}

// The text as a sign, digits, a point, digits and an exponent, when it is a sign, digits with a
// point somewhere among them, and an exponent; the digits are the only part that must be there.
String? _decimalOf(String text) {
  var pos = 0;
  final sign = text.startsWith('-') ? '-' : '';
  if (_isSignAt(text, pos)) {
    pos++;
  }
  final wholeStart = pos;
  pos = _skipDigits(text, pos);
  final whole = text.substring(wholeStart, pos);
  var fraction = '';
  if (pos < text.length && text[pos] == '.') {
    pos++;
    final fractionStart = pos;
    pos = _skipDigits(text, pos);
    fraction = text.substring(fractionStart, pos);
  }
  if (whole.isEmpty && fraction.isEmpty) {
    return null;
  }
  final end = _exponentEnd(text, pos);
  if (end != text.length) {
    return null;
  }
  final exponent = end > pos ? 'e${text.substring(pos + 1, end)}' : '';
  return '$sign${whole.isEmpty ? '0' : whole}.${fraction.isEmpty ? '0' : fraction}$exponent';
}

/// Whether the character at the index is a decimal digit.
bool _isDigitAt(String text, int index) {
  if (index >= text.length) {
    return false;
  }
  final ch = text.codeUnitAt(index);
  return ch >= 0x30 && ch <= 0x39;
}

/// Whether the character at the index is a plus or a minus sign.
bool _isSignAt(String text, int index) =>
    index < text.length && (text[index] == '+' || text[index] == '-');

/// The index after the digits that start at [pos].
int _skipDigits(String text, int pos) {
  while (_isDigitAt(text, pos)) {
    pos++;
  }
  return pos;
}

/// The index after the exponent that starts at [pos]: [pos] itself when there is none, -1 when
/// it has no digits.
int _exponentEnd(String text, int pos) {
  if (pos >= text.length || (text[pos] != 'e' && text[pos] != 'E')) {
    return pos;
  }
  var end = pos + 1;
  if (_isSignAt(text, end)) {
    end++;
  }
  return _isDigitAt(text, end) ? _skipDigits(text, end) : -1;
}

double _scaleByPowerOfTwo(double value, int power) {
  // In steps, so that the intermediate value doesn't overflow early.
  if (power > 4000) {
    return double.infinity;
  }
  if (power < -4000) {
    return 0.0;
  }
  var ret = value;
  var rest = power;
  final step = math.pow(2.0, 500).toDouble();
  while (rest > 500) {
    ret *= step;
    rest -= 500;
  }
  while (rest < -500) {
    ret /= step;
    rest += 500;
  }
  return ret * math.pow(2.0, rest).toDouble();
}

String _monthToSecond(DateTime utc) =>
    '${pad(utc.month, 2)}${pad(utc.day, 2)}${pad(utc.hour, 2)}${pad(utc.minute, 2)}${pad(utc.second, 2)}';

final class _TimeParser {
  _TimeParser(this._text, this._node);

  final String _text;
  final Node _node;
  int _pos = 0;

  bool get hasDigit {
    if (_pos >= _text.length) {
      return false;
    }
    final c = _text.codeUnitAt(_pos);
    return c >= 0x30 && c <= 0x39;
  }

  int digits(int count) {
    var value = 0;
    for (var i = 0; i < count; i++) {
      if (!hasDigit) {
        throw _invalid();
      }
      value = value * 10 + (_text.codeUnitAt(_pos++) - 0x30);
    }
    return value;
  }

  BigInt fraction(BigInt unitTicks) {
    if (_pos >= _text.length || (_text[_pos] != '.' && _text[_pos] != ',')) {
      return BigInt.zero;
    }
    _pos++;
    if (!hasDigit) {
      throw _invalid();
    }
    final start = _pos;
    while (hasDigit) {
      _pos++;
    }
    // As precise as a .NET decimal: the digits after the 28th change nothing.
    final digits = _text.substring(start, math.min(_pos, start + 28));
    return unitTicks * BigInt.parse(digits) ~/ BigInt.from(10).pow(digits.length);
  }

  int? zone(bool required) {
    if (_pos >= _text.length) {
      if (required) {
        throw _invalid();
      }
      return null;
    }
    final c = _text[_pos];
    if (c == 'Z') {
      _pos++;
      return 0;
    }
    if (c != '+' && c != '-') {
      throw _invalid();
    }
    _pos++;
    final hours = digits(2);
    final minutes = hasDigit ? digits(2) : 0;
    if (hours > 14 || minutes > 59) {
      throw _invalid();
    }
    final offset = hours * 60 + minutes;
    return c == '-' ? -offset : offset;
  }

  void end() {
    if (_pos != _text.length) {
      throw _invalid();
    }
  }

  Asn1Time build(int year, int month, int day, int hour, int minute, int second,
      BigInt fractionTicks, int? offsetMinutes) {
    // hour 24 is not accepted (X.680 allows it only for the end of a day in some profiles).
    final time = buildTime(year, month, day, hour, minute, second, fractionTicks, offsetMinutes);
    if (time == null) {
      throw _invalid();
    }
    return time;
  }

  Asn1ParseException _invalid() =>
      Asn1ParseException('Invalid time value ${forMessage(_text)} (offset ${_node.offset}).');
}
