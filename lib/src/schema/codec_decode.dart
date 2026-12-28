// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

part of '../schema.dart';

// Decoding of values with the types of the schema.

/// Contents constraints inside contents constraints: the levels the data can ask for.
const _maxContainedDepth = 16;

List<Node> _childrenOf(Node n) => n.nodes ?? const <Node>[];

Asn1ParseException _decodeError(String path, String message, Node at) =>
    Asn1ParseException('$path: $message (offset ${at.offset}).');

void _guardRead(String path, void Function() action) {
  try {
    action();
  } on Asn1ParseException catch (ex) {
    throw Asn1ParseException('$path: ${ex.message}', cause: ex);
  }
}

/// A SEQUENCE or SET being decoded, with the components decoded so far.
final class _DecodeFrame {
  _DecodeFrame(this.type, this.fields);

  final Asn1Type type;
  final List<Asn1Element> fields;
}

final class _SchemaDecoder {
  _SchemaDecoder(this._schema, this._strict, this._definedBy, this._checkConstraints,
      [this._readingDefaults = const []]);

  // The components whose DEFAULT value is being read, the innermost last.
  final List<Asn1Component> _readingDefaults;

  final Asn1Schema _schema;
  final EncodingRules? _strict;
  final Map<String, Asn1Type>? _definedBy;
  final bool _checkConstraints;

  int _containedDepth = 0;

  // The limits of the call, and the nodes read so far: they hold for the nodes read from the
  // contents of a string as well.
  int _maxDepth = defaultMaxDepth;
  int _maxNodes = noNodeLimit;
  List<int> _counter = [0];

  // The nesting level of the node given to decode: 1 for the outermost.
  int _depth = 1;

  // The SEQUENCE and SET values being decoded, the innermost last, each with the components
  // decoded so far.
  final List<_DecodeFrame> _frames = [];

  Asn1Element decode(Asn1Type position, Node node, String name, String path) {
    final element = _decodeValue(position, node, name, path);
    final contained =
        element.kind == Asn1TypeKind.octetString || element.kind == Asn1TypeKind.bitString
            ? _containedOf(position)
            : null;
    if (contained != null) {
      if (_tableOf(contained) != null) {
        element._containedType = contained; // found with another component: see _resolveTables
      } else if (_plainContained(position) != null) {
        _decodeContained(element, contained, path);
      }
    }
    return element;
  }

  /// OCTET STRING (CONTAINING Type), BIT STRING (CONTAINING Type): the value encoded in the
  /// string. Contents that are not a value of the type are an error only when the constraints
  /// are checked; otherwise the string is left as it is.
  void _decodeContained(Asn1Element element, Asn1Type type, String path) {
    final contents = _wholeOctetsOf(element._value);
    final node = element.node;
    if (contents == null || node == null || _isContainedTooDeep(path, node)) {
      return;
    }
    _containedDepth++;
    try {
      // The nodes in the contents are one level inside the string, and count with the others.
      final nodes = readContents(
          contents, 0, _strictOptions(), _maxDepth, _maxNodes, element._depth + 1, _counter);
      if (nodes.length != 1) {
        throw _decodeError(
            path, 'the contents must be one value of $type, found ${nodes.length}', node);
      }
      _depth = element._depth + 1;
      element._definedValue = decode(type, nodes[0], element.name, path);
    } on Asn1ParseException catch (ex) {
      final error = _containedError(ex, type, path, node);
      if (identical(error, ex)) {
        rethrow;
      }
      if (error != null) {
        throw error;
      }
      element._definedValue = null;
    } finally {
      _containedDepth--;
    }
  }

  /// True at the last level of contents constraints inside contents constraints: an error when
  /// the constraints are checked.
  bool _isContainedTooDeep(String path, Node node) {
    if (_containedDepth < _maxContainedDepth) {
      return false;
    }
    if (_checkConstraints) {
      throw _decodeError(
          path, 'contents constraints nested more than $_maxContainedDepth levels', node);
    }
    return true;
  }

