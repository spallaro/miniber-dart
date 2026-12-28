// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

part of '../schema.dart';

// JSON for the JSON Encoding Rules (X.697): a reader and a writer of their own, as in the .NET
// library, so that numbers of any size and the positions of the errors are the same.

enum _JsonKind { asn1Null, asn1True, asn1False, number, string, array, object }

final class _JsonValue {
  /// [position] is where the value starts in the text, for error messages.
  _JsonValue(this.position);

  final int position;
  _JsonKind kind = _JsonKind.asn1Null;

  /// The text of a string, or a number as written.
  String text = '';
  final List<_JsonValue> items = [];
  final List<(String, _JsonValue)> members = [];

  String describe() => switch (kind) {
        _JsonKind.asn1Null => 'null',
        _JsonKind.asn1True || _JsonKind.asn1False => 'a boolean',
        _JsonKind.number => 'a number',
        _JsonKind.string => 'a string',
        _JsonKind.array => 'an array',
        _JsonKind.object => 'an object',
      };

  _JsonValue? member(String name) {
    for (final (key, value) in members) {
      if (key == name) {
        return value;
      }
    }
    return null;
  }
}

/// Levels of nesting read in JSON and in XML.
const _maxTextDepth = 64;

/// The values a JSON text can hold, the arrays and objects and what is in them, and the elements
/// an XML text can hold: each one takes many times the memory of its text.
const _maxTextValues = 1000000;

/// The characters of an INTEGER read from JSON and XML, and written: reading and writing a
/// number in decimal take a time that grows with the square of its length.
const _maxIntegerText = 4096;

/// A character that XML can't hold.
final class _NotWritable implements Exception {
  _NotWritable(this.message);

  final String message;
}

/// Writes a text. A value that can't be written is an error of the data when it came from a
/// decoded element, and of the caller when the values were given.
String _writeText(bool decoded, String Function() write) {
  try {
    return write();
  } on _NotWritable catch (ex) {
    final error = ArgumentError(ex.message);
    throw decoded ? Asn1ParseException(ex.message, cause: error) : error;
  }
}

const _maxIntegerTextOctets = 1702;

/// The digits of an INTEGER or of an ENUMERATED, with its sign: no more characters than are
/// read back.
String _integerText(Asn1Element e) {
  final value = e.integer;
  // Writing the digits of a number takes a time that grows with the square of its length. No
  // number of more than 1702 octets is that short (256^1701 > 10^4096): it is not converted.
  if (value.bitLength ~/ 8 + 1 <= _maxIntegerTextOctets) {
    final text = value.toString();
    if (text.length <= _maxIntegerText) {
      return text;
    }
  }
  // Whoever gave the number, as when it is read.
  throw Asn1ParseException('${e.name}: the integer is too long to be written as text '
      '(more than $_maxIntegerText characters).');
}

/// The text between the quotes [forMessage] puts around it.
String _unquoted(String text) {
  var result = forMessage(text);
  if (result.startsWith('"')) {
    result = result.substring(1);
  }
  if (result.endsWith('"')) {
    result = result.substring(0, result.length - 1);
  }
  return result;
}

// ---------------------------------------------------------------
// Reader.
// ---------------------------------------------------------------

Asn1ParseException _jsonError(String message, int position) =>
    Asn1ParseException('Invalid JSON: $message (position $position).');

bool _isDigitAt(String text, int index) {
  if (index >= text.length) {
    return false;
  }
  final c = text.codeUnitAt(index);
  return c >= 0x30 && c <= 0x39;
}

/// The value of a hexadecimal digit, given by its code; -1 for anything else.
int _hexDigitValue(int c) {
  if (c >= 0x30 && c <= 0x39) {
    return c - 0x30;
  }
  if (c >= 0x61 && c <= 0x66) {
    return c - 0x61 + 10;
  }
  if (c >= 0x41 && c <= 0x46) {
    return c - 0x41 + 10;
  }
  return -1;
}

/// The number written with digits alone (no sign, no spaces) in a part of a text, in base 10 or
/// 16; null if it is not one.
int? _tryNumber(String text, int start, int count, int numberBase) {
  if (count <= 0 || count > 7 || start + count > text.length) {
    return null;
  }
  var value = 0;
  for (var i = start; i < start + count; i++) {
    final c = text.codeUnitAt(i);
    final digit = _hexDigitValue(c);
    if (digit < 0 || digit >= numberBase) {
      return null;
    }
    value = value * numberBase + digit;
  }
  return value;
}

