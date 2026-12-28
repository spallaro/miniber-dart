// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

part of '../schema.dart';

/// A value decoded with a schema: its type, its value, and the node it came from.
///
/// The value accessors ([boolean], [integer], [text], [bytes]...) throw [StateError] when the
/// element is not of that kind. On a CHOICE element they read the chosen alternative, so
/// `element.get('notAfter')!.time` works whether notAfter is a UTCTime or a GeneralizedTime.
final class Asn1Element {
  Asn1Element._(this.name, this.type, this.definition, this.node);

  /// The component name, or the type name for the outermost element.
  final String name;

  /// The type as written at this position (it can be a reference, it has the tag).
  final Asn1Type type;

  /// The definition behind references, or null if it can't be resolved (import from a module
  /// not given).
  final Asn1Type? definition;

  /// The node the element was decoded from (with its tags); null for DEFAULT values not in the
  /// data.
  final Node? node;

  bool _isDefault = false;
  Object? _value;
  String? _namedValue;
  List<String> _namedBits = const [];
  List<Asn1Element> _fields = const [];
  List<Asn1Element> _items = const [];
  String? _choice;
  Asn1Element? _chosen;
  Asn1Element? _definedValue;
  List<Node> _unknownExtensions = const [];

  // The type of the contents constraint, when it depends on another component of the SEQUENCE.
  Asn1Type? _containedType;

  // The nesting level, in the data, of the node the value was read from (inside its explicit
  // tags).
  int _depth = 1;

  // UTCTime and GeneralizedTime, as written.
  String? _timeText;

  /// True if the component was absent and the element holds its DEFAULT value.
  bool get isDefault => _isDefault;

  /// The value: a [bool], a [BigInt], a [String], a [Uint8List], a [BitString], an [Asn1Time],
  /// a [Node] (ANY, open types and REAL), or null (NULL, constructed types, DEFAULT values that
  /// can't be represented).
  Object? get value => _value;

  /// INTEGER named number or ENUMERATED item of the value, if it has one.
  String? get namedValue => _namedValue;

  /// Names of the named bits set in a BIT STRING.
  List<String> get namedBits => _namedBits;

  /// Components of a SEQUENCE or SET that are present (or have a DEFAULT), in definition order.
  List<Asn1Element> get fields => _fields;

  /// Elements of a SEQUENCE OF or SET OF.
  List<Asn1Element> get items => _items;

  /// The name of the chosen alternative of a CHOICE (null for an unknown extension
  /// alternative).
  String? get choice => _choice;

  /// The chosen alternative of a CHOICE.
  Asn1Element? get chosen => _chosen;

  /// The value decoded with the type found for it, if any: for ANY DEFINED BY and open types,
  /// the type registered for the identifying component (the definedBy table) or the one the
  /// object set of the schema gives for it; for an OCTET STRING or BIT STRING with a contents
  /// constraint (CONTAINING), the value encoded in the string.
  Asn1Element? get definedValue => _definedValue;

  /// Components of an extensible SEQUENCE or SET that the schema doesn't know (later versions),
  /// as nodes.
  List<Node> get unknownExtensions => _unknownExtensions;

  /// The kind of [definition]; an open type if it can't be resolved.
  Asn1TypeKind get kind => definition?.kind ?? Asn1TypeKind.openType;

  /// The field with the given name, or null if absent (SEQUENCE, SET; on a CHOICE, of the
  /// chosen alternative).
  Asn1Element? field(String name) {
    final target = kind == Asn1TypeKind.choice ? _chosen : this;
    if (target != null) {
      for (final f in target._fields) {
        if (f.name == name) {
          return f;
        }
      }
    }
    return null;
  }

  /// The element at a path of field names separated by dots, e.g.
  /// "tbsCertificate.validity.notAfter". A CHOICE in the path can be crossed by naming its
  /// alternative or not. Null if any part is absent.
  Asn1Element? get(String path) {
    Asn1Element? current = this;
    for (final part in path.split('.')) {
      if (current == null) {
        return null;
      }
      if (current.kind == Asn1TypeKind.choice && current._choice == part) {
        current = current._chosen;
        continue;
      }
      current = current.field(part);
    }
    return current;
  }

  /// The value of a BOOLEAN.
  bool get boolean {
    final read = _read();
    final value = read._value;
    if (value is! bool || read.kind != Asn1TypeKind.boolean) {
      throw _notA('BOOLEAN');
    }
    return value;
  }

  /// The value of an INTEGER or of an ENUMERATED.
  BigInt get integer {
    final value = _read()._value;
    if (value is! BigInt) {
      throw _notA('INTEGER or ENUMERATED');
    }
    return value;
  }

