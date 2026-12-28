// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

part of '../schema.dart';

// Encoding of values with the types of the schema.

String _describe(Object? value) => switch (value) {
      null => 'null',
      bool() => 'bool',
      String() => 'String',
      BigInt() => 'BigInt',
      int() => 'int',
      double() => 'double',
      Uint8List() => 'Uint8List',
      BitString() => 'BitString',
      Asn1Time() => 'Asn1Time',
      DateTime() => 'DateTime',
      Node() => 'Node',
      Asn1Element() => 'Asn1Element',
      Asn1Choice() => 'Asn1Choice',
      Map() => 'Map',
      Iterable() => 'List',
      _ => value.runtimeType.toString(),
    };

ArgumentError _expected(String path, String what, Object? value) =>
    ArgumentError('$path: expected $what, found ${_describe(value)}.');

String _messageOf(ArgumentError error) => error.message?.toString() ?? error.toString();

Node _guardBuild(String path, Node Function() build) {
  try {
    return build();
  } on ArgumentError catch (ex) {
    throw ArgumentError('$path: ${_messageOf(ex)}');
  }
}

Node _rawNode(Object? value, String path, String why) {
  if (value is Node) {
    return value;
  }
  if (value is Uint8List) {
    // Bytes that are not an encoding are an Asn1ParseException, as when they are decoded.
    final nodes = tree.decode(value);
    if (nodes.length != 1) {
      throw ArgumentError('$path: the bytes must hold exactly one encoded value.');
    }
    return nodes[0];
  }
  if (value is Asn1Element) {
    final inner = value.value;
    if (inner is Node) {
      return inner;
    }
  }
  throw ArgumentError('$path: $why: give a Node or its encoded bytes, found ${_describe(value)}.');
}

BigInt _toInteger(Asn1Type t, Object? value, String path) {
  if (value is BigInt) {
    return value;
  }
  // On the web every number is a double: only the ones that are whole, and exact, are taken.
  if (value is int && value.abs() <= 9007199254740991) {
    return BigInt.from(value);
  }
  if (value is String) {
    final named = t.namedNumbers.find((n) => n.name == value);
    if (named == null) {
      throw ArgumentError('$path: ${shortened(value)} is not a named number of $t.');
    }
    return named.number;
  }
  throw _expected(path, 'an integer or a named number', value);
}

final BigInt _int32Maximum = BigInt.from(int32Max);

BitString _toBitString(Asn1Type t, Object? value, String path) {
  if (value is BitString) {
    return value;
  }
  if (value is Uint8List) {
    return BitString(value);
  }
  if (value is Iterable && value.every((name) => name is String)) {
    // Named bits: the bits set, without trailing zero bits (X.690 11.2.2).
    final positions = <int>[];
    for (final name in value.cast<String>()) {
      final named = t.namedNumbers.find((n) => n.name == name);
      if (named == null || named.number < BigInt.zero || named.number > _int32Maximum) {
        throw ArgumentError('$path: ${shortened(name)} is not a named bit of $t.');
      }
      positions.add(named.number.toInt());
    }
    if (positions.isEmpty) {
      return BitString(Uint8List(0));
    }
    final length = positions.reduce(math.max) + 1;
    final data = Uint8List((length + 7) >> 3);
    for (final p in positions) {
      data[p >> 3] |= 0x80 >> (p % 8);
    }
    return BitString(data, data.length * 8 - length);
  }
  throw _expected(path, 'BitString, Uint8List or names of bits', value);
}

/// X.690 11.2.2: a BIT STRING with named bits is written without trailing zero bits, whatever
/// form the value was given in (DER and CER require it, BER allows it). Kept with a SIZE
/// constraint, whose lower bound can require them (the decoder doesn't check those either).
BitString _withoutTrailingZeroBits(Asn1Type t, Asn1Type position, BitString bits) {
  if (t.namedNumbers.isEmpty || _hasSizeConstraint(position)) {
    return bits;
  }
  var length = bits.length;
  while (length > 0 && !bits[length - 1]) {
    length--;
  }
  if (length == bits.length) {
    return bits;
  }
  final data = Uint8List.fromList(bits.bytes.sublist(0, (length + 7) >> 3));
  final unused = data.length * 8 - length;
  if (data.isNotEmpty) {
    data[data.length - 1] &= (0xff << unused) & 0xff;
  }
  return BitString(data, unused);
}

String _fold(String name) => name.replaceAll('-', '').replaceAll('_', '').toUpperCase();