final class _JsonReader {
  _JsonReader(this._json);

  final String _json;
  int _pos = 0;
  int _count = 0;

  _JsonValue parse() {
    final value = _read(1);
    _skipWhiteSpace();
    if (_pos != _json.length) {
      throw _jsonError('text after the value', _pos);
    }
    return value;
  }

  void _skipWhiteSpace() {
    while (_pos < _json.length) {
      final c = _json.codeUnitAt(_pos);
      if (c != 0x20 && c != 0x09 && c != 0x0d && c != 0x0a) {
        break;
      }
      _pos++;
    }
  }

  bool _at(String ch) => _pos < _json.length && _json[_pos] == ch;

  _JsonValue _read(int depth) {
    if (depth > _maxTextDepth) {
      throw _jsonError('more than $_maxTextDepth levels of nesting', _pos);
    }
    _skipWhiteSpace();
    if (++_count > _maxTextValues) {
      throw _jsonError('more than $_maxTextValues values', _pos);
    }
    if (_pos >= _json.length) {
      throw _jsonError('the text ends before a value', _pos);
    }
    final value = _JsonValue(_pos);
    final c = _json[_pos];
    switch (c) {
      case '{':
        _readObject(value, depth);
      case '[':
        _readArray(value, depth);
      case '"':
        value
          ..kind = _JsonKind.string
          ..text = _readString();
      default:
        _readLiteral(value, c);
    }
    return value;
  }

  /// The members of an object, which starts here.
  void _readObject(_JsonValue value, int depth) {
    value.kind = _JsonKind.object;
    _pos++;
    _skipWhiteSpace();
    if (_at('}')) {
      _pos++;
      return;
    }
    final names = <String>{};
    for (;;) {
      final name = _readMemberName(names);
      value.members.add((name, _read(depth + 1)));
      _skipWhiteSpace();
      if (_at(',')) {
        _pos++;
        continue;
      }
      if (_at('}')) {
        _pos++;
        return;
      }
      throw _jsonError('"," or "}" expected', _pos);
    }
  }

  /// The name of a member, not among those already read, and the ":" after it.
  String _readMemberName(Set<String> names) {
    _skipWhiteSpace();
    if (!_at('"')) {
      throw _jsonError('a member name expected', _pos);
    }
    final namePosition = _pos;
    final name = _readString();
    if (!names.add(name)) {
      throw _jsonError('member "${_unquoted(name)}" is repeated', namePosition);
    }
    _skipWhiteSpace();
    if (!_at(':')) {
      throw _jsonError('":" expected', _pos);
    }
    _pos++;
    return name;
  }

  /// The items of an array, which starts here.
  void _readArray(_JsonValue value, int depth) {
    value.kind = _JsonKind.array;
    _pos++;
    _skipWhiteSpace();
    if (_at(']')) {
      _pos++;
      return;
    }
    for (;;) {
      value.items.add(_read(depth + 1));
      _skipWhiteSpace();
      if (_at(',')) {
        _pos++;
        continue;
      }
      if (_at(']')) {
        _pos++;
        return;
      }
      throw _jsonError('"," or "]" expected', _pos);
    }
  }

  /// true, false, null or a number, which starts here with the character [c].
  void _readLiteral(_JsonValue value, String c) {
    if (_word('true')) {
      value.kind = _JsonKind.asn1True;
    } else if (_word('false')) {
      value.kind = _JsonKind.asn1False;
    } else if (_word('null')) {
      value.kind = _JsonKind.asn1Null;
    } else if (c == '-' || _isDigitAt(_json, _pos)) {
      value
        ..kind = _JsonKind.number
        ..text = _readNumber();
    } else {
      throw _jsonError('a value expected', _pos);
    }
  }

  bool _word(String word) {
    if (!_json.startsWith(word, _pos)) {
      return false;
    }
    _pos += word.length;
    return true;
  }

