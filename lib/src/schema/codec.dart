// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

part of '../schema.dart';

// Decoding and encoding of values with the types of the schema: what the two share.

String _rulesName(EncodingRules rules) => rules.label.toUpperCase();

bool _isOfKind(Asn1TypeKind kind) => kind == Asn1TypeKind.sequenceOf || kind == Asn1TypeKind.setOf;

/// A value that stands for "none", where null is a value too.
final class _Sentinel {
  const _Sentinel(this.name);

  final String name;

  @override
  String toString() => name;
}

// ---------------------------------------------------------------
// Constraints.
// ---------------------------------------------------------------

/// The constraint of a type, parsed the first time it is needed.
_Asn1Constraint _constraintOf(Asn1Schema schema, Asn1Type type) {
  final cached = type._constraintCache;
  if (cached != null) {
    return cached as _Asn1Constraint;
  }
  // A name in the constraint is a named number of the type (INTEGER { low(0) } (low..5)) or an
  // item of the ENUMERATED, before being a value of the module.
  final named = type.resolve()?.namedNumbers ?? const <Asn1NamedNumber>[];
  final parsed = _parseConstraint(
      type.constraint ?? '',
      type.module,
      (name, module) =>
          named.find((n) => n.name == name)?.number ?? _constantOf(schema, name, module));
  type._constraintCache = parsed;
  return parsed;
}

/// The value a name stands for in a constraint: an INTEGER, or an OBJECT IDENTIFIER (dotted).
Object? _constantOf(Asn1Schema schema, String name, Asn1Module module) {
  var found = module.values[name];
  if (found == null) {
    final from = module.imports[name];
    found = from != null ? schema.tryGetValue('$from.$name') : null;
  }
  if (found == null) {
    return null;
  }
  return found.value.number ?? found.value.objectIdentifier;
}

_Context _newConstraintContext(Asn1Schema schema) => _Context(
    (name, module) => _findTypeFrom(schema, name, module),
    (type, value, context) => _testConstraintsOf(schema, type, value, context));

Asn1Type? _findTypeFrom(Asn1Schema schema, String name, Asn1Module module) {
  var qualified = name;
  if (!name.contains('.')) {
    final local = module.types[name];
    if (local != null) {
      return local;
    }
    final from = module.imports[name];
    if (from != null) {
      qualified = '$from.$name';
    }
  }
  return schema.tryGetType(qualified);
}

/// A contained subtype: the constraints of the type and of the types it refers to.
_Answer _testConstraintsOf(Asn1Schema schema, Asn1Type type, Object? value, _Context context) {
  if (context.depth > 50) {
    return _Answer.unknown; // types that contain each other
  }
  // The same type can be included many times over, by the types that include it: the answer for
  // a value is found once in a test. One that is being found is not known yet.
  final known = context.known(type, value);
  if (known != null) {
    return known;
  }
  context.remember(type, value, _Answer.unknown);
  context.depth++;
  var result = _Answer.yes;
  Asn1Type? t = type;
  for (var guard = 0; t != null && guard < 1000; guard++) {
    if (t.constraint != null) {
      final answer = _constraintOf(schema, t).test(value, false, context);
      if (answer == _Answer.no) {
        result = answer;
        break;
      }
      if (answer == _Answer.unknown) {
        result = answer;
      }
    }
    t = t.kind == Asn1TypeKind.reference ? t.target : null;
  }
  context.depth--;
  context.remember(type, value, result);
  return result;
}

/// A constraint that includes the type it is written for, as in D ::= INTEGER (D), says nothing
/// about its values: an error when the modules are read. The type can be named in the constraint
/// by another name too (D ::= INTEGER (E) with E ::= D). Two types that include each other, each
/// in its own constraint, are not an error: their constraints are not decided.
void _checkContainedSubtypes(Asn1Schema schema, List<Asn1Type> types) {
  final included = <_Contained>[];
  for (final type in types) {
    included.clear();
    _addContained(_constraintOf(schema, type), included);
    for (final contained in included) {
      // Through the references, to the type the name stands for.
      var named = _findTypeFrom(schema, contained._typeName, contained._module);
      for (var guard = 0; named != null && guard < 1000; guard++) {
        if (identical(named, type)) {
          throw Asn1SchemaException(
              'The constraint ${shortened(type.constraint!)} includes the type it is written for.',
              type.module.name,
              type.line,
              type.column);
        }
        named = named.kind == Asn1TypeKind.reference ? named.target : null;
      }
    }
  }
}