/// The component a key stands for: its ASN.1 name, or the name without hyphens, underscores and
/// case: ship_to, shipTo and ShipTo are ship-to. Null if none, or more than one, matches.
String? _componentName(Asn1Type t, String key) {
  for (final c in t.components) {
    if (c.name == key) {
      return c.name;
    }
  }
  final wanted = _fold(key);
  String? found;
  for (final c in t.components) {
    if (c.name.isNotEmpty && _fold(c.name) == wanted) {
      if (found != null) {
        return null;
      }
      found = c.name;
    }
  }
  return found;
}

bool _isEncoded(Object? value) =>
    value == null || value is Node || value is Uint8List || value is Asn1Element;

/// The values of a list, when the value is one: bytes are not.
Iterable<Object?>? _listOf(Object? value) =>
    value is Iterable<Object?> && value is! Uint8List ? value : null;

/// The value of an element in the form [_SchemaEncoder._body] takes.
Object? _fromElement(Asn1Element e) {
  switch (e.kind) {
    case Asn1TypeKind.sequence || Asn1TypeKind.set:
      return Asn1Fields._from(e);
    case Asn1TypeKind.sequenceOf || Asn1TypeKind.setOf:
      return e.items;
    case Asn1TypeKind.choice:
      return e.choice != null ? Asn1Choice(e.choice!, e.chosen) : e.chosen?.value;
    default:
      return e.value;
  }
}

/// A value in the form [_defaultValueOf] gives, to compare with the DEFAULT.
Object? _normalize(Asn1Type? type, Object? given) {
  final value = given is Asn1Element ? given.value : given;
  try {
    switch (type?.kind) {
      case Asn1TypeKind.integer || Asn1TypeKind.enumerated:
        return _toInteger(type!, value, '');
      case Asn1TypeKind.bitString:
        return _toBitString(type!, value, '');
      default:
        return value;
    }
  } on ArgumentError {
    return value;
  }
}

/// The time a value given for a UTCTime or GeneralizedTime is, to compare with the DEFAULT.
Asn1Time? _timeGiven(Asn1Type? definition, Object? given) {
  if (definition == null || definition.kind != Asn1TypeKind.time) {
    return null;
  }
  final value = given is Asn1Element ? given.value : given;
  return switch (value) {
    Asn1Time() => value,
    DateTime() => Asn1Time.fromDateTime(value),
    String() => _timeOf(definition, value),
    _ => null,
  };
}

/// The text given for a type whose values are written as one.
String _textGiven(Object? value, String path, String expected) {
  if (value is! String) {
    throw _expected(path, expected, value);
  }
  return value;
}

final class _SchemaEncoder {
  // Contents constraints inside contents constraints, the levels being built.
  var _containedLevels = 0;

  // The SEQUENCE and SET values being built, the innermost last: an identifying component can
  // be of an outer one.
  final List<_BuildFrame> _building = [];

  Node build(Asn1Type position, Object? value, String path) {
    // Tags of the position and of the references behind it, outermost first.
    final layers = <Asn1Type>[];
    Asn1Type? t = position;
    for (var guard = 0; t != null; guard++) {
      if (guard > 1000) {
        throw ArgumentError('$path: references loop.');
      }
      layers.add(t);
      if (t.kind != Asn1TypeKind.reference) {
        break;
      }
      t = t.target;
    }
    var body = t == null
        ? _rawNode(value, path, "its type can't be resolved")
        : _body(t, position, value, path);
    // Innermost tag first: an outer IMPLICIT tag replaces an inner one.
    for (var i = layers.length - 1; i >= 0; i--) {
      final layer = layers[i];
      final tag = layer.tag;
      if (tag != null) {
        body = layer.tagMode == Asn1TagMode.explicit ? body.explicit(tag) : body.implicit(tag);
      }
    }
    return body;
  }