  /// RFC 8259 6: [-] int [frac] [exp], without leading zeros.
  String _readNumber() {
    final start = _pos;
    if (_at('-')) {
      _pos++;
    }
    final digits = _pos;
    _skipDigits();
    if (_pos == digits || (_json[digits] == '0' && _pos - digits > 1)) {
      throw _jsonError('invalid number', start);
    }
    if (_at('.')) {
      final fraction = ++_pos;
      _skipDigits();
      if (_pos == fraction) {
        throw _jsonError('invalid number', start);
      }
    }
    _skipExponent(start);
    return _json.substring(start, _pos);
  }

  /// Goes past the digits that are here, if any.
  void _skipDigits() {
    while (_isDigitAt(_json, _pos)) {
      _pos++;
    }
  }

  /// The exponent of the number that starts at [start], if there is one here.
  void _skipExponent(int start) {
    if (!_at('e') && !_at('E')) {
      return;
    }
    _pos++;
    if (_at('+') || _at('-')) {
      _pos++;
    }
    final exponent = _pos;
    _skipDigits();
    if (_pos == exponent) {
      throw _jsonError('invalid number', start);
    }
  }

  String _readString() {
    final start = _pos++;
    final text = StringBuffer();
    for (;;) {
      if (_pos >= _json.length) {
        throw _jsonError('string not closed', start);
      }
      final c = _json.codeUnitAt(_pos++);
      if (c == 0x22) {
        return text.toString();
      }
      if (c < 0x20) {
        throw _jsonError('control character in a string', _pos - 1);
      }
      if (c != 0x5c) {
        text.writeCharCode(c);
        continue;
      }
      _readEscape(text, start);
    }
  }

  /// What follows a backslash in the string that starts at [start]: the character it stands for.
  void _readEscape(StringBuffer text, int start) {
    if (_pos >= _json.length) {
      throw _jsonError('string not closed', start);
    }
    final escape = _json[_pos++];
    switch (escape) {
      case '"':
        text.write('"');
      case r'\':
        text.write(r'\');
      case '/':
        text.write('/');
      case 'b':
        text.write('\b');
      case 'f':
        text.write('\f');
      case 'n':
        text.write('\n');
      case 'r':
        text.write('\r');
      case 't':
        text.write('\t');
      case 'u':
        final unit = _tryNumber(_json, _pos, 4, 16);
        if (unit == null) {
          throw _jsonError(r'invalid \u escape', _pos - 2);
        }
        text.writeCharCode(unit);
        _pos += 4;
      default:
        throw _jsonError('invalid escape', _pos - 2);
    }
  }
}

_JsonValue _parseJson(String json) => _JsonReader(json).parse();

// ---------------------------------------------------------------
// Writer.
// ---------------------------------------------------------------

// What a JSON string can't have as it is: the quote, the backslash and the control characters.
final RegExp _toEscape = RegExp(r'["\\\u0000-\u001f]');

final class _JsonWriter {
  _JsonWriter(this._indented);

  final bool _indented;
  final StringBuffer _out = StringBuffer();
  int _level = 0;

  @override
  String toString() => _out.toString();

  void raw(String text) => _out.write(text);

  void string(String text) {
    if (!_toEscape.hasMatch(text)) {
      _out
        ..write('"')
        ..write(text)
        ..write('"');
      return;
    }
    _out.write('"');
    for (var i = 0; i < text.length; i++) {
      final code = text.codeUnitAt(i);
      switch (code) {
        case 0x22:
          _out.write(r'\"');
        case 0x5c:
          _out.write(r'\\');
        case 0x0a:
          _out.write(r'\n');
        case 0x0d:
          _out.write(r'\r');
        case 0x09:
          _out.write(r'\t');
        default:
          if (code < 0x20) {
            _out
              ..write(r'\u')
              ..write(code.toRadixString(16).toUpperCase().padLeft(4, '0'));
          } else {
            _out.writeCharCode(code);
          }
      }
    }
    _out.write('"');
  }

  void open(String bracket) {
    _out.write(bracket);
    _level++;
  }

  /// Before each member or item: the separator, and the line break when indented.
  void next(bool first) {
    if (!first) {
      _out.write(',');
    }
    _newLine();
  }

  void name(String name) {
    string(name);
    _out.write(_indented ? ': ' : ':');
  }