// ---------------------------------------------------------------
// Table and contents constraints (X.682 10 and 11).
// ---------------------------------------------------------------

/// The open type of a position whose type is found in an object set, by the value of another
/// component: CLASS.&Type({ObjectSet}{@component}). Null if the position is not one.
Asn1Type? _tableOf(Asn1Type? position) {
  var type = position;
  for (var guard = 0; type != null && guard < 1000; guard++) {
    if (type.kind == Asn1TypeKind.openType) {
      final at = type._atComponents;
      return type.objectSet != null && at != null && at.isNotEmpty && type.classField != null
          ? type
          : null;
    }
    type = type.kind == Asn1TypeKind.reference ? type.target : null;
  }
  return null;
}

/// The type of the contents constraint of a position, written there or at a reference behind it.
Asn1Type? _containedOf(Asn1Type? position) {
  var type = position;
  for (var guard = 0; type != null && guard < 1000; guard++) {
    if (type.contained != null) {
      return type.contained;
    }
    type = type.kind == Asn1TypeKind.reference ? type.target : null;
  }
  return null;
}

/// An identifying component: its value (or the element that holds it) and its type.
typedef _Identified = ({Object? key, Asn1Type? type});

const _Identified _notIdentified = (key: null, type: null);

/// The type the object set gives for the values of the identifying components.
///
/// [open] comes from [_tableOf]. [identify] gives, for an identifying component, its value (an
/// OBJECT IDENTIFIER or an INTEGER, or the element that holds it) and its type, or nothing.
/// Returns the type, or null; unknown is true if the set has no object for the values, and is
/// not extensible.
({Asn1Type? type, bool unknown}) _typeFromTable(
    Asn1Type open, _Identified Function(_AtReference reference) identify) {
  final set = open.objectSet!;
  final conditions = <_TableCondition>[];
  for (final reference in open._atComponents!) {
    final identified = identify(reference);
    var key = identified.key;
    if (key is Asn1Element) {
      key = key.value;
    }
    if (key == null) {
      return (type: null, unknown: false);
    }
    final keyField = _tableKeyField(open, set, identified.type);
    if (keyField == null) {
      return (type: null, unknown: false);
    }
    conditions.add((field: keyField, key: key));
  }
  final found = _tableObjectFor(set, conditions);
  if (found == null) {
    return (type: null, unknown: !set.isExtensible);
  }
  // The type the object gives for the field; for a value of that type (CLASS.&value), the same.
  final field = open.classField!;
  final typeField = field.kind == Asn1FieldKind.type ? field.name : field.typeField;
  return (type: typeField != null ? found.get(typeField)?.type : null, unknown: false);
}

/// A field of the class, with the value an object must have in it.
typedef _TableCondition = ({Asn1ClassField field, Object key});

/// The field the identifying component is of (EXTENSION.&id); for one component alone,
/// otherwise the UNIQUE field of the class.
Asn1ClassField? _tableKeyField(Asn1Type open, Asn1ObjectSet set, Asn1Type? identifying) {
  Asn1ClassField? keyField;
  var type = identifying;
  for (var guard = 0; type != null && keyField == null && guard < 1000; guard++) {
    keyField = type.classField;
    type = type.kind == Asn1TypeKind.reference ? type.target : null;
  }
  if (keyField != null &&
      keyField.kind == Asn1FieldKind.fixedTypeValue &&
      set.objectClass.getField(keyField.name) == keyField) {
    return keyField;
  }
  return open._atComponents!.length == 1 ? set.objectClass.fields.find((f) => f.isUnique) : null;
}

/// The first object of the set that has the value of every condition, or null.
Asn1Object? _tableObjectFor(Asn1ObjectSet set, List<_TableCondition> conditions) {
  for (final item in set.objects) {
    if (_tableObjectHas(item, conditions)) {
      return item;
    }
  }
  return null;
}

/// True if the object has the value of every condition.
bool _tableObjectHas(Asn1Object item, List<_TableCondition> conditions) {
  for (final condition in conditions) {
    if (!_tableKeyIs(item.get(condition.field.name)?.value, condition.key)) {
      return false;
    }
  }
  return true;
}