  Node _body(Asn1Type t, Asn1Type position, Object? given, String path) {
    final value = given is Asn1Element ? _fromElement(given) : given;
    switch (t.kind) {
      case Asn1TypeKind.boolean:
        if (value is! bool) {
          throw _expected(path, 'bool', value);
        }
        return Node.boolean(value);
      case Asn1TypeKind.integer:
        return Node.bigInteger(_toInteger(t, value, path));
      case Asn1TypeKind.enumerated:
        return Node.primitive(Tag.enumerated, integerContents(_toInteger(t, value, path)));
      case Asn1TypeKind.asn1Null:
        return Node.asn1Null();
      case Asn1TypeKind.bitString:
        return Node.bitString(_withoutTrailingZeroBits(t, position, _toBitString(t, value, path)));
      case Asn1TypeKind.octetString:
        return _octetStringBody(position, value, path);
      case Asn1TypeKind.objectIdentifier:
        final dotted = _textGiven(value, path, 'String (dotted OBJECT IDENTIFIER)');
        return _guardBuild(path, () => Node.objectIdentifier(dotted));
      case Asn1TypeKind.relativeOid:
        final dotted = _textGiven(value, path, 'String (dotted RELATIVE-OID)');
        return _guardBuild(path, () => Node.relativeObjectIdentifier(dotted));
      case Asn1TypeKind.characterString:
        final text = _textGiven(value, path, 'String');
        return _guardBuild(path, () => Node.string(t.universalType!, text));
      case Asn1TypeKind.time:
        return _timeBody(t, value, path);
      case Asn1TypeKind.sequence || Asn1TypeKind.set:
        return _constructed(t, value, path);
      case Asn1TypeKind.sequenceOf || Asn1TypeKind.setOf:
        return _listBody(t, value, path);
      case Asn1TypeKind.choice:
        return _choiceBody(t, value, path);
      default:
        return _untypedBody(t, value, path);
    }
  }

  /// An OCTET STRING: the octets or, with a contents constraint, the value to encode in them.
  Node _octetStringBody(Asn1Type position, Object? value, String path) {
    if (value is Uint8List) {
      return Node.octetString(value);
    }
    final contained =
        value != null && _containedLevels < _maxContainedDepth ? _containedOf(position) : null;
    if (contained != null && _tableOf(contained) == null) {
      // OCTET STRING (CONTAINING Type), given the value: its DER encoding. A type can be the
      // contents of itself: after the levels decoding reads, the octets must be given.
      _containedLevels++;
      try {
        return Node.octetString(tree.encode([build(contained, value, path)], EncodingRules.der));
      } finally {
        _containedLevels--;
      }
    }
    throw _expected(path, 'Uint8List', value);
  }

  /// A time: an [Asn1Time] or a [DateTime], or the text as written.
  Node _timeBody(Asn1Type t, Object? value, String path) {
    final time = value is DateTime ? Asn1Time.fromDateTime(value) : value;
    if (time is Asn1Time && t.universalType == UniversalTypes.utcTime) {
      return _guardBuild(path, () => Node.utcTimeAt(time));
    }
    if (time is Asn1Time && t.universalType == UniversalTypes.generalizedTime) {
      return _guardBuild(path, () => Node.generalizedTimeAt(time));
    }
    if (time is String) {
      // As written: UTCTime/GeneralizedTime text, or DATE, TIME-OF-DAY... values.
      return _guardBuild(
          path,
          () => Node.primitive(Tag.universal(t.universalType!),
              Node.string(UniversalTypes.visibleString, time).contents!));
    }
    throw _expected(path, 'Asn1Time or DateTime', value);
  }

  /// A SEQUENCE OF or SET OF: the items of a list.
  Node _listBody(Asn1Type t, Object? value, String path) {
    final list = _listOf(value);
    if (list == null) {
      throw _expected(path, 'a list of values', value);
    }
    final nodes = <Node>[];
    var i = 0;
    for (final item in list) {
      nodes.add(build(t.elementType!, item, '$path[${i++}]'));
    }
    return t.kind == Asn1TypeKind.setOf ? Node.setOf(nodes) : Node.sequence(nodes);
  }

  /// A CHOICE: an [Asn1Choice], or a map with one entry.
  Node _choiceBody(Asn1Type t, Object? value, String path) {
    final String alternative;
    final Object? chosen;
    final pairs = value is Asn1Choice ? null : _fieldsOf(value);
    if (value is Asn1Choice) {
      alternative = value.alternative;
      chosen = value.value;
    } else if (pairs != null && pairs.length == 1) {
      // A map with one entry: the alternative and its value.
      alternative = pairs.keys.first;
      chosen = pairs.values.first;
    } else if (value is Node && t.isExtensible) {
      return value; // unknown alternative kept from decoding
    } else {
      throw _expected(path, 'Asn1Choice', value);
    }
    final name = _componentName(t, alternative) ?? alternative;
    final c = t.components.find((x) => x.name == name);
    if (c == null) {
      throw ArgumentError('$path: ${shortened(alternative)} is not an alternative of $t.');
    }
    return build(c.type, chosen, '$path.${c.name}');
  }

  /// The types without a typed representation; a REAL can be given as a number.
  Node _untypedBody(Asn1Type t, Object? value, String path) {
    // A number for a REAL; a Node or its encoding are still accepted.
    if (t.kind == Asn1TypeKind.real && value is num) {
      return Node.real(value.toDouble());
    }
    if (t.kind == Asn1TypeKind.real && value is BigInt) {
      return Node.real(value.toDouble());
    }
    // ANY, open types, REAL, EXTERNAL...: an already built node, or its encoding.
    return _rawNode(value, path, '$t has no typed representation');
  }