  /// The options that ask the reader for the rules being checked.
  DecodeOptions _strictOptions() {
    if (_strict == EncodingRules.der) {
      return DecodeOptions.requireDer;
    }
    return _strict == EncodingRules.cer ? DecodeOptions.requireCer : DecodeOptions.none;
  }

  /// What an error in the contents of a string becomes: the error itself, another one with the
  /// path, or null when the string is left as it is.
  Asn1ParseException? _containedError(
      Asn1ParseException ex, Asn1Type type, String path, Node node) {
    if (isLimitExceeded(ex)) {
      // Beyond the limits of the call: an error of the data in every mode.
      return ex.message.startsWith(path) ? ex : limitExceeded('$path: ${ex.message}', ex);
    }
    if (!_checkConstraints) {
      return null;
    }
    return ex.message.startsWith(path)
        ? ex
        : _decodeError(
            path, 'the contents are not a value of $type: ${_withoutDotsAtEnd(ex.message)}', node);
  }

  /// Table constraints: the values whose type the object set gives, for the value of another
  /// component of the same SEQUENCE or SET.
  void _resolveTables(List<Asn1Element> fields, String path) {
    for (final field in fields) {
      if (field._definedValue != null || field.node == null) {
        continue;
      }
      if (field.kind == Asn1TypeKind.openType) {
        _resolveOpenTable(field, path);
      } else if (field._containedType != null) {
        final type = _fromTable(_tableOf(field._containedType)!, field, path);
        if (type != null) {
          _decodeContained(field, type, '$path.${field.name}');
        }
      } else if (_isOfKind(field.kind)) {
        _resolveItemTables(field, path);
      }
    }
  }

  /// A component that is an open type: its value, with the type the object set gives.
  void _resolveOpenTable(Asn1Element field, String path) {
    final open = _tableOf(field.type);
    final type = open != null ? _fromTable(open, field, path) : null;
    if (type != null) {
      _decodeOpen(field, type, '$path.${field.name}');
    }
  }

  /// values SET OF ATTRIBUTE.&Type({Set}{@type}): every item, with the type the object set gives.
  void _resolveItemTables(Asn1Element field, String path) {
    final element = _tableOf(field.definition!.elementType);
    final itemType = element != null ? _fromTable(element, field, path) : null;
    if (itemType == null) {
      return;
    }
    for (var i = 0; i < field._items.length; i++) {
      _decodeOpen(field._items[i], itemType, '$path.${field.name}[$i]');
    }
  }

  Asn1Type? _fromTable(Asn1Type open, Asn1Element field, String path) {
    final found = _typeFromTable(open, _identify);
    if (found.unknown && _checkConstraints) {
      final set = open.objectSet!;
      throw _decodeError(
          '$path.${field.name}',
          'the value of ${open._atComponents!.join(', ')} is not of an object of the set '
              '${set.name ?? set.toString()}',
          field.node!);
    }
    return found.type;
  }

  /// An identifying component among the values decoded so far: of the innermost SEQUENCE or SET
  /// ("@.a"), of one further out ("@..a"), or the nearest that has it ("@a").
  _Identified _identify(_AtReference reference) {
    final frames = _frames;
    final first = reference.levels >= 1 ? frames.length - reference.levels : frames.length - 1;
    final last = reference.levels >= 1 ? first : 0;
    for (var i = first; i >= last && i >= 0; i--) {
      var element = frames[i].fields.find((f) => f.name == reference.path[0]);
      for (var k = 1; k < reference.path.length && element != null; k++) {
        element = element.field(reference.path[k]);
      }
      if (element != null) {
        return (key: element, type: element.type);
      }
    }
    return _notIdentified;
  }

  /// An open type, with the type found for it. A value that is not of the type is an error only
  /// when the constraints are checked; otherwise it stays a node.
  void _decodeOpen(Asn1Element element, Asn1Type type, String path) {
    final value = element._value;
    if (value is! Node || element._definedValue != null) {
      return;
    }
    try {
      _depth = element._depth;
      element._definedValue = decode(type, value, element.name, path);
    } on Asn1ParseException catch (ex) {
      if (_checkConstraints || isLimitExceeded(ex)) {
        rethrow;
      }
      element._definedValue = null;
    }
  }