/// True if the value of a field is the key: an OBJECT IDENTIFIER (dotted) or an INTEGER.
bool _tableKeyIs(Asn1Value? value, Object key) {
  if (value == null) {
    return false;
  }
  if (key is String) {
    return value.objectIdentifier == key;
  }
  if (key is BigInt) {
    return value.number == key;
  }
  return key is int && value.number == BigInt.from(key);
}

/// A SEQUENCE or SET being built, with the values given for its components.
final class _BuildFrame {
  _BuildFrame(this.type, this.values);

  final Asn1Type type;
  final Map<String, Object?> values;
}

/// The names and values of a map whose keys are names; null for anything else.
Map<String, Object?>? _fieldsOf(Object? value) {
  if (value is Map<String, Object?>) {
    return value;
  }
  if (value is Map && value.keys.every((k) => k is String)) {
    return value.cast<String, Object?>();
  }
  return null;
}

/// An identifying component among values given as maps (to encode): the SEQUENCE or SET types
/// being built, the innermost last, each with its values.
_Identified _identifyIn(List<_BuildFrame> frames, _AtReference reference) {
  // "@.a" is of the innermost type, one more dot one level out; "@a" is searched from the
  // innermost out.
  final first = reference.levels >= 1 ? frames.length - reference.levels : frames.length - 1;
  final last = reference.levels >= 1 ? first : 0;
  for (var i = first; i >= last && i >= 0; i--) {
    final frame = frames[i];
    final component = frame.type.components.find((c) => c.name == reference.path[0]);
    if (component == null || !frame.values.containsKey(reference.path[0])) {
      continue;
    }
    final found = _identifyAlong(frame.values[reference.path[0]], component.type, reference.path);
    if (found.key != null) {
      return found;
    }
  }
  return _notIdentified;
}

/// The value at the end of a path of component names, from the value and the type of its first
/// name, with its type; nothing if a name is not there.
_Identified _identifyAlong(Object? first, Asn1Type firstType, List<String> path) {
  var value = first;
  var type = firstType;
  for (var k = 1; k < path.length && value != null; k++) {
    final name = path[k];
    final inner = type.resolve()?.components.find((c) => c.name == name);
    value = value is Asn1Element ? value.field(name) : _fieldsOf(value)?[name];
    if (inner == null) {
      return _notIdentified;
    }
    type = inner.type;
  }
  return value != null ? (key: value, type: type) : _notIdentified;
}

/// The type of a contents constraint that needs nothing else to be known: OCTET STRING
/// (CONTAINING Type), with a type that is not open.
Asn1Type? _plainContained(Asn1Type position) {
  final contained = _containedOf(position);
  if (contained == null || _tableOf(contained) != null) {
    return null;
  }
  final kind = contained.resolve()?.kind;
  return kind == null || kind == Asn1TypeKind.openType || kind == Asn1TypeKind.any
      ? null
      : contained;
}

/// How a component holds the values whose type an object set gives.
enum _TableShape {
  /// The component is the open type.
  value,

  /// An OCTET STRING, with the value encoded in it.
  contents,

  /// A SEQUENCE OF or SET OF the open type.
  items,
}

/// The open type that says, with another component, the type of the values of a component; null
/// if the component is not one of these.
({Asn1Type? open, _TableShape shape}) _tableOfComponent(Asn1Type type) {
  final definition = type.resolve();
  switch (definition?.kind) {
    case Asn1TypeKind.octetString:
      return (open: _tableOf(_containedOf(type)), shape: _TableShape.contents);
    case Asn1TypeKind.sequenceOf || Asn1TypeKind.setOf:
      return (open: _tableOf(definition!.elementType), shape: _TableShape.items);
    default:
      return (
        open: definition?.kind == Asn1TypeKind.openType ? _tableOf(type) : null,
        shape: _TableShape.value
      );
  }
}

// ---------------------------------------------------------------
// Shared helpers.
// ---------------------------------------------------------------

int _tagKey(Tag tag) => tag.number * 4 + tag.tagClass.index;

/// Tags a value of the type can start with; null means any tag (ANY, open types, unresolved).
Set<int>? _firstTags(Asn1Type? start, int depth) {
  // Through the references, to the type that has a tag or says what it is.
  var type = start;
  for (var guard = 0;
      type != null && type.tag == null && type.kind == Asn1TypeKind.reference;
      guard++) {
    if (guard > 1000) {
      return null;
    }
    type = type.target;
  }
  if (type == null || depth > 200) {
    return null;
  }
  if (type.tag != null) {
    return {_tagKey(type.tag!)};
  }
  switch (type.kind) {
    case Asn1TypeKind.choice:
      final all = <int>{};
      for (final c in type.components) {
        // Found once for each type: an alternative can be the type of many others.
        final tags = _cachedFirstTags(c.type, depth + 1);
        if (tags == null) {
          return null;
        }
        all.addAll(tags);
      }
      return all;
    case Asn1TypeKind.any || Asn1TypeKind.openType:
      return null;
    default:
      return type.universalType != null ? {_tagKey(Tag.universal(type.universalType!))} : null;
  }
}