  Node _constructed(Asn1Type t, Object? value, String path) {
    final pairs = _fieldsOf(value);
    if (pairs == null) {
      throw _expected(path, 'a Map of field names and values', value);
    }
    final values = <String, Object?>{};
    for (final MapEntry(:key, value: given) in pairs.entries) {
      final name = _componentName(t, key);
      if (name == null) {
        throw ArgumentError('$path: ${shortened(key)} is not a component of $t.');
      }
      values[name] = given;
    }
    final nodes = <Node>[];
    _building.add(_BuildFrame(t, values));
    try {
      _buildComponents(t, values, nodes, path);
    } finally {
      _building.removeLast();
    }
    if (value is Asn1Fields) {
      nodes.addAll(value.unknownExtensions);
    }
    return t.kind == Asn1TypeKind.set ? Node.set(nodes) : Node.sequence(nodes);
  }

  void _buildComponents(Asn1Type t, Map<String, Object?> values, List<Node> nodes, String path) {
    for (final c in t.components) {
      final v = values[c.name];
      final definition = c.type.resolve();
      if (!values.containsKey(c.name) ||
          v == null && c.canBeAbsent && definition?.kind != Asn1TypeKind.asn1Null) {
        if (!c.canBeAbsent) {
          throw ArgumentError('$path: component ${c.name} is missing.');
        }
        continue;
      }
      // X.690 11.5: a value equal to the DEFAULT is not encoded.
      final written = c.defaultValue;
      if (written != null &&
          _sameValue(_defaultValueOf(definition, written).value, _normalize(definition, v),
              _hasNamedBits(c.type))) {
        continue;
      }
      final built = build(c.type, _withTable(c, v, '$path.${c.name}'), '$path.${c.name}');
      if (written != null && _isTheDefault(c, built, _timeGiven(definition, v))) {
        continue;
      }
      nodes.add(built);
    }
  }

  /// A value whose type the object set gives, for the value of another component: built with
  /// that type. Values already encoded (a Node, bytes, a decoded element) are left as they are.
  Object? _withTable(Asn1Component c, Object? value, String path) {
    if (_isEncoded(value)) {
      return value;
    }
    final definition = c.type.resolve();
    switch (definition?.kind) {
      case Asn1TypeKind.openType:
        final type = _tableTypeOf(_tableOf(c.type));
        return type != null ? build(type, value, path) : value;
      case Asn1TypeKind.octetString:
        final contained = _tableTypeOf(_tableOf(_containedOf(c.type)));
        return contained != null
            ? tree.encode([build(contained, value, path)], EncodingRules.der)
            : value;
      case Asn1TypeKind.sequenceOf || Asn1TypeKind.setOf:
        return _itemsWithTable(definition!, value, path);
      default:
        return value;
    }
  }

  /// The type the object set of an open type gives, for the values being built; null if the
  /// position is not one, or the set gives none.
  Asn1Type? _tableTypeOf(Asn1Type? open) => open != null
      ? _typeFromTable(open, (reference) => _identifyIn(_building, reference)).type
      : null;

  /// [_withTable] for the items of a SEQUENCE OF or SET OF.
  Object? _itemsWithTable(Asn1Type definition, Object? value, String path) {
    final list = _listOf(value);
    if (list == null) {
      return value;
    }
    final itemType = _tableTypeOf(_tableOf(definition.elementType));
    if (itemType == null) {
      return value;
    }
    final built = <Object?>[];
    for (final item in list) {
      built.add(_isEncoded(item) ? item : build(itemType, item, '$path[${built.length}]'));
    }
    return built;
  }
}

Uint8List _encodeValue(
    Asn1Schema schema, Object type, Object? value, EncodingRules rules, bool checkConstraints) {
  final resolved = _typeOf(schema, type);
  final node = _buildNode(schema, resolved, value);
  if (checkConstraints) {
    try {
      // The node just built, read back with the schema: the same check as in decoding.
      _decodeNode(schema, node, resolved, DecodeOptions.checkConstraints, null);
    } on Asn1ParseException catch (ex) {
      final offset = ex.message.lastIndexOf(' (offset ');
      throw ArgumentError(
          '${offset > 0 ? ex.message.substring(0, offset) : _withoutDotsAtEnd(ex.message)}.');
    }
  }
  return tree.encode([node], rules);
}