  /// The value of an INTEGER or of an ENUMERATED as an [int], when it is one an int holds on
  /// every platform (up to 2^53 - 1). The value came from the data, so one that doesn't fit is
  /// an error of the data: [Asn1ParseException]. The value is not written: it can be huge.
  int get number {
    final value = integer;
    if (value < _safeMinimum || value > _safeMaximum) {
      final node = _read().node;
      throw Asn1ParseException(node != null
          ? "$name: the value doesn't fit a safe integer (offset ${node.offset})."
          : "$name: the value doesn't fit a safe integer.");
    }
    return value.toInt();
  }

  /// Character strings and times (as written).
  String get text {
    final read = _read();
    final value = read._value;
    final text = value is String ? value : read._timeText;
    if (text == null) {
      throw _notA('character string');
    }
    return text;
  }

  /// The value of an OCTET STRING.
  Uint8List get bytes {
    final value = _read()._value;
    if (value is! Uint8List) {
      throw _notA('OCTET STRING');
    }
    return value;
  }

  /// The value of a REAL (see [Node.readReal]). [value] stays the node of the REAL.
  double get real {
    final read = _read();
    final value = read._value;
    if (read.kind != Asn1TypeKind.real || value is! Node) {
      throw _notA('REAL');
    }
    return value.readReal();
  }

  /// The value of a BIT STRING.
  BitString get bits {
    final value = _read()._value;
    if (value is! BitString) {
      throw _notA('BIT STRING');
    }
    return value;
  }

  /// The value of an OBJECT IDENTIFIER or of a RELATIVE-OID, dotted.
  String get objectIdentifier {
    final read = _read();
    final value = read._value;
    if (read.kind != Asn1TypeKind.objectIdentifier && read.kind != Asn1TypeKind.relativeOid ||
        value is! String) {
      throw _notA('OBJECT IDENTIFIER');
    }
    return value;
  }

  /// The value of a UTCTime or GeneralizedTime; also of a DATE (at midnight) and of a
  /// DATE-TIME, which have no time zone and are given with offset 0.
  Asn1Time get time {
    final read = _read();
    final value = read._value;
    if (value is Asn1Time) {
      return value;
    }
    final time =
        read._dateDigits(UniversalTypes.date, 8) ?? read._dateDigits(UniversalTypes.dateTime, 14);
    if (time == null) {
      throw _notA('UTCTime, GeneralizedTime, DATE or DATE-TIME');
    }
    return time;
  }

  /// The value of a TIME-OF-DAY, as the seconds elapsed since midnight.
  int get timeOfDay {
    final time = _read()._dateDigits(UniversalTypes.timeOfDay, 6);
    if (time == null) {
      throw _notA('TIME-OF-DAY');
    }
    final date = time.dateTime;
    return date.hour * 3600 + date.minute * 60 + date.second;
  }

  /// DATE, TIME-OF-DAY and DATE-TIME are kept as text in [value]. Their digits are read with or
  /// without the separators of the value notation ("1985-11-06" or "19851106"): encoders
  /// differ.
  Asn1Time? _dateDigits(UniversalTypes type, int digits) {
    final text = _value;
    if (kind != Asn1TypeKind.time || definition?.universalType != type || text is! String) {
      return null;
    }
    final compact = text.replaceAll('-', '').replaceAll(':', '').replaceAll('T', '');
    final value = compact.length == digits && _onlyDecimalDigits(compact)
        ? _timeFromDigits(compact, digits)
        : null;
    if (value == null) {
      // The text came from the data.
      throw Asn1ParseException(node != null
          ? '$name: invalid $definition value ${forMessage(text)} (offset ${node!.offset}).'
          : '$name: invalid $definition value ${forMessage(text)}.');
    }
    return value;
  }

  Asn1Element _read() => kind == Asn1TypeKind.choice && _chosen != null ? _chosen!._read() : this;

  StateError _notA(String what) {
    final described = _read().definition?.toString() ?? 'of an unknown type';
    return StateError('$name is $described, not $what.');
  }

  /// The value in ASN.1-like notation (for debugging).
  @override
  String toString() {
    final text = StringBuffer();
    _write(text, 0);
    return text.toString();
  }