const _anyTag = _Sentinel('any tag');

/// [_firstTags], computed once per type: decoding asks it for every component of every value.
bool _canStart(Asn1Type type, Node node) {
  final tags = _cachedFirstTags(type, 0);
  return tags == null || tags.contains(_tagKey(node.tag));
}

Set<int>? _cachedFirstTags(Asn1Type type, int depth) {
  var cached = type._firstTagsCache;
  if (cached == null) {
    cached = _firstTags(type, depth) ?? _anyTag;
    type._firstTagsCache = cached;
  }
  return cached == _anyTag ? null : cached as Set<int>;
}

/// The node of the DEFAULT of a component whose type is one of [_isStructuredDefault] (null if
/// the value can't be read as one of its type).
Node? _defaultNodeOf(Asn1Component c) {
  if (!c._defaultNodeBuilt) {
    c._defaultNodeBuilt = true;
    c._defaultNode = null;
    try {
      final written = c.defaultValue;
      final input = written == null ? _notAValue : _defaultInput(c.type, written, 0);
      if (input != _notAValue) {
        c._defaultNode = _SchemaEncoder().build(c.type, input, c.name);
      }
    } on ArgumentError {
      // Not a value of the type: the component has no value when it is absent.
    }
  }
  return c._defaultNode;
}

bool _sameEncoding(Node a, Node b) =>
    sameBytes(encode([a], EncodingRules.der), encode([b], EncodingRules.der));

/// The DEFAULT of a UTCTime or GeneralizedTime component, as the time it is: the same time can
/// be written in more than one way. Null for the other types, and for a text that is not a time.
Asn1Time? _defaultTimeOf(Asn1Component c) {
  final definition = c.type.resolve();
  final value = c.defaultValue;
  if (definition == null ||
      definition.kind != Asn1TypeKind.time ||
      value == null ||
      value.kind != Asn1ValueKind.string) {
    return null;
  }
  return _timeOf(definition, value.text);
}

Asn1Time? _timeOf(Asn1Type definition, String text) {
  final universal = definition.universalType;
  if (universal != UniversalTypes.utcTime && universal != UniversalTypes.generalizedTime) {
    return null;
  }
  try {
    final node = Node.primitive(
        Tag.universal(universal!), Node.string(UniversalTypes.visibleString, text).contents!);
    return universal == UniversalTypes.utcTime ? node.readUtcTime() : node.readGeneralizedTime();
  } on ArgumentError {
    return null;
  } on Asn1ParseException {
    return null;
  }
}

/// X.690 11.5: true if a value is the DEFAULT of its component, whatever the type: the two are
/// written in the same way, or are the same time. [node] is the value, with its tags; [time] is
/// the value, if it is a time.
bool _isTheDefault(Asn1Component c, Node node, Asn1Time? time) {
  final sameAs = _defaultNodeOf(c);
  if (sameAs != null && _sameEncoding(sameAs, node)) {
    return true;
  }
  final written = time == null ? null : _defaultTimeOf(c);
  return written != null && written == time;
}

const _notAValue = _Sentinel('not a value');

// Values inside values, and references to values, are not followed further than this.
const _maxDefaultDepth = 32;