  Asn1Element _decodeValue(Asn1Type position, Node node, String name, String path) {
    // Tags of the position and of the references behind it, outermost first.
    Asn1Type? t = position;
    var n = node;
    var level = _depth; // of n: one more at every explicit tag
    var matched = false; // the outermost tag of the next level was replaced by an implicit tag
    for (var guard = 0; guard <= 1000; guard++) {
      if (t == null) {
        // Import from a module that was not given.
        return Asn1Element._(name, position, null, node).._value = n;
      }
      final tag = t.tag;
      if (tag != null) {
        if (!matched && n.tag != tag) {
          throw _decodeError(path, 'expected $tag, found ${n.tag}', n);
        }
        matched = t.tagMode != Asn1TagMode.explicit;
        if (!matched) {
          n = _insideExplicitTag(tag, n, path);
          level++;
        }
      }
      if (t.kind != Asn1TypeKind.reference) {
        return _decodeDefinition(position, t, node, n, level, matched, name, path);
      }
      t = t.target;
    }
    throw _decodeError(path, 'references loop', node);
  }

  /// The one value an explicit tag holds.
  Node _insideExplicitTag(Tag tag, Node n, String path) {
    if (!n.isConstructed || n.nodes?.length != 1) {
      throw _decodeError(path, 'the explicit tag $tag must hold exactly one value', n);
    }
    return n.nodes![0];
  }

  /// A value of the type found behind the position: [n] is the node inside the tags, at the
  /// nesting level [level]; [matched] says an implicit tag replaced the tag of the type.
  Asn1Element _decodeDefinition(Asn1Type position, Asn1Type definition, Node node, Node n,
      int level, bool matched, String name, String path) {
    final element = Asn1Element._(name, position, definition, node).._depth = level;
    if (definition.kind == Asn1TypeKind.choice) {
      _decodeChoice(element, definition, n, path);
      _checkAgainstConstraints(position, definition, element, path, n);
      return element;
    }
    if (definition.kind == Asn1TypeKind.any || definition.kind == Asn1TypeKind.openType) {
      element._value = n;
      return element;
    }
    final universal = definition.universalType;
    if (!matched && universal != null && n.tag != Tag.universal(universal)) {
      throw _decodeError(
          path, 'expected ${Tag.universal(universal)} ($definition), found ${n.tag}', n);
    }
    final constructedKind = _isConstructedKind(definition.kind);
    final strict = _strict;
    if (matched && strict != null && universal != null && !constructedKind) {
      // The decoder couldn't check an implicitly tagged value: check it as its base type.
      final base = n.implicit(Tag.universal(universal));
      _guardRead(path, () => checkContents(base, strict, Uint8List(0), 0));
    }
    if (constructedKind && !n.isConstructed) {
      // X.690 8.9.1, 8.10.1, 8.11.1, 8.12.1: always constructed, in every encoding rule.
      throw _decodeError(path, '$definition must use the constructed form', n);
    }
    switch (definition.kind) {
      case Asn1TypeKind.sequence:
        _decodeSequence(element, definition, n, path);
      case Asn1TypeKind.set:
        _decodeSet(element, definition, n, path);
      case Asn1TypeKind.sequenceOf || Asn1TypeKind.setOf:
        _decodeOf(element, definition, n, path);
      default:
        _guardRead(path, () => _readPrimitive(element, definition, n));
        _checkEnumerated(definition, element, path, n);
        _checkValueRanges(position, definition, element, path, n);
        _checkNamedBits(position, definition, element, path, n);
    }
    _checkAgainstConstraints(position, definition, element, path, n);
    return element;
  }

  /// The types that have what the test asks for, from the position through the references to
  /// its definition, outermost first; null if there is none.
  List<Asn1Type>? _typesBehind(
      Asn1Type position, Asn1Type definition, bool Function(Asn1Type type) test) {
    List<Asn1Type>? found;
    for (Asn1Type? t = position; t != null; t = t.target) {
      if (test(t)) {
        (found ??= []).add(t);
      }
      if (identical(t, definition)) {
        break;
      }
    }
    return found;
  }