  void close(String bracket, bool empty) {
    _level--;
    if (!empty) {
      _newLine();
    }
    _out.write(bracket);
  }

  void _newLine() {
    if (_indented) {
      _out
        ..write('\n')
        ..write(' ' * (_level * 2));
    }
  }
}

/// Upper-case hexadecimal digits, without spaces.
String _compactHex(Uint8List bytes) {
  final text = StringBuffer();
  for (final b in bytes) {
    text.write(hex2(b));
  }
  return text.toString();
}

/// A REAL as .NET writes a double: the shortest digits that give the number back, with an
/// exponent ("1E+20", "1E-05") from 17 digits before the point and from 4 zeros after it.
String _realText(double value) {
  if (value == 0) {
    return '0';
  }
  final scientific = value.toStringAsExponential();
  final at = scientific.indexOf('e');
  final exponent = int.parse(scientific.substring(at + 1));
  final negative = scientific.startsWith('-');
  final digits = scientific.substring(negative ? 1 : 0, at).replaceAll('.', '');
  final String text;
  if (exponent >= 17 || exponent < -4) {
    final size = exponent.abs();
    text = '${digits[0]}${digits.length > 1 ? '.${digits.substring(1)}' : ''}'
        '${exponent < 0 ? 'E-' : 'E+'}${size < 10 ? '0' : ''}$size';
  } else if (exponent < 0) {
    text = '0.${'0' * (-exponent - 1)}$digits';
  } else if (digits.length <= exponent + 1) {
    text = '$digits${'0' * (exponent + 1 - digits.length)}';
  } else {
    text = '${digits.substring(0, exponent + 1)}.${digits.substring(exponent + 1)}';
  }
  return negative ? '-$text' : text;
}

/// The node of a value the schema has no type for: of an ANY, of an unknown alternative.
Node? _untypedNode(Asn1Element e) {
  if (e.kind == Asn1TypeKind.choice) {
    final chosen = e.chosen?.value;
    return chosen is Node ? chosen : null;
  }
  final value = e.value;
  return value is Node ? value : e.node;
}

/// The number of bits of a BIT STRING whose size a constraint fixes, "(SIZE (n))", written at
/// the position or at a type it refers to: such a value is a plain string of digits in JER.
int? _fixedBitSize(Asn1Type? position) {
  var type = position;
  for (var guard = 0; type != null && guard < 1000; guard++) {
    final text = type.constraint?.replaceAll(' ', '');
    if (text != null && text.startsWith('(SIZE(') && text.endsWith('))')) {
      final size = _tryNumber(text, 6, text.length - 8, 10);
      if (size != null) {
        return size;
      }
    }
    type = type.kind == Asn1TypeKind.reference ? type.target : null;
  }
  return null;
}

void _writeJson(_JsonWriter w, Asn1Element e, Asn1Type position) {
  switch (e.kind) {
    case Asn1TypeKind.sequence || Asn1TypeKind.set:
      _writeJsonFields(w, e);
    case Asn1TypeKind.sequenceOf || Asn1TypeKind.setOf:
      _writeJsonItems(w, e);
    case Asn1TypeKind.boolean:
      w.raw(e.boolean ? 'true' : 'false');
    case Asn1TypeKind.integer:
      w.raw(_integerText(e));
    case Asn1TypeKind.enumerated:
      // The name of the item; an item of a later version has none: its number.
      final named = e.namedValue;
      if (named != null) {
        w.string(named);
      } else {
        w.raw(_integerText(e));
      }
    case Asn1TypeKind.asn1Null:
      w.raw('null');
    case Asn1TypeKind.real:
      _writeJsonReal(w, e.real);
    case Asn1TypeKind.bitString:
      _writeJsonBits(w, e.bits, position);
    case Asn1TypeKind.objectIdentifier || Asn1TypeKind.relativeOid:
      w.string(e.objectIdentifier);
    case Asn1TypeKind.characterString || Asn1TypeKind.time:
      w.string(e.text);
    default:
      _writeJsonOther(w, e);
  }
}

/// A SEQUENCE or SET: an object with a member for each component that is there.
void _writeJsonFields(_JsonWriter w, Asn1Element e) {
  w.open('{');
  var first = true;
  for (final field in e.fields) {
    if (field.isDefault) {
      continue;
    }
    w.next(first);
    first = false;
    w.name(field.name);
    _writeJson(w, field, field.type);
  }
  w.close('}', first);
}

/// A SEQUENCE OF or SET OF: an array.
void _writeJsonItems(_JsonWriter w, Asn1Element e) {
  w.open('[');
  var first = true;
  for (final item in e.items) {
    w.next(first);
    first = false;
    _writeJson(w, item, item.type);
  }
  w.close(']', first);
}

/// A REAL: a number, or the string of a special value.
void _writeJsonReal(_JsonWriter w, double real) {
  if (real.isNaN) {
    w.string('NaN');
  } else if (real == double.infinity) {
    w.string('INF');
  } else if (real == double.negativeInfinity) {
    w.string('-INF');
  } else if (real == 0 && real.isNegative) {
    w.string('-0');
  } else {
    w.raw(_realText(real));
  }
}

/// A BIT STRING: its octets alone when a constraint fixes the size, with the length otherwise.
void _writeJsonBits(_JsonWriter w, BitString bits, Asn1Type position) {
  if (_fixedBitSize(position) == bits.length) {
    w.string(_compactHex(bits.bytes));
  } else {
    w
      ..open('{')
      ..next(true)
      ..name('value')
      ..string(_compactHex(bits.bytes))
      ..next(false)
      ..name('length')
      ..raw(bits.length.toString())
      ..close('}', false);
  }
}

/// A CHOICE, an OCTET STRING and a value whose type the schema doesn't say.
void _writeJsonOther(_JsonWriter w, Asn1Element e) {
  final choice = e.choice;
  final chosen = e.chosen;
  final defined = e.definedValue;
  if (e.kind == Asn1TypeKind.choice && choice != null && chosen != null) {
    w
      ..open('{')
      ..next(true)
      ..name(choice);
    _writeJson(w, chosen, chosen.type);
    w.close('}', false);
  } else if (e.kind == Asn1TypeKind.octetString && defined == null) {
    w.string(_compactHex(e.bytes));
  } else if ((e.kind == Asn1TypeKind.octetString ||
          e.kind == Asn1TypeKind.any ||
          e.kind == Asn1TypeKind.openType) &&
      defined != null) {
    // OCTET STRING (CONTAINING Type), and an ANY or open type whose type was found: the value
    // (X.697 24.2).
    _writeJson(w, defined, defined.type);
  } else {
    // No type to write it with: the BER encoding of the value, as hexadecimal digits.
    final node = _untypedNode(e);
    w.string(node == null ? '' : _compactHex(tree.encode([node], EncodingRules.ber)));
  }
}

// ---------------------------------------------------------------
// From JSON to the values encode takes.
// ---------------------------------------------------------------

Asn1ParseException _jsonExpected(String path, String expected, _JsonValue found) =>
    Asn1ParseException(
        '$path: $expected expected, found ${found.describe()} (position ${found.position}).');

Uint8List _jsonBytes(String hex, String path, _JsonValue at) {
  if (hex.length.isOdd) {
    throw Asn1ParseException(
        '$path: an even number of hexadecimal digits expected (position ${at.position}).');
  }
  final bytes = Uint8List(hex.length ~/ 2);
  for (var i = 0; i < bytes.length; i++) {
    final octet = _tryNumber(hex, i * 2, 2, 16);
    if (octet == null) {
      throw Asn1ParseException('$path: hexadecimal digits expected (position ${at.position}).');
    }
    bytes[i] = octet;
  }
  return bytes;
}

BigInt _jsonInteger(_JsonValue json, String path) {
  // An integer: no fraction, no exponent. At most 4096 characters: parsing is not linear.
  final text = json.text;
  if (json.kind != _JsonKind.number ||
      text.contains('.') ||
      text.contains('e') ||
      text.contains('E') ||
      text.length > _maxIntegerText) {
    throw _jsonExpected(path, 'an integer', json);
  }
  return BigInt.parse(text);
}

BitString _jsonBits(Uint8List bytes, int length, String path, _JsonValue at) {
  final unused = bytes.length * 8 - length;
  if (length < 0 || unused < 0 || unused > 7) {
    throw Asn1ParseException(
        "$path: $length bits don't match ${bytes.length} octets (position ${at.position}).");
  }
  return BitString(bytes, unused);
}

/// True if a value of the type can be a JSON string: then a string is the value, and can't be
/// told from the hexadecimal digits of an encoding.
bool _jsonIsString(Asn1Type type) => switch (type.resolve()?.kind) {
      Asn1TypeKind.sequence ||
      Asn1TypeKind.set ||
      Asn1TypeKind.sequenceOf ||
      Asn1TypeKind.setOf ||
      Asn1TypeKind.choice ||
      Asn1TypeKind.boolean ||
      Asn1TypeKind.integer ||
      Asn1TypeKind.asn1Null =>
        false,
      _ => true,
    };

/// The text of a JSON string; anything else is not what is [expected].
String _jsonStringOf(_JsonValue json, String path, String expected) {
  if (json.kind != _JsonKind.string) {
    throw _jsonExpected(path, expected, json);
  }
  return json.text;
}

/// The type behind the references of a position, for a value read from JSON or XML; null if a
/// reference has no target.
Asn1Type? _textTypeBehind(Asn1Type position, String path) {
  Asn1Type? t = position;
  for (var guard = 0; t != null && t.kind == Asn1TypeKind.reference; guard++) {
    if (guard > 1000) {
      throw Asn1ParseException('$path: references loop.');
    }
    t = t.target;
  }
  return t;
}

bool _onlyDecimalDigits(String text) {
  if (text.isEmpty) {
    return false;
  }
  for (var i = 0; i < text.length; i++) {
    if (!_isDigitAt(text, i)) {
      return false;
    }
  }
  return true;
}

final class _JsonToValues {
  // Contents constraints inside contents constraints, the levels being read.
  var _containedLevels = 0;