/// A value written in a module, as the value the encoder takes for the type ([_notAValue] if it
/// is not one).
Object? _defaultInput(Asn1Type position, Asn1Value value, int depth) {
  final t = position.resolve();
  if (t == null || depth > _maxDefaultDepth) {
    return _notAValue;
  }

  final isName = value.kind == Asn1ValueKind.identifier;
  if (isName &&
      (t.kind == Asn1TypeKind.integer || t.kind == Asn1TypeKind.enumerated) &&
      t.namedNumbers.any((n) => n.name == value.text)) {
    return value.text;
  }
  if (isName && value._referenced != null) {
    return _defaultInput(position, value._referenced!.value, depth + 1);
  }
  switch (t.kind) {
    case Asn1TypeKind.real:
      return _realInput(value);
    case Asn1TypeKind.asn1Null:
      return value.kind == Asn1ValueKind.asn1Null ? null : _notAValue;
    case Asn1TypeKind.sequence || Asn1TypeKind.set:
      return _defaultFieldsInput(t, value, depth);
    case Asn1TypeKind.sequenceOf || Asn1TypeKind.setOf:
      return _defaultItemsInput(t, value, depth);
    case Asn1TypeKind.choice:
      return _defaultChoiceInput(t, value, depth);
    case Asn1TypeKind.time when value.kind == Asn1ValueKind.string:
      return value.text; // as written
    case Asn1TypeKind.relativeOid when value.objectIdentifier != null:
      return value.objectIdentifier;
    case Asn1TypeKind.octetString
        when value.kind == Asn1ValueKind.binaryString && value.text.length % 8 == 0:
      return Uint8List.fromList([
        for (var i = 0; i < value.text.length; i += 8)
          int.parse(value.text.substring(i, i + 8), radix: 2)
      ]);
    default:
      return _defaultPlainInput(t, value);
  }
}

/// [_defaultInput] for a SEQUENCE or SET: { name value, name value } as a map.
Object? _defaultFieldsInput(Asn1Type t, Asn1Value value, int depth) {
  if (value.kind != Asn1ValueKind.braces || value.elements.length.isOdd) {
    return _notAValue;
  }
  final fields = <String, Object?>{};
  for (var i = 0; i < value.elements.length; i += 2) {
    final name = value.elements[i];
    final c = name.kind == Asn1ValueKind.identifier
        ? t.components.find((x) => x.name == name.text)
        : null;
    if (c == null || fields.containsKey(c.name)) {
      return _notAValue;
    }
    final field = _defaultInput(c.type, value.elements[i + 1], depth + 1);
    if (field == _notAValue) {
      return _notAValue;
    }
    fields[c.name] = field;
  }
  return fields;
}

/// [_defaultInput] for a SEQUENCE OF or SET OF: the items as a list.
Object? _defaultItemsInput(Asn1Type t, Asn1Value value, int depth) {
  if (value.kind != Asn1ValueKind.braces || t.elementType == null) {
    return _notAValue;
  }
  final items = <Object?>[];
  for (final item in value.elements) {
    final one = _defaultInput(t.elementType!, item, depth + 1);
    if (one == _notAValue) {
      return _notAValue;
    }
    items.add(one);
  }
  return items;
}

/// [_defaultInput] for a CHOICE: the alternative written, with its value.
Object? _defaultChoiceInput(Asn1Type t, Asn1Value value, int depth) {
  final alternative =
      value.kind == Asn1ValueKind.choice ? t.components.find((x) => x.name == value.text) : null;
  if (alternative == null) {
    return _notAValue;
  }
  final chosen = _defaultInput(alternative.type, value.elements[0], depth + 1);
  return chosen == _notAValue ? _notAValue : Asn1Choice(alternative.name, chosen);
}

/// [_defaultInput] for the types whose values have no values inside.
Object? _defaultPlainInput(Asn1Type t, Asn1Value value) {
  if ((t.kind == Asn1TypeKind.objectIdentifier || t.kind == Asn1TypeKind.relativeOid) &&
      value.objectIdentifier == null) {
    // Inside another value: the numbers alone.
    return value.kind == Asn1ValueKind.braces &&
            value.elements.length >= (t.kind == Asn1TypeKind.relativeOid ? 1 : 2) &&
            value.elements.every((e) => e.number != null)
        ? value.elements.map((e) => e.number!.toString()).join('.')
        : _notAValue;
  }
  return _defaultValueOf(t, value).value ?? _notAValue;
}

final BigInt _maxRealExponent = BigInt.from(100000);

/// X.680 21.6: a REAL as a number, as PLUS-INFINITY, MINUS-INFINITY or NOT-A-NUMBER, or as
/// { mantissa m, base b, exponent e } with base 2 or 10.
Object? _realInput(Asn1Value value) {
  switch (value.kind) {
    case Asn1ValueKind.integer:
      return value.number == null ? _notAValue : value.number!.toDouble();
    case Asn1ValueKind.real:
      return double.tryParse(value.text) ?? double.nan;
    case Asn1ValueKind.special:
      return _realInfinity(value.text);
    case Asn1ValueKind.identifier:
      return value.text == 'NOT-A-NUMBER' ? double.nan : _notAValue;
    case Asn1ValueKind.braces:
      return _realFromParts(value);
    default:
      return _notAValue;
  }
}