  /// Strict decoding: an INTEGER must be within its value range constraints (X.680 51.4). Like
  /// the character sets, not a rule of DER or CER alone, but checked when strictly valid data
  /// is asked for.
  void _checkValueRanges(Asn1Type position, Asn1Type t, Asn1Element element, String path, Node n) {
    final value = element._value;
    final strict = _strict;
    if (strict == null || t.kind != Asn1TypeKind.integer || value is! BigInt) {
      return;
    }
    // The value ranges written at the position or at a reference behind it.
    final ranges = _typesBehind(position, t, _hasValueRangeAt);
    if (ranges == null) {
      return;
    }
    for (final range in ranges) {
      final minimum = range._rangeMinimum;
      final maximum = range._rangeMaximum;
      if (minimum != null && value < minimum || maximum != null && value > maximum) {
        throw _decodeError(
            path,
            'Not valid ${_rulesName(strict)}: the INTEGER is out of the range '
            '${range.constraint} (X.680 51.4)',
            n);
      }
    }
  }

  /// [DecodeOptions.checkConstraints]: the value against the constraints written at the
  /// position and at the references behind it (X.680 49 to 51). Only a definite "no" rejects it.
  void _checkAgainstConstraints(
      Asn1Type position, Asn1Type definition, Asn1Element element, String path, Node n) {
    if (!_checkConstraints) {
      return;
    }
    final constrained = _typesBehind(position, definition, _hasConstraintAt);
    if (constrained == null) {
      return;
    }
    final value = _valueOf(element);
    for (final type in constrained) {
      final context = _newConstraintContext(_schema);
      if (_constraintOf(_schema, type).test(value, false, context) == _Answer.no) {
        final what =
            context.reason ?? (element.kind == Asn1TypeKind.integer ? 'the INTEGER' : 'the value');
        throw _decodeError(path, '$what is not allowed by the constraint ${type.constraint}', n);
      }
    }
  }

  /// X.690 11.2.2: in DER and CER a BIT STRING with named bits has no trailing zero bits. Not
  /// checked with a SIZE constraint, whose lower bound can require them.
  void _checkNamedBits(Asn1Type position, Asn1Type t, Asn1Element element, String path, Node n) {
    final bits = element._value;
    final strict = _strict;
    if (strict != null &&
        t.kind == Asn1TypeKind.bitString &&
        t.namedNumbers.isNotEmpty &&
        bits is BitString &&
        bits.length > 0 &&
        !bits[bits.length - 1] &&
        !_hasSizeConstraint(position)) {
      throw _decodeError(
          path,
          'Not valid ${_rulesName(strict)}: a BIT STRING with named bits must not end with '
          'zero bits (11.2.2)',
          n);
    }
  }

  void _decodeChoice(Asn1Element element, Asn1Type t, Node n, String path) {
    for (final c in t.components) {
      if (_canStart(c.type, n)) {
        _depth = element._depth; // the alternative is the same node
        element
          .._choice = c.name
          .._chosen = decode(c.type, n, c.name, '$path.${c.name}');
        return;
      }
    }
    if (t.isExtensible) {
      // An alternative added in a later version.
      element._chosen = Asn1Element._('?', t, null, n).._value = n;
      return;
    }
    throw _decodeError(path, '${n.tag} is not an alternative of $t', n);
  }

  void _decodeSequence(Asn1Element element, Asn1Type t, Node n, String path) {
    final fields = <Asn1Element>[];
    _frames.add(_DecodeFrame(t, fields));
    try {
      _decodeSequenceFields(element, t, n, path, fields);
    } finally {
      _frames.removeLast();
    }
  }