  // The SEQUENCE and SET values being read, the innermost last, each with the components read
  // so far.
  final List<_BuildFrame> _reading = [];

  /// The value encode takes for the type, from its JSON form.
  Object? read(_JsonValue json, Asn1Type position, String path) {
    final t = _textTypeBehind(position, path);
    switch (t?.kind) {
      case Asn1TypeKind.sequence || Asn1TypeKind.set:
        return _fields(json, t!, path);
      case Asn1TypeKind.sequenceOf || Asn1TypeKind.setOf:
        if (json.kind != _JsonKind.array) {
          throw _jsonExpected(path, 'an array', json);
        }
        return [
          for (var i = 0; i < json.items.length; i++)
            read(json.items[i], t!.elementType!, '$path[$i]')
        ];
      case Asn1TypeKind.choice:
        return _alternative(json, t!, path);
      case Asn1TypeKind.boolean:
        return _boolean(json, path);
      case Asn1TypeKind.integer:
        return _jsonInteger(json, path);
      case Asn1TypeKind.enumerated:
        return _enumerated(json, path);
      case Asn1TypeKind.asn1Null:
        if (json.kind != _JsonKind.asn1Null) {
          throw _jsonExpected(path, 'null', json);
        }
        return null;
      case Asn1TypeKind.real:
        return _real(json, path);
      case Asn1TypeKind.bitString:
        return _bits(json, position, path);
      case Asn1TypeKind.octetString:
        return _octets(json, position, path);
      case Asn1TypeKind.objectIdentifier ||
            Asn1TypeKind.relativeOid ||
            Asn1TypeKind.characterString ||
            Asn1TypeKind.time:
        return _jsonStringOf(json, path, 'a string');
      default:
        // ANY, open types, types of modules not given: the BER encoding, as hexadecimal digits.
        return _jsonBytes(
            _jsonStringOf(json, path, 'the hexadecimal digits of a BER encoding'), path, json);
    }
  }