  void _write(StringBuffer sb, int indent) {
    switch (kind) {
      case Asn1TypeKind.sequence || Asn1TypeKind.set:
        sb.write('{');
        for (var i = 0; i < _fields.length; i++) {
          sb
            ..write(i == 0 ? '\n' : ',\n')
            ..write(' ' * ((indent + 1) * 2))
            ..write(_fields[i].name)
            ..write(' ');
          _fields[i]._write(sb, indent + 1);
        }
        sb
          ..write('\n')
          ..write(' ' * (indent * 2))
          ..write('}');
      case Asn1TypeKind.sequenceOf || Asn1TypeKind.setOf:
        sb.write('{');
        for (var i = 0; i < _items.length; i++) {
          sb.write(i == 0 ? ' ' : ', ');
          _items[i]._write(sb, indent);
        }
        sb.write(' }');
      case Asn1TypeKind.choice:
        sb
          ..write(_choice ?? '?')
          ..write(' : ');
        _chosen?._write(sb, indent);
      default:
        sb.write(_valueText());
        if (_definedValue != null) {
          sb.write(' -- ');
          _definedValue!._write(sb, indent);
        }
    }
  }

  String _valueText() {
    final value = _value;
    if (value == null) {
      return _absentText();
    }
    if (value is bool) {
      return value ? 'TRUE' : 'FALSE';
    }
    if (value is BigInt) {
      return _bigIntText(value);
    }
    if (value is String) {
      return _stringText(value);
    }
    if (value is Uint8List) {
      return "'${value.map(hex2).join()}'H";
    }
    if (value is BitString) {
      return "'$value'B";
    }
    if (value is Asn1Time) {
      return '"${_timeText ?? ''}"';
    }
    final node = value as Node;
    return '<${node.tag}, ${node.length} bytes>';
  }

  /// What stands for a value that is not there.
  String _absentText() {
    if (kind == Asn1TypeKind.asn1Null) {
      return 'NULL';
    }
    return _isDefault ? '(default)' : '-';
  }

  /// An INTEGER or ENUMERATED value, with its name if it has one.
  String _bigIntText(BigInt value) {
    // Writing a number in decimal takes time quadratic in its size, and the size comes from
    // the data: beyond 64 octets, only the size is written.
    final size = integerContents(value).length;
    if (size > 64) {
      return '<INTEGER, $size bytes>';
    }
    return _namedValue != null ? '$_namedValue($value)' : value.toString();
  }

  /// A value kept as text: an OBJECT IDENTIFIER as it is, a string between quotes.
  String _stringText(String value) =>
      kind == Asn1TypeKind.objectIdentifier || kind == Asn1TypeKind.relativeOid
          ? value
          : '"$value"';
}

/// The time written by the digits of a TIME-OF-DAY (6), of a DATE (8) or of a DATE-TIME (14); null
/// if they are not a time.
Asn1Time? _timeFromDigits(String compact, int digits) {
  if (digits == 6) {
    return buildTime(1, 1, 1, _digitsPart(compact, 0, 2), _digitsPart(compact, 2, 2),
        _digitsPart(compact, 4, 2), BigInt.zero, 0);
  }
  final withTime = digits == 14;
  return buildTime(
      _digitsPart(compact, 0, 4),
      _digitsPart(compact, 4, 2),
      _digitsPart(compact, 6, 2),
      withTime ? _digitsPart(compact, 8, 2) : 0,
      withTime ? _digitsPart(compact, 10, 2) : 0,
      withTime ? _digitsPart(compact, 12, 2) : 0,
      BigInt.zero,
      0);
}

/// The number written by some of the digits of a text.
int _digitsPart(String text, int start, int length) =>
    int.parse(text.substring(start, start + length));

final BigInt _safeMaximum = BigInt.parse('9007199254740991');
final BigInt _safeMinimum = -_safeMaximum;

/// A SEQUENCE or SET value for [Asn1Schema.encode]: field names and values, plus components of
/// later versions (kept from decoding) to be written after the known ones. Where there are no
/// such components, a plain `Map<String, Object?>` does.
final class Asn1Fields extends MapView<String, Object?> {
  /// The fields of the map given, or no fields.
  Asn1Fields([Map<String, Object?>? fields]) : super(fields ?? <String, Object?>{});

  /// Components unknown to the schema, encoded as they are after the known components.
  final List<Node> unknownExtensions = [];

  static Asn1Fields _from(Asn1Element element) {
    final fields = Asn1Fields();
    for (final f in element._fields) {
      if (!f._isDefault) {
        fields[f.name] = f;
      }
    }
    fields.unknownExtensions.addAll(element._unknownExtensions);
    return fields;
  }
}

/// A CHOICE value for [Asn1Schema.encode]: the name of the alternative and its value.
final class Asn1Choice {
  const Asn1Choice(this.alternative, this.value);

  final String alternative;
  final Object? value;
}