  void _decodeSequenceFields(
      Asn1Element element, Asn1Type t, Node n, String path, List<Asn1Element> fields) {
    final children = _childrenOf(n);
    final unknown = <Node>[];
    var i = 0;
    final components = t.components;
    for (var k = 0; k < components.length; k++) {
      final c = components[k];
      i = _skipUnknownBefore(t, k, children, i, unknown);
      if (i < children.length && _canStart(c.type, children[i])) {
        _depth = element._depth + 1;
        final field = decode(c.type, children[i], c.name, '$path.${c.name}');
        _checkNotDefault(c, field, path, children[i]);
        fields.add(field);
        i++;
        continue;
      }
      _addAbsentComponent(c, i < children.length ? children[i] : null, n, path, fields);
    }
    for (; i < children.length; i++) {
      if (!t.isExtensible) {
        throw _decodeError(
            path, 'unexpected ${children[i].tag} after the last component', children[i]);
      }
      unknown.add(children[i]);
    }
    element
      .._fields = fields
      .._unknownExtensions = unknown;
    _resolveDefinedBy(fields, path);
    _resolveTables(fields, path);
  }

  /// A component that is not in the data, where [next] is the node found in its place, if any:
  /// its DEFAULT value is added, and a component that must be there is an error.
  void _addAbsentComponent(
      Asn1Component c, Node? next, Node n, String path, List<Asn1Element> fields) {
    if (!c.canBeAbsent) {
      throw _decodeError(
          path,
          next != null
              ? 'component ${c.name} (${c.type}) expected, found ${next.tag}'
              : 'component ${c.name} (${c.type}) is missing',
          next ?? n);
    }
    if (c.defaultValue != null) {
      fields.add(_defaultElement(c, _schema, _readingDefaults));
    }
  }

  /// Elements of later versions (extensible types) before the known component [k] are skipped:
  /// those that neither it nor a later component can start with. Returns the next child.
  int _skipUnknownBefore(Asn1Type t, int k, List<Node> children, int start, List<Node> unknown) {
    var i = start;
    if (!t.isExtensible) {
      return i;
    }
    while (i < children.length && !_canStartFrom(t.components, k, children[i])) {
      unknown.add(children[i++]);
    }
    return i;
  }

  void _decodeSet(Asn1Element element, Asn1Type t, Node n, String path) {
    final decoded = <Asn1Element>[];
    _frames.add(_DecodeFrame(t, decoded));
    try {
      _decodeSetFields(element, t, n, path, decoded);
    } finally {
      _frames.removeLast();
    }
  }

  void _decodeSetFields(
      Asn1Element element, Asn1Type t, Node n, String path, List<Asn1Element> decoded) {
    final children = _childrenOf(n);
    final found = Map<Asn1Component, Asn1Element>.identity();
    final unknown = <Node>[];
    for (final child in children) {
      final c = t.components.find((x) => !found.containsKey(x) && _canStart(x.type, child));
      if (c == null) {
        if (!t.isExtensible) {
          throw _decodeError(path, '${child.tag} is not a component of $t', child);
        }
        unknown.add(child);
        continue;
      }
      _depth = element._depth + 1;
      final field = decode(c.type, child, c.name, '$path.${c.name}');
      _checkNotDefault(c, field, path, child);
      found[c] = field;
      decoded.add(field);
    }
    _checkSetOrder(children, path);
    final fields = _setFields(t, found, n, path);
    decoded
      ..clear()
      ..addAll(fields); // with the DEFAULT values, in the order of the definition
    element
      .._fields = fields
      .._unknownExtensions = unknown;
    _resolveDefinedBy(fields, path);
    _resolveTables(fields, path);
  }

  /// X.690 10.3: DER and CER put SET components in tag order.
  void _checkSetOrder(List<Node> children, String path) {
    final strict = _strict;
    if (strict == null) {
      return;
    }
    for (var i = 1; i < children.length; i++) {
      if (compareTags(children[i - 1], children[i]) > 0) {
        throw _decodeError(
            path,
            'Not valid ${_rulesName(strict)}: SET components must be in tag order (10.3)',
            children[i]);
      }
    }
  }

  /// The components of a SET in the order of the definition: those found and, for the others,
  /// their DEFAULT values.
  List<Asn1Element> _setFields(
      Asn1Type t, Map<Asn1Component, Asn1Element> found, Node n, String path) {
    final fields = <Asn1Element>[];
    for (final c in t.components) {
      final field = found[c];
      if (field != null) {
        fields.add(field);
      } else if (c.defaultValue != null) {
        fields.add(_defaultElement(c, _schema, _readingDefaults));
      } else if (!c.canBeAbsent) {
        throw _decodeError(path, 'component ${c.name} (${c.type}) is missing', n);
      }
    }
    return fields;
  }