  /// A CHOICE: an object with one member, the alternative.
  Asn1Choice _alternative(_JsonValue json, Asn1Type t, String path) {
    if (json.kind != _JsonKind.object || json.members.length != 1) {
      throw _jsonExpected(path, 'an object with one member, the alternative,', json);
    }
    final (name, value) = json.members[0];
    final alternative = t.components.find((c) => c.name == name);
    if (alternative == null) {
      throw Asn1ParseException('$path: ${forMessage(name)} is not an alternative of $t '
          '(position ${value.position}).');
    }
    return Asn1Choice(alternative.name, read(value, alternative.type, '$path.${alternative.name}'));
  }

  /// The value of a BOOLEAN: true or false.
  bool _boolean(_JsonValue json, String path) {
    if (json.kind == _JsonKind.asn1True) {
      return true;
    }
    if (json.kind == _JsonKind.asn1False) {
      return false;
    }
    throw _jsonExpected(path, 'true or false', json);
  }

  /// An ENUMERATED: the name of an item; a number for an item of a later version.
  Object _enumerated(_JsonValue json, String path) {
    if (json.kind == _JsonKind.string) {
      return json.text;
    }
    if (json.kind == _JsonKind.number) {
      return _jsonInteger(json, path);
    }
    throw _jsonExpected(path, 'the name of an item', json);
  }