/// PLUS-INFINITY or MINUS-INFINITY as a number ([_notAValue] for another word).
Object? _realInfinity(String word) {
  if (word == 'PLUS-INFINITY') {
    return double.infinity;
  }
  return word == 'MINUS-INFINITY' ? double.negativeInfinity : _notAValue;
}

/// The number after the given word of { mantissa m, base b, exponent e }, or null.
BigInt? _realPart(Asn1Value value, int index, String name) {
  final word = value.elements[index];
  return word.kind == Asn1ValueKind.identifier && word.text == name
      ? value.elements[index + 1].number
      : null;
}

/// A REAL written as { mantissa m, base b, exponent e }, with base 2 or 10.
Object? _realFromParts(Asn1Value value) {
  if (value.elements.length != 6) {
    return _notAValue;
  }
  final mantissa = _realPart(value, 0, 'mantissa');
  final numberBase = _realPart(value, 2, 'base');
  final exponent = _realPart(value, 4, 'exponent');
  if (mantissa == null ||
      numberBase == null ||
      exponent == null ||
      exponent > _maxRealExponent ||
      exponent < -_maxRealExponent) {
    return _notAValue;
  }
  if (numberBase == BigInt.from(10)) {
    return double.parse('${mantissa}E$exponent');
  }
  return numberBase == BigInt.two
      ? mantissa.toDouble() * math.pow(2.0, exponent.toInt())
      : _notAValue;
}

/// The value of a DEFAULT, as the decoder would give it (null if it can't be represented).
({Object? value, String? named}) _defaultValueOf(Asn1Type? type, Asn1Value value) {
  switch (type?.kind) {
    case Asn1TypeKind.boolean:
      return _plainDefault(value.kind == Asn1ValueKind.boolean ? value.text == 'TRUE' : null);
    case Asn1TypeKind.integer || Asn1TypeKind.enumerated:
      final n = value.number;
      return n != null
          ? (value: n, named: type!.namedNumbers.find((x) => x.number == n)?.name)
          : _plainDefault(null);
    case Asn1TypeKind.objectIdentifier:
      return _plainDefault(value.objectIdentifier);
    case Asn1TypeKind.bitString:
      return _plainDefault(_defaultBitString(type!, value));
    case Asn1TypeKind.octetString:
      return _plainDefault(value.kind == Asn1ValueKind.hexString ? _hexBytes(value.text) : null);
    case Asn1TypeKind.characterString:
      return _plainDefault(value.kind == Asn1ValueKind.string ? value.text : null);
    default:
      return _plainDefault(null);
  }
}

/// A DEFAULT that is not a named number.
({Object? value, String? named}) _plainDefault(Object? result) => (value: result, named: null);

/// The DEFAULT of a BIT STRING: hexadecimal, binary, or the names of the bits set; null if it is
/// none of these.
BitString? _defaultBitString(Asn1Type type, Asn1Value value) {
  if (value.kind == Asn1ValueKind.hexString) {
    return BitString(_hexBytes(value.text), value.text.length % 2 * 4);
  }
  if (value.kind == Asn1ValueKind.braces) {
    return _defaultNamedBits(type, value);
  }
  if (value.kind != Asn1ValueKind.binaryString) {
    return null;
  }
  final bits = value.text;
  final bytes = Uint8List((bits.length + 7) >> 3);
  for (var i = 0; i < bits.length; i++) {
    if (bits[i] == '1') {
      bytes[i >> 3] |= 0x80 >> (i % 8);
    }
  }
  return BitString(bytes, (8 - bits.length % 8) % 8);
}

/// { read, write }: the bits with those names (X.680 22.13), up to the last one; null if a name
/// is not one of the type.
BitString? _defaultNamedBits(Asn1Type type, Asn1Value value) {
  final positions = <int>[];
  for (final item in value.elements) {
    final bit = item.kind == Asn1ValueKind.identifier
        ? type.namedNumbers.find((x) => x.name == item.text)
        : null;
    if (bit == null || bit.number < BigInt.zero || bit.number > _maxDefaultBit) {
      return null;
    }
    positions.add(bit.number.toInt());
  }
  if (positions.isEmpty) {
    return BitString(Uint8List(0));
  }
  final last = positions.reduce(math.max);
  final named = Uint8List((last >> 3) + 1);
  for (final position in positions) {
    named[position >> 3] |= 0x80 >> (position % 8);
  }
  return BitString(named, 7 - last % 8);
}