  void _decodeOf(Asn1Element element, Asn1Type t, Node n, String path) {
    final children = _childrenOf(n);
    final itemName = t.elementName ?? t.elementType?.name ?? t.elementType?.referenceName ?? 'item';
    final items = <Asn1Element>[];
    for (var i = 0; i < children.length; i++) {
      _depth = element._depth + 1;
      items.add(decode(t.elementType!, children[i], itemName, '$path[$i]'));
    }
    // X.690 11.6: DER and CER put SET OF components in the order of their encodings.
    final strict = _strict;
    if (t.kind == Asn1TypeKind.setOf && strict != null) {
      for (var i = 1; i < children.length; i++) {
        if (compareEncodings(tree.encode([children[i - 1]], EncodingRules.ber),
                tree.encode([children[i]], EncodingRules.ber)) >
            0) {
          throw _decodeError(
              '$path[$i]',
              'Not valid ${_rulesName(strict)}: SET OF components must be in the order of '
                  'their encodings (11.6)',
              children[i]);
        }
      }
    }
    element._items = items;
  }

  /// X.690 11.5: in DER and CER a component equal to its DEFAULT value is not encoded.
  void _checkNotDefault(Asn1Component c, Asn1Element field, String path, Node node) {
    final strict = _strict;
    final written = c.defaultValue;
    if (strict == null || written == null) {
      return;
    }
    final definition = c.type.resolve();
    final value = field._value;
    if (_sameValue(_defaultValueOf(definition, written).value, value, _hasNamedBits(c.type)) ||
        _isTheDefault(c, node, value is Asn1Time ? value : null)) {
      throw _decodeError(
          '$path.${c.name}',
          'Not valid ${_rulesName(strict)}: a value equal to the DEFAULT must not be encoded '
              '(11.5)',
          node);
    }
  }

  /// ANY DEFINED BY: decodes the value with the type registered for the identifying component.
  void _resolveDefinedBy(List<Asn1Element> fields, String path) {
    final table = _definedBy;
    if (table == null) {
      return;
    }
    for (final field in fields) {
      final by = field.definition?.definedBy;
      final value = field._value;
      if (field.kind != Asn1TypeKind.any && field.kind != Asn1TypeKind.openType ||
          by == null ||
          value is! Node) {
        continue;
      }
      final identifying = fields.find((f) => f.name == by)?._value;
      final key = identifying is String
          ? identifying
          : identifying is BigInt
              ? identifying.toString()
              : null;
      if (key == null) {
        continue;
      }
      final type = table[key];
      if (type != null) {
        _depth = field._depth;
        field._definedValue = decode(type, value, field.name, '$path.${field.name}');
      }
    }
  }
}

/// The octets of an OCTET STRING, or of a BIT STRING without unused bits; null for anything else.
Uint8List? _wholeOctetsOf(Object? value) {
  if (value is Uint8List) {
    return value;
  }
  return value is BitString && value.unusedBits == 0 ? value.bytes : null;
}

/// True for a type with a value range written at it.
bool _hasValueRangeAt(Asn1Type type) => type._hasValueRange;

/// True for a type with a constraint written at it.
bool _hasConstraintAt(Asn1Type type) => type.constraint != null;

/// SEQUENCE, SET, SEQUENCE OF and SET OF: the types that always use the constructed form.
bool _isConstructedKind(Asn1TypeKind kind) =>
    kind == Asn1TypeKind.sequence || kind == Asn1TypeKind.set || _isOfKind(kind);

/// True if the component [first], or one after it, can start with the node.
bool _canStartFrom(List<Asn1Component> components, int first, Node node) {
  for (var k = first; k < components.length; k++) {
    if (_canStart(components[k].type, node)) {
      return true;
    }
  }
  return false;
}

String _withoutDotsAtEnd(String text) {
  var end = text.length;
  while (end > 0 && text[end - 1] == '.') {
    end--;
  }
  return text.substring(0, end);
}