  /// A REAL: a number, or the string of a special value.
  double _real(_JsonValue json, String path) {
    if (json.kind == _JsonKind.number) {
      return double.parse(json.text);
    }
    if (json.kind == _JsonKind.string) {
      switch (json.text) {
        case 'INF':
          return double.infinity;
        case '-INF':
          return double.negativeInfinity;
        case 'NaN' || 'NAN':
          return double.nan;
        case '-0':
          return -0.0;
      }
    }
    throw _jsonExpected(path, 'a number, "INF", "-INF", "NaN" or "-0"', json);
  }

  /// A BIT STRING: hexadecimal digits, or an object with them and the number of bits.
  BitString _bits(_JsonValue json, Asn1Type position, String path) {
    if (json.kind == _JsonKind.string) {
      // The size is fixed by a constraint; without one, every digit counts.
      final bytes = _jsonBytes(json.text, path, json);
      return _jsonBits(bytes, _fixedBitSize(position) ?? bytes.length * 8, path, json);
    }
    final value = json.kind == _JsonKind.object ? json.member('value') : null;
    final length = json.kind == _JsonKind.object ? json.member('length') : null;
    final bitLength = length != null &&
            length.kind == _JsonKind.number &&
            length.text.length <= 10 &&
            _onlyDecimalDigits(length.text)
        ? int.parse(length.text)
        : null;
    if (value == null ||
        value.kind != _JsonKind.string ||
        bitLength == null ||
        bitLength > int32Max ||
        json.members.length != 2) {
      throw _jsonExpected(
          path, 'hexadecimal digits, or an object with "value" and "length",', json);
    }
    return _jsonBits(_jsonBytes(value.text, path, value), bitLength, path, json);
  }

  /// An OCTET STRING: hexadecimal digits, or the value its contents constraint says.
  Uint8List _octets(_JsonValue json, Asn1Type position, String path) {
    final inside = _containedLevels < _maxContainedDepth ? _plainContained(position) : null;
    if (inside != null && (json.kind != _JsonKind.string || _jsonIsString(inside))) {
      // OCTET STRING (CONTAINING Type): the value in it. A type can be the contents of itself:
      // after the levels decoding reads, the value is the octets.
      _containedLevels++;
      try {
        return tree.encode(
            [_nodeFromText(inside, read(json, inside, path), path, 'JSON')], EncodingRules.der);
      } finally {
        _containedLevels--;
      }
    }
    return _jsonBytes(_jsonStringOf(json, path, 'hexadecimal digits'), path, json);
  }

  Map<String, Object?> _fields(_JsonValue json, Asn1Type t, String path) {
    if (json.kind != _JsonKind.object) {
      throw _jsonExpected(path, 'an object', json);
    }
    final fields = <String, Object?>{};
    _reading.add(_BuildFrame(t, fields));
    final fromTable = <(Asn1Component, _JsonValue)>[];
    for (final (name, value) in json.members) {
      final component = t.components.find((c) => c.name == name);
      if (component == null) {
        // A component of a later version of an extensible type: nothing to read it with.
        if (t.isExtensible) {
          continue;
        }
        throw Asn1ParseException('$path: ${forMessage(name)} is not a component of $t '
            '(position ${value.position}).');
      }
      if (_tableOfComponent(component.type).open != null) {
        // Its type is said by another component: read after the others.
        fromTable.add((component, value));
        continue;
      }
      fields[component.name] = read(value, component.type, '$path.${component.name}');
    }
    for (final (component, member) in fromTable) {
      fields[component.name] = _fromTable(component, member, path);
    }
    _reading.removeLast();
    return fields;
  }