// A named bit of a DEFAULT written by names is not looked for further than this.
final BigInt _maxDefaultBit = BigInt.from(65535);

/// The bytes of 'hex digits'H: an odd digit at the end is the high half of a byte.
Uint8List _hexBytes(String digits) {
  final hex = digits.length.isEven ? digits : '${digits}0';
  final bytes = Uint8List(hex.length ~/ 2);
  for (var i = 0; i < bytes.length; i++) {
    bytes[i] = int.tryParse(hex.substring(i * 2, i * 2 + 2), radix: 16) ?? 0;
  }
  return bytes;
}

/// The names of the bits that are set, among those the type names.
List<String> _namedBitsOf(Asn1Type type, BitString bits) => [
      for (final x in type.namedNumbers)
        if (x.number >= BigInt.zero &&
            x.number < BigInt.from(bits.length) &&
            bits[x.number.toInt()])
          x.name
    ];

String _withoutZerosAtEnd(String bits) {
  var end = bits.length;
  while (end > 0 && bits[end - 1] == '0') {
    end--;
  }
  return bits.substring(0, end);
}

/// [namedBits] says the type is a BIT STRING with named bits: trailing zero bits don't change
/// its value (X.680 22.7). Without named bits, they do.
bool _sameValue(Object? a, Object? b, bool namedBits) {
  if (a is bool || a is BigInt || a is String) {
    return a == b;
  }
  if (a is Uint8List) {
    return b is Uint8List && sameBytes(a, b);
  }
  if (a is BitString) {
    return b is BitString &&
        (namedBits
            ? _withoutZerosAtEnd(a.toString()) == _withoutZerosAtEnd(b.toString())
            : a.toString() == b.toString());
  }
  return false;
}

bool _hasNamedBits(Asn1Type type) => type.resolve()?.namedNumbers.isNotEmpty ?? false;

bool _hasSizeConstraint(Asn1Type? position) {
  var type = position;
  for (var guard = 0; type != null && guard < 1000; guard++) {
    if (type.constraint?.contains('SIZE') ?? false) {
      return true;
    }
    type = type.kind == Asn1TypeKind.reference ? type.target : null;
  }
  return false;
}

Asn1Type _typeOf(Asn1Schema schema, Object type) {
  if (type is String) {
    return schema.getType(type);
  }
  if (type is! Asn1Type) {
    throw ArgumentError.value(type, 'type', 'The type must be an Asn1Type or the name of one.');
  }
  return type;
}

Asn1Element _decodeData(Asn1Schema schema, Uint8List data, Object type, DecodeOptions options,
    int maxDepth, int maxNodes, Map<String, Asn1Type>? definedBy) {
  final resolved = _typeOf(schema, type);
  // The schema reads the nodes it needs at once: reading them later would only move the errors.
  final counter = [0];
  final nodes =
      readContents(data, 0, options.without(DecodeOptions.lazy), maxDepth, maxNodes, 1, counter);
  if (nodes.length != 1) {
    throw Asn1ParseException(nodes.isEmpty
        ? 'No value in the data.'
        : 'The data holds ${nodes.length} values, one expected (offset ${nodes[1].offset}).');
  }
  final name = resolved.name ?? resolved.toString();
  // The limits hold for what is read later from the contents of a string too (CONTAINING).
  return (_SchemaDecoder(
          schema, rulesFromOptions(options), definedBy, options.has(DecodeOptions.checkConstraints))
        .._maxDepth = maxDepth
        .._maxNodes = maxNodes
        .._counter = counter)
      .decode(resolved, nodes[0], name, name);
}

Asn1Element _decodeNode(Asn1Schema schema, Node node, Object type, DecodeOptions options,
    Map<String, Asn1Type>? definedBy) {
  final resolved = _typeOf(schema, type);
  final name = resolved.name ?? resolved.toString();
  return _SchemaDecoder(
          schema, rulesFromOptions(options), definedBy, options.has(DecodeOptions.checkConstraints))
      .decode(resolved, node, name, name);
}

Node _buildNode(Asn1Schema schema, Object type, Object? value) {
  final resolved = _typeOf(schema, type);
  return _SchemaEncoder().build(resolved, value, resolved.name ?? resolved.toString());
}