void _readPrimitive(Asn1Element element, Asn1Type t, Node n) {
  switch (t.kind) {
    case Asn1TypeKind.boolean:
      element._value = n.readBoolean();
    case Asn1TypeKind.integer || Asn1TypeKind.enumerated:
      final number = n.readInteger();
      element
        .._value = number
        .._namedValue = t.namedNumbers.find((x) => x.number == number)?.name;
    case Asn1TypeKind.asn1Null:
      n.readNull();
    case Asn1TypeKind.bitString:
      final bits = n.readBitString();
      element
        .._value = bits
        .._namedBits = _namedBitsOf(t, bits);
    case Asn1TypeKind.octetString:
      element._value = n.readOctetString();
    case Asn1TypeKind.objectIdentifier:
      element._value = n.readObjectIdentifier();
    case Asn1TypeKind.relativeOid:
      element._value = n.readRelativeObjectIdentifier();
    case Asn1TypeKind.characterString:
      element._value = n.readString(t.universalType);
    case Asn1TypeKind.time:
      if (t.universalType == UniversalTypes.utcTime) {
        element
          .._timeText = n.readString(UniversalTypes.utcTime)
          .._value = n.readUtcTime();
      } else if (t.universalType == UniversalTypes.generalizedTime) {
        element
          .._timeText = n.readString(UniversalTypes.generalizedTime)
          .._value = n.readGeneralizedTime();
      } else {
        // DATE, TIME-OF-DAY...: as text
        element._value = n.readString(UniversalTypes.visibleString);
      }
    default:
      element._value = n; // REAL, EXTERNAL, EMBEDDED PDV, CHARACTER STRING: as a node
  }
}

/// X.680 20: the values of an ENUMERATED are its enumeration items; others can only come from a
/// later version of an extensible type. Like an unknown CHOICE alternative, an unknown item of a
/// type that is not extensible is an error in every mode.
void _checkEnumerated(Asn1Type t, Asn1Element element, String path, Node n) {
  if (t.kind == Asn1TypeKind.enumerated &&
      !t.isExtensible &&
      t.namedNumbers.isNotEmpty &&
      element._namedValue == null) {
    throw _decodeError(path, 'the value is not an item of $t', n);
  }
}

/// Reads the DEFAULT of a component as decoding does the first time it is needed, when the
/// modules are read: a value that holds its own component stops with its error now.
void _readDefault(Asn1Component c, Asn1Schema schema) {
  try {
    _defaultElement(c, schema, const []);
  } on Asn1SchemaException {
    rethrow;
  } catch (_) {
    // What decoding gives when the value is needed, as before.
  }
}

/// The element of an absent component with a DEFAULT. [reading] are the components whose DEFAULT
/// is being read: a value that is absent in its own DEFAULT would be read without end.
Asn1Element _defaultElement(Asn1Component c, Asn1Schema schema, List<Asn1Component> reading) {
  final definition = c.type.resolve();
  if (_isStructuredDefault(definition) && reading.contains(c)) {
    final which = c.name.isEmpty ? 'a component without a name' : 'component ${c.name}';
    throw Asn1SchemaException('The DEFAULT of $which holds the component itself: the value has no end.',
        c.type.module.name, c.line, c.column);
  }
  final node = _isStructuredDefault(definition) ? _defaultNodeOf(c) : null;
  if (node != null) {
    try {
      // The value is read from its node, as one in the data is: so it has all of an element.
      return _SchemaDecoder(schema, null, null, false, [...reading, c]).decode(c.type, node, c.name, c.name)
        .._isDefault = true;
    } on Asn1ParseException {
      // Not a value the decoder reads: the element has no value, as before.
    }
  }
  final found = _defaultValueOf(definition, c.defaultValue!);
  final value = found.value;
  final element = Asn1Element._(c.name, c.type, definition, null)
    .._isDefault = true
    .._value = value
    .._namedValue = found.named;
  if (definition != null && value is BitString) {
    element._namedBits = _namedBitsOf(definition, value);
  }
  return element;
}