  /// The value of a component whose type is said by another component, read after the others.
  Object? _fromTable(Asn1Component component, _JsonValue member, String path) {
    final (:open, :shape) = _tableOfComponent(component.type);
    final found = _typeFromTable(open!, (reference) => _identifyIn(_reading, reference)).type;
    final memberPath = '$path.${component.name}';
    if (shape != _TableShape.items) {
      return _ofFound(member, found, component.type, memberPath, shape == _TableShape.contents);
    }
    if (found == null || member.kind != _JsonKind.array) {
      return _ofFound(member, null, component.type, memberPath, false);
    }
    final elementType = component.type.resolve()!.elementType!;
    return [
      for (var i = 0; i < member.items.length; i++)
        _ofFound(member.items[i], found, elementType, '$memberPath[$i]', false)
    ];
  }

  /// A value whose type was found in an object set: read with that type. Without one, or for a
  /// string where the type has none, the hexadecimal digits of an encoding, as the position
  /// says.
  Object? _ofFound(
      _JsonValue json, Asn1Type? found, Asn1Type position, String path, bool contents) {
    if (found == null || (json.kind == _JsonKind.string && !_jsonIsString(found))) {
      return read(json, position, path);
    }
    final node = _nodeFromText(found, read(json, found, path), path, 'JSON');
    return contents ? tree.encode([node], EncodingRules.der) : node;
  }
}

// ---------------------------------------------------------------
// What Asn1Schema offers.
// ---------------------------------------------------------------

/// A value read from JSON or XML, of a type found for it: as a node, which says by itself what
/// it is.
Node _nodeFromText(Asn1Type type, Object? value, String path, String format) {
  try {
    return _SchemaEncoder().build(type, value, path);
  } on ArgumentError catch (ex) {
    throw Asn1ParseException('Invalid $format value: ${_messageOf(ex)}', cause: ex);
  }
}

/// The element to write as text: the one given, or the value of a type, encoded and read back.
Asn1Element _elementOf(Asn1Schema schema, Object first, Object? value) {
  if (first is Asn1Element) {
    return first;
  }
  final type = _typeOf(schema, first);
  final node = value is Asn1Element
      ? _buildDecoded(() => _buildNode(schema, type, value))
      : _buildNode(schema, type, value);
  return _decodeNode(schema, node, type, DecodeOptions.none, null);
}

/// True if what is written as text is a decoded element: its values came from data.
bool _isDecoded(Object first, Object? value) => first is Asn1Element || value is Asn1Element;

/// The node of a decoded element. Its values came from data, and nothing checked the contents of
/// some when they were decoded: one that can't be encoded is an error of the data.
Node _buildDecoded(Node Function() build) {
  try {
    return build();
  } on ArgumentError catch (ex) {
    throw Asn1ParseException(_messageOf(ex), cause: ex);
  }
}

/// The value read from a text, as the element of its type.
Asn1Element _elementFromText(
    Asn1Schema schema, Asn1Type type, Object? value, DecodeOptions options, String format) {
  final Node node;
  try {
    node = _buildNode(schema, type, value);
  } on ArgumentError catch (ex) {
    // The values came from the text: an invalid one is an error of the data.
    throw Asn1ParseException('Invalid $format value: ${_messageOf(ex)}', cause: ex);
  }
  return _decodeNode(
      schema,
      node,
      type,
      options.has(DecodeOptions.checkConstraints)
          ? DecodeOptions.checkConstraints
          : DecodeOptions.none,
      null);
}

String _toJson(Asn1Element element, bool indented, bool decoded) => _writeText(decoded, () {
      final writer = _JsonWriter(indented);
      _writeJson(writer, element, element.type);
      return writer.toString();
    });

Asn1Element _fromJson(Asn1Schema schema, String json, Object type, DecodeOptions options) {
  final resolved = _typeOf(schema, type);
  final name = resolved.name ?? resolved.toString();
  final value = _JsonToValues().read(_parseJson(json), resolved, name);
  return _elementFromText(schema, resolved, value, options, 'JSON');
}
