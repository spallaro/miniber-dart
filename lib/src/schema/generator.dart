// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

part of '../schema.dart';

// Dart types written from ASN.1 modules: a class for each SEQUENCE and SET, a sealed class for
// each CHOICE, an enum for each ENUMERATED, and for each of them the code that turns a decoded
// element into the value and the value into what Asn1Schema.encode takes.

/// What [generateDart] is asked for.
final class GenerateOptions {
  const GenerateOptions({
    this.allInt = false,
    this.library = 'schema_asn1.dart',
    this.import = 'package:miniber/miniber.dart',
  });

  /// Every INTEGER is an `int`, whatever its range. Without it, an INTEGER is an `int` when a
  /// range says that its values are exact on every platform, and a `BigInt` otherwise.
  final bool allInt;

  /// The name of the file of the library: the other files are parts of it.
  final String library;

  /// What the generated code imports the library from.
  final String import;
}

/// A file of generated code.
final class GeneratedFile {
  GeneratedFile._(this.name, this.text);

  final String name;
  final String text;
}

/// The code [generateDart] writes.
final class GeneratedCode {
  GeneratedCode._(this.files, this.warnings);

  /// The library first, then a part for each module.
  final List<GeneratedFile> files;

  /// What the modules have that is not supported, and what was left out.
  final List<String> warnings;
}

/// Writes Dart types for the types of ASN.1 modules. The files are one library: the first is the
/// library, with the schema, and each module has a part. They are not formatted.
///
/// Throws [Asn1SchemaException] when the modules are not valid.
GeneratedCode generateDart(Iterable<String> texts,
    {GenerateOptions options = const GenerateOptions()}) {
  // The modules are read as the generated code will read them: with one line feed for each line
  // break, whatever the file had and whatever the file of the generated code will have.
  final list = [for (final text in texts) _withLineFeeds(text)];
  final schema = Asn1Schema.parse(list);
  _checkListsOfThemselves(schema);
  return _Generator(schema, options).run(list);
}

enum _ShapeKind {
  node, // ANY, open types, types of modules not given
  boolean,
  integer,
  bigInt,
  real,
  text,
  oid,
  bytes,
  bits,
  time,
  asn1Null,
  octetText, // OCTET STRING implicitly tagged as a string type (1988 modules)
  enumerated,
  list,
  struct,
  choice,
}

final class _Shape {
  const _Shape(this.kind, [this.type, this.universal]);

  final _ShapeKind kind;

  /// The type behind the references: for enum, bits, list, struct and choice.
  final Asn1Type? type;

  /// For octetText: the universal type of the string.
  final UniversalTypes? universal;
}

enum _DecodedKind { none, any, list, typed }

/// A component of a SEQUENCE or SET, or an alternative of a CHOICE.
final class _Member {
  _Member(this.name, this.key, this.type);

  /// The ASN.1 name; "" for the component without a name of a 1988 module.
  final String name;

  /// The name of the field.
  final String key;
  final Asn1Type type;
  bool optional = false;
  Asn1Value? defaultValue;
  String decodedKey = '';
  _DecodedKind decodedKind = _DecodedKind.none;
  Asn1Type? decodedType;
}

final BigInt _minExactInt = BigInt.from(-9007199254740991);
final BigInt _maxExactInt = BigInt.from(9007199254740991);

bool _isStringUniversal(int number) =>
    const {12, 18, 19, 20, 21, 22, 25, 26, 27, 28, 30}.contains(number);

/// The shape of the values at a position: a type, a component, an item of a SEQUENCE OF.
_Shape _shapeOf(Asn1Type? position, bool allInt) {
  var t = position;
  var fits = false;
  var rangeSeen = false;
  UniversalTypes? implicitString;
  for (var guard = 0;; guard++) {
    if (t == null || guard > 1000) {
      return const _Shape(_ShapeKind.node); // a type of a module that was not given
    }
    // An INTEGER is an int when a range says that it fits one: the first range found, from the
    // position in.
    if (!rangeSeen && t._hasValueRange) {
      rangeSeen = true;
      fits = _hasExactIntRange(t);
    }
    implicitString = _implicitStringOf(t) ?? implicitString;
    if (t.kind != Asn1TypeKind.reference) {
      return _shapeOfDefinition(t, fits || allInt, implicitString);
    }
    t = t.target;
  }
}

/// True if the value range of a type says that its values are exact as an int on every platform.
bool _hasExactIntRange(Asn1Type t) {
  final minimum = t._rangeMinimum;
  final maximum = t._rangeMaximum;
  return minimum != null && maximum != null && minimum >= _minExactInt && maximum <= _maxExactInt;
}

/// The string type whose tag a type takes with an implicit tag, or null.
UniversalTypes? _implicitStringOf(Asn1Type t) {
  final tag = t.tag;
  if (tag != null &&
      tag.tagClass == Classes.universal &&
      t.tagMode == Asn1TagMode.implicit &&
      _isStringUniversal(tag.number)) {
    return UniversalTypes.values.firstWhere((u) => u.number == tag.number);
  }
  return null;
}

/// The shape of the values of a type that is not a reference: [asInt] says an INTEGER is an int,
/// [implicitString] is the string type an OCTET STRING is tagged as.
_Shape _shapeOfDefinition(Asn1Type t, bool asInt, UniversalTypes? implicitString) {
  switch (t.kind) {
    case Asn1TypeKind.boolean:
      return const _Shape(_ShapeKind.boolean);
    case Asn1TypeKind.integer:
      return _Shape(asInt ? _ShapeKind.integer : _ShapeKind.bigInt, t);
    case Asn1TypeKind.asn1Null:
      return const _Shape(_ShapeKind.asn1Null);
    case Asn1TypeKind.real:
      return const _Shape(_ShapeKind.real);
    case Asn1TypeKind.octetString:
      return implicitString != null
          ? _Shape(_ShapeKind.octetText, null, implicitString)
          : const _Shape(_ShapeKind.bytes);
    case Asn1TypeKind.bitString:
      return _Shape(_ShapeKind.bits, t);
    case Asn1TypeKind.objectIdentifier || Asn1TypeKind.relativeOid:
      return const _Shape(_ShapeKind.oid);
    case Asn1TypeKind.characterString:
      return const _Shape(_ShapeKind.text);
    case Asn1TypeKind.time:
      return t.universalType == UniversalTypes.utcTime ||
              t.universalType == UniversalTypes.generalizedTime
          ? const _Shape(_ShapeKind.time)
          : const _Shape(_ShapeKind.text); // DATE, TIME-OF-DAY...: as written
    case Asn1TypeKind.enumerated:
      return _Shape(_ShapeKind.enumerated, t);
    case Asn1TypeKind.sequence || Asn1TypeKind.set:
      return _Shape(_ShapeKind.struct, t);
    case Asn1TypeKind.choice:
      return _Shape(_ShapeKind.choice, t);
    case Asn1TypeKind.sequenceOf || Asn1TypeKind.setOf:
      return _Shape(_ShapeKind.list, t);
    default:
      return const _Shape(_ShapeKind.node); // ANY, open types, EXTERNAL, EMBEDDED PDV...
  }
}

/// A name of Dart for an ASN.1 name, with a capital: "tbsCertificate" is "TbsCertificate",
/// "id-shop" is "IdShop", "ship-to" is "ShipTo".
String _dartName(String name) {
  final text = StringBuffer();
  var upper = true;
  for (final c in name.codeUnits) {
    if (_isNameUnit(c)) {
      text.writeCharCode(upper && _isSmallLetterUnit(c) ? c - 0x20 : c);
      upper = false;
    } else {
      upper = true; // "-" and anything else start a new word
    }
  }
  final result = text.toString();
  if (result.isEmpty) {
    return 'Unnamed';
  }
  final first = result.codeUnitAt(0);
  return _isDigitUnit(first) || first == 0x5f ? 'X$result' : result;
}

/// True for the code of a small letter, a to z.
bool _isSmallLetterUnit(int c) => c >= 0x61 && c <= 0x7a;

/// True for the code of a digit, 0 to 9.
bool _isDigitUnit(int c) => c >= 0x30 && c <= 0x39;

/// True for what a name of Dart is made of: a letter, a digit or "_".
bool _isNameUnit(int c) =>
    c >= 0x41 && c <= 0x5a || _isSmallLetterUnit(c) || _isDigitUnit(c) || c == 0x5f;

/// The same, with a small letter: the name of a field, of a constant, of an item.
String _lowerName(String name) {
  final text = _dartName(name);
  // "URL" is "url", "DNSName" is "dnsName", "TbsCertificate" is "tbsCertificate".
  var capitals = 0;
  while (capitals < text.length) {
    final c = text.codeUnitAt(capitals);
    if (c < 0x41 || c > 0x5a) {
      break;
    }
    capitals++;
  }
  if (capitals == 0) {
    return text;
  }
  final lowered = capitals == 1 || capitals == text.length ? capitals : capitals - 1;
  return text.substring(0, lowered).toLowerCase() + text.substring(lowered);
}

// Words that can't be the name of a field or of a constant: those of the language, and the
// types the generated classes name beside their fields.
const _reservedWords = {
  'int', 'double', 'num', 'bool',
  'abstract', 'as', 'assert', 'await', 'break', 'case', 'catch', 'class', //
  'const', 'continue', 'covariant', 'default', 'deferred', 'do', 'dynamic', 'else', 'enum',
  'export', 'extends', 'extension', 'external', 'factory', 'false', 'final', 'finally', 'for',
  'Function', 'get', 'if', 'implements', 'import', 'in', 'interface', 'is', 'late',
  'library', 'mixin', 'new', 'null', 'operator', 'part', 'required', 'rethrow', 'return',
  'set', 'static', 'super', 'switch',
  'this', 'throw', 'true', 'try', 'typedef', 'var', 'void', 'while', 'with', 'yield',
};

// What every object has, and what the generated classes have.
const _memberNames = {
  'hashCode', 'runtimeType', 'toString', 'noSuchMethod', 'codec', 'decode', 'encode', //
  'fromElement', 'toValue', 'fromJsonText', 'toJsonText', 'fromXmlText', 'toXmlText', 'schema',
  'unknownExtensions',
};

const _enumNames = {
  'hashCode', 'runtimeType', 'toString', 'noSuchMethod', 'codec', 'fromNumber', 'toValue', //
  'number', 'values', 'index', 'name', 'unknown', 'schema',
};

// The names the generated code uses, or a program that uses it most likely does: those of
// dart:core, of dart:typed_data and of the library.
const _libraryNames = {
  'BigInt', 'Comparable', 'DateTime', 'Deprecated', 'Duration', 'Enum', 'Error', 'Exception', //
  'Expando', 'Finalizer', 'Function', 'Future', 'Invocation', 'Iterable', 'Iterator', 'List',
  'Map', 'MapEntry', 'Match', 'Never', 'Null', 'Object', 'Pattern', 'Record', 'RegExp',
  'RegExpMatch', 'Runes', 'Set', 'Sink', 'StackTrace', 'StateError', 'Stopwatch', 'Stream',
  'String', 'StringBuffer', 'StringSink', 'Symbol', 'Type', 'Uri', 'WeakReference',
  'ArgumentError', 'RangeError', 'FormatException', 'UnsupportedError', 'TypeError',
  'Uint8List', 'ByteData', 'Node', 'Nodes', 'Tag', 'BitString', 'Classes', 'ContentTypes',
  'DecodeOptions', 'EncodingRules', 'UniversalTypes', 'GenerateOptions', 'GeneratedCode',
  'GeneratedFile', 'Asn1Choice', 'Asn1Class', 'Asn1ClassField', 'Asn1Codec', 'Asn1Component',
  'Asn1Diagnostic', 'Asn1Element', 'Asn1FieldKind', 'Asn1FieldSetting', 'Asn1Fields',
  'Asn1Module', 'Asn1NamedNumber', 'Asn1Object', 'Asn1ObjectSet', 'Asn1ParseException',
  'Asn1Schema', 'Asn1SchemaException', 'Asn1SyntaxItem', 'Asn1TagDefault', 'Asn1TagMode',
  'Asn1Time', 'Asn1Type', 'Asn1TypeKind', 'Asn1Value', 'Asn1ValueAssignment', 'Asn1ValueKind',
  'UnexpectedEndOfStreamException',
  // Small letters: constants could take them.
  'schema', 'decode', 'encode', 'defaultMaxDepth', 'maxEncodingDepth', 'noNodeLimit',
  'generateDart', 'print', 'identical', 'identityHashCode', 'int', 'double', 'num', 'bool',
  'override', 'deprecated', 'pragma', 'dynamic',
};

/// A name not among the used ones, adding 2, 3... if needed, and takes it.
String _uniqueName(String name, Set<String> used) {
  var candidate = _reservedWords.contains(name) ? '${name}_' : name;
  final base = candidate;
  for (var i = 2; used.contains(candidate); i++) {
    candidate = '$base$i';
  }
  used.add(candidate);
  return candidate;
}

/// The components of a SEQUENCE or SET, or the alternatives of a CHOICE, with the names of their
/// fields; skipped counts those left out, which have no name to tell them by.
({List<_Member> members, int skipped}) _membersOf(Asn1Type t) {
  final members = <_Member>[];
  var skipped = 0;
  final used = {..._memberNames};
  var unnamedSeen = false;
  final isChoice = t.kind == Asn1TypeKind.choice;
  for (final c in t.components) {
    // 1988 syntax: a component or an alternative without a name. One per type can be told apart
    // (its name is ""): it takes the name of its type.
    if (c.name.isEmpty && unnamedSeen) {
      skipped++;
      continue;
    }
    unnamedSeen = unnamedSeen || c.name.isEmpty;
    final baseName = c.name.isEmpty ? c.type.referenceName ?? 'value' : c.name;
    final m = _Member(c.name, _uniqueName(_lowerName(baseName), used), c.type);
    if (!isChoice) {
      _describeComponent(m, c, used);
    }
    members.add(m);
  }
  return (members: members, skipped: skipped);
}

/// What a component of a SEQUENCE or SET has more than an alternative: it can be absent, and
/// can have one more field for its value decoded.
void _describeComponent(_Member m, Asn1Component c, Set<String> used) {
  m
    ..optional = c.canBeAbsent
    ..defaultValue = c.defaultValue;
  if (c.name.isEmpty) {
    return;
  }
  final (kind, type) = _decodedOf(c.type);
  m
    ..decodedKind = kind
    ..decodedType = type;
  if (kind != _DecodedKind.none) {
    m.decodedKey = _uniqueName('${m.key}Decoded', used);
  }
}

/// A component whose value has a type found when decoding gets one more field, with the value
/// decoded: of that type when the schema says it (OCTET STRING (CONTAINING Type)), an element
/// when it depends on the data (a type found in an object set).
(_DecodedKind, Asn1Type?) _decodedOf(Asn1Type position) {
  final definition = position.resolve();
  if (definition == null) {
    return (_DecodedKind.none, null);
  }
  final kind = definition.kind;
  final contained = kind == Asn1TypeKind.octetString || kind == Asn1TypeKind.bitString
      ? _containedOf(position)
      : null;
  if (kind == Asn1TypeKind.openType && _tableOf(position) != null) {
    return (_DecodedKind.any, null);
  }
  if (_isOfKind(kind) && _tableOf(definition.elementType) != null) {
    return (_DecodedKind.list, null);
  }
  if (contained == null) {
    return (_DecodedKind.none, null);
  }
  if (_tableOf(contained) != null) {
    return (_DecodedKind.any, null);
  }
  final inside = contained.resolve();
  if (inside != null && inside.kind != Asn1TypeKind.openType && inside.kind != Asn1TypeKind.any) {
    return (_DecodedKind.typed, contained);
  }
  return (_DecodedKind.none, null);
}

/// The class of a SEQUENCE or SET, written a component at a time.
final class _StructParts {
  final StringBuffer fields = StringBuffer();
  final List<String> parameters = [];
  final List<String> initializers = [];
  final StringBuffer arguments = StringBuffer();
  final StringBuffer values = StringBuffer();
}

final class _Entry {
  _Entry(this.name);

  final String name;
}

/// True if the code unit at a position is half of a pair without the other half.
bool _isLoneHalf(String text, int index) {
  final c = text.codeUnitAt(index);
  if (c >= 0xd800 && c <= 0xdbff) {
    final next = index + 1 < text.length ? text.codeUnitAt(index + 1) : 0;
    return next < 0xdc00 || next > 0xdfff;
  }
  if (c >= 0xdc00 && c <= 0xdfff) {
    final before = index > 0 ? text.codeUnitAt(index - 1) : 0;
    return before < 0xd800 || before > 0xdbff;
  }
  return false;
}

/// A Dart string literal of a text.
String _quoted(String text) {
  final out = StringBuffer("'");
  for (var i = 0; i < text.length; i++) {
    final c = text.codeUnitAt(i);
    switch (c) {
      case 0x27:
        out.write(r"\'");
      case 0x5c:
        out.write(r'\\');
      case 0x24:
        out.write(r'\$');
      case 0x0a:
        out.write(r'\n');
      case 0x0d:
        out.write(r'\r');
      case 0x09:
        out.write(r'\t');
      default:
        if (c < 0x20 || c == 0x7f) {
          out.write('\\x${c.toRadixString(16).padLeft(2, '0')}');
        } else if (_isLoneHalf(text, i)) {
          // Half of a pair alone can't be written in a file.
          out.write('\\u${c.toRadixString(16).padLeft(4, '0')}');
        } else {
          out.writeCharCode(c);
        }
    }
  }
  out.write("'");
  return out.toString();
}

/// True if a text can be between the quotes of a raw string of several lines as it is.
/// The text of a module with a line feed for each carriage return and line feed, if that is the
/// same module: a line break inside a quoted string is of its value, and then the text is left
/// as it is.
String _withLineFeeds(String text) {
  if (!text.contains('\r\n')) {
    return text;
  }
  final changed = text.replaceAll('\r\n', '\n');
  try {
    final before = _tokenize(text);
    final after = _tokenize(changed);
    for (var i = 0; i < before.length; i++) {
      if (before.length != after.length || before[i].text != after[i].text) {
        return text;
      }
    }
  } on Asn1SchemaException {
    return text; // the error is given when the modules are read
  }
  return changed;
}

bool _isRawText(String text) {
  if (text.contains("'''") || text.endsWith("'")) {
    return false;
  }
  for (var i = 0; i < text.length; i++) {
    final c = text.codeUnitAt(i);
    if (c < 0x20 && c != 0x0a && c != 0x09 || c == 0x7f || _isLoneHalf(text, i)) {
      return false;
    }
  }
  return true;
}

/// The Dart string literal of the text of a module: nothing is changed, or the modules read from
/// the literal could be others. A text that can't be in a raw string is written a line at a
/// time, with escapes.
String _moduleLiteral(String literal) {
  if (_isRawText(literal)) {
    return "r'''\n$literal'''";
  }
  final lines = <String>[];
  var start = 0;
  while (start < literal.length) {
    final at = literal.indexOf('\n', start);
    final end = at < 0 ? literal.length : at + 1;
    lines.add(_quoted(literal.substring(start, end)));
    start = end;
  }
  return lines.isEmpty ? "''" : lines.join('\n      ');
}

/// A comment of one line: white space made one space, long texts cut.
String _docComment(String text, String indent) {
  var line = text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).join(' ');
  final runes = line.runes.toList();
  if (runes.length > 300) {
    line = '${String.fromCharCodes(runes.take(300))}...';
  }
  return '$indent/// $line\n';
}

const _header = '// Code generated by miniber from ASN.1 modules. DO NOT EDIT.\n'
    '// ignore_for_file: type=lint, unused_import, unused_element, unused_local_variable\n\n';

// The names of what the generated functions hold: no component has a name with "$".
const _e = r'$e';
const _v = r'$v';

/// T ::= SEQUENCE OF T is a list of lists of lists, without end: no Dart type can be written for
/// it. Follows the element types of the SEQUENCE OF and SET OF types, through references.
void _checkListsOfThemselves(Asn1Schema schema) {
  for (final module in schema.modules) {
    for (final type in module.types.values) {
      _checkListOfItself(type);
    }
  }
}

/// [_checkListsOfThemselves] for one type.
void _checkListOfItself(Asn1Type type) {
  final seen = Set<Asn1Type>.identity();
  Asn1Type? t = type;
  for (var guard = 0; t != null && guard < 100000; guard++) {
    if (t.kind == Asn1TypeKind.reference) {
      t = t.target;
    } else if (_isOfKind(t.kind)) {
      if (!seen.add(t)) {
        throw Asn1SchemaException(
            '${type.name ?? 'A type'} is a list of itself: no Dart type can be written for it.',
            type.module.name,
            type.line,
            type.column);
      }
      t = t.elementType;
    } else {
      return;
    }
  }
}

final class _Generator {
  _Generator(this.schema, this.options);

  final Asn1Schema schema;
  final GenerateOptions options;
  final Map<Asn1Type, _Entry> entries = Map.identity();

  /// The names taken in the library.
  final Set<String> used = {..._libraryNames};
  final List<String> warnings = [];

  /// Types without a name of their own met while writing, still to be written.
  final List<(Asn1Type, _Entry)> pending = [];

  /// The BIT STRING types whose named bits have their constants.
  final Set<Asn1Type> bitsWritten = Set.identity();
  final Map<Asn1Type, Map<String, String>> enumItems = Map.identity();

  /// Constants that go with the type being written.
  final StringBuffer after = StringBuffer();
  String declaring = '';

  /// A name for a type that is free, together with the name of its codec, and takes both.
  String take(String name) {
    var candidate = name;
    for (var i = 2; used.contains(candidate) || used.contains(codecName(candidate)); i++) {
      candidate = '$name$i';
    }
    used
      ..add(candidate)
      ..add(codecName(candidate));
    return candidate;
  }

  static String codecName(String typeName) => '${_lowerName(typeName)}Codec';

  static String fileNameOf(String module) {
    final name = StringBuffer();
    for (final c in module.toLowerCase().codeUnits) {
      name.write(c >= 0x61 && c <= 0x7a || c >= 0x30 && c <= 0x39 ? String.fromCharCode(c) : '_');
    }
    return '${name}_asn1.dart';
  }

  GeneratedCode run(List<String> texts) {
    for (final d in schema.diagnostics) {
      warnings.add('${d.moduleName ?? '?'}(${d.line},${d.column}): ${d.message}');
    }
    final modules = schema.modules;
    final seen = <String, int>{};
    for (final module in modules) {
      for (final key in module.types.keys) {
        seen.update(_dartName(key), _oneMore, ifAbsent: _one);
      }
    }
    for (final module in modules) {
      for (final MapEntry(:key, value: t) in module.types.entries) {
        _nameType(module, key, t, seen);
      }
    }
    final valueNames = <Asn1ValueAssignment, String>{};
    for (final module in modules) {
      for (final MapEntry(:key, value: assignment) in module.values.entries) {
        valueNames[assignment] = _uniqueName(_lowerName(key), used);
      }
    }
    final names = {options.library};
    final parts = <GeneratedFile>[];
    for (final module in modules) {
      parts.add(GeneratedFile._(
          uniqueFile(fileNameOf(module.name), names), moduleFile(module, valueNames)));
    }
    return GeneratedCode._(
        [GeneratedFile._(options.library, holder(texts, parts)), ...parts], warnings);
  }

  /// Takes the name of the class of a type of a module; [seen] counts the types by name.
  void _nameType(Asn1Module module, String key, Asn1Type t, Map<String, int> seen) {
    var name = _dartName(key);
    if (seen[name]! > 1 || _libraryNames.contains(name)) {
      // The same name in several modules, or a name of Dart: with the name of its module.
      name = '${_dartName(module.name)}$name';
    }
    final entry = _Entry(take(name));
    entries[t] = entry;
    // A type that is a parameterized type with its parameters (Certificate ::=
    // SIGNED{TBSCertificate}) gives its name to that use.
    final target = t.target;
    if (t.kind == Asn1TypeKind.reference &&
        target != null &&
        target.name != null &&
        target.kind != Asn1TypeKind.reference) {
      entries.putIfAbsent(target, () => entry);
    }
  }

  /// The count of a name used again.
  static int _oneMore(int count) => count + 1;

  /// The count of a name used for the first time.
  static int _one() => 1;

  static String uniqueFile(String name, Set<String> used) {
    var candidate = name;
    final stem = name.substring(0, name.length - '_asn1.dart'.length);
    for (var i = 2; used.contains(candidate); i++) {
      candidate = '$stem${i}_asn1.dart';
    }
    used.add(candidate);
    return candidate;
  }

  String holder(List<String> texts, List<GeneratedFile> parts) {
    final code = StringBuffer(_header)
      ..write("import 'dart:typed_data';\n\n")
      ..write('import ${_quoted(options.import)};\n\n');
    for (final part in parts) {
      code.write('part ${_quoted(part.name)};\n');
    }
    code
      ..write('\n/// The ASN.1 modules the types were generated from, parsed when they are first\n')
      ..write('/// needed.\n')
      ..write('final Asn1Schema schema = Asn1Schema.parse(_asn1Modules);\n\n')
      ..write('const _asn1Modules = <String>[\n');
    for (final text in texts) {
      code.write('  ${_moduleLiteral(text)},\n');
    }
    code.write('];\n');
    return code.toString();
  }

  String moduleFile(Asn1Module module, Map<Asn1ValueAssignment, String> valueNames) {
    final body = StringBuffer();
    for (final assignment in module.values.values) {
      final value = assignment.value;
      final name = valueNames[assignment]!;
      final oid = value.objectIdentifier;
      final number = value.number;
      if (oid != null && oid.isNotEmpty) {
        body
          ..write(_docComment('ASN.1: $assignment', ''))
          ..write('const $name = ${_quoted(oid)};\n\n');
      } else if (number != null && number >= _minExactInt && number <= _maxExactInt) {
        body
          ..write(_docComment('ASN.1: $assignment', ''))
          ..write('const $name = $number;\n\n');
      } else if (number != null) {
        body
          ..write(_docComment('ASN.1: $assignment', ''))
          ..write("final $name = BigInt.parse('$number');\n\n");
      }
    }
    for (final MapEntry(:key, value: t) in module.types.entries) {
      final entry = entries[t]!;
      final schemaName = '${module.name}.$key';
      declaring = schemaName;
      body
        ..write(_docComment('ASN.1: $schemaName ::= $t', ''))
        ..write(declare(t, entry, schemaName));
    }
    // Types without a name in the modules: those written inside another type, and parameterized
    // types with their parameters where no type of the modules is that use. One Dart type for
    // each, beside the types of the module that uses it first.
    for (var i = 0; i < pending.length; i++) {
      final (type, entry) = pending[i];
      declaring = '${module.name}.${entry.name}';
      body
        ..write(_docComment('ASN.1: $type', ''))
        ..write(declare(type, entry, null));
    }
    pending.clear();
    return '${_header}part of ${_quoted(options.library)};\n\n${body.toString().trimRight()}\n';
  }

  _Shape shape(Asn1Type? position) => _shapeOf(position, options.allInt);

  /// The name of a type of the modules, for a position that is that type and whose values have
  /// the same shape: a constraint written at the position can make an INTEGER an int, not a
  /// BigInt.
  String? named(Asn1Type? position, _Shape s, _Entry? self) {
    var t = position;
    for (var guard = 0; t != null && guard < 1000; guard++) {
      final entry = entries[t];
      if (entry != null && !identical(entry, self)) {
        final other = shape(t);
        if (other.kind == s.kind &&
            other.universal == s.universal &&
            identical(other.type, s.type)) {
          return entry.name;
        }
      }
      if (t.kind != Asn1TypeKind.reference) {
        break;
      }
      t = t.target;
    }
    return null;
  }

  /// The Dart type of a position. [context] is the name a type written for it takes.
  String text(Asn1Type? position, String context) {
    final s = shape(position);
    return named(position, s, null) ?? inline(s, context);
  }

  /// A part of a type name from the name of what is given for a parameter: BOOLEAN is Boolean,
  /// OCTET STRING is OctetString, ub-name is UbName, UTF8String and CertExtensions as they are.
  static String argumentName(String name) {
    if (name.contains(RegExp('[a-z]'))) {
      return _dartName(name);
    }
    final text = StringBuffer();
    for (final word in name.split(RegExp('[ -]')).where((w) => w.isNotEmpty)) {
      text.write(word.substring(0, 1).toUpperCase() + word.substring(1).toLowerCase());
    }
    return _dartName(text.toString());
  }

  String inline(_Shape s, String context) {
    switch (s.kind) {
      case _ShapeKind.boolean:
        return 'bool';
      case _ShapeKind.integer:
        return 'int';
      case _ShapeKind.bigInt:
        return 'BigInt';
      case _ShapeKind.real:
        return 'double';
      case _ShapeKind.text || _ShapeKind.oid || _ShapeKind.octetText:
        return 'String';
      case _ShapeKind.bytes:
        return 'Uint8List';
      case _ShapeKind.bits:
        if (bitsWritten.add(s.type!)) {
          namedBits(s.type!, context);
        }
        return 'BitString';
      case _ShapeKind.time:
        return 'DateTime';
      case _ShapeKind.asn1Null:
        return 'Null';
      case _ShapeKind.list:
        return 'List<${text(s.type!.elementType, '${context}Item')}>';
      case _ShapeKind.enumerated || _ShapeKind.struct || _ShapeKind.choice:
        // A type written inside another, or Pair{BOOLEAN}, which is PairBoolean: the
        // parameterized type and what is given for its parameters. A Dart type of its own.
        final type = s.type!;
        final existing = entries[type];
        if (existing != null) {
          return existing.name;
        }
        var name = context;
        final typeName = type.name;
        if (typeName != null && typeName.isNotEmpty) {
          name = _dartName(typeName);
          for (final argument in type._argumentNames ?? const <String>[]) {
            name += argumentName(argument);
          }
        }
        final entry = _Entry(take(name));
        entries[type] = entry;
        pending.add((type, entry));
        return entry.name;
      case _ShapeKind.node:
        return 'Node';
    }
  }

  /// The expression that gives the Dart value of an element.
  String from(Asn1Type? position, String e, String context, [int depth = 1]) {
    final s = shape(position);
    switch (s.kind) {
      case _ShapeKind.boolean:
        return '$e.boolean';
      case _ShapeKind.integer:
        return '$e.number';
      case _ShapeKind.bigInt:
        return '$e.integer';
      case _ShapeKind.real:
        return '$e.real';
      case _ShapeKind.text:
        return '$e.text';
      case _ShapeKind.oid:
        return '$e.objectIdentifier';
      case _ShapeKind.octetText:
        return 'Asn1Codec.octetText($e, UniversalTypes.${s.universal!.name})';
      case _ShapeKind.bytes:
        return '$e.bytes';
      case _ShapeKind.bits:
        return '$e.bits';
      case _ShapeKind.time:
        return '$e.time.dateTime';
      case _ShapeKind.asn1Null:
        return 'null';
      case _ShapeKind.list:
        final x = '\$x$depth';
        final item = from(s.type!.elementType, x, '${context}Item', depth + 1);
        return '[for (final $x in $e.items) $item]';
      case _ShapeKind.enumerated:
        return '${text(position, context)}.fromNumber($e.number)';
      case _ShapeKind.struct || _ShapeKind.choice:
        return '${text(position, context)}.fromElement($e)';
      case _ShapeKind.node:
        return 'Asn1Codec.nodeOf($e)';
    }
  }

  /// The expression that gives what encode takes for a Dart value.
  String to(Asn1Type? position, String v, String context, [int depth = 1]) {
    final s = shape(position);
    switch (s.kind) {
      case _ShapeKind.asn1Null:
        return 'null';
      case _ShapeKind.octetText:
        return 'Asn1Codec.octetsOfText($v, UniversalTypes.${s.universal!.name})';
      case _ShapeKind.list:
        final x = '\$x$depth';
        final item = to(s.type!.elementType, x, '${context}Item', depth + 1);
        return item == x ? v : '[for (final $x in $v) $item]';
      case _ShapeKind.enumerated || _ShapeKind.struct || _ShapeKind.choice:
        return '$v.toValue()';
      default:
        return v;
    }
  }

  /// The declaration of the Dart type of an ASN.1 type, with the constants that go with it.
  /// [schemaName] is the name the schema has for it, if it has one: then it has a codec.
  String declare(Asn1Type t, _Entry entry, String? schemaName) {
    after.clear();
    final s = shape(t);
    final code = StringBuffer();
    final alias = named(t, s, entry);
    final plain = alias != null ||
        (s.kind != _ShapeKind.struct &&
            s.kind != _ShapeKind.choice &&
            s.kind != _ShapeKind.enumerated);
    if (plain) {
      final name = entry.name;
      code.write('typedef $name = ${alias ?? inline(s, name)};\n\n');
      if (schemaName != null) {
        code
          ..write('/// Decodes and encodes the values of [$name].\n')
          ..write('final ${codecName(name)} = Asn1Codec<$name>(() => schema, ')
          ..write('${_quoted(schemaName)}, ($_e) => ${from(t, _e, name)}, ')
          ..write('($_v) => ${to(t, _v, name)});\n\n');
      }
    } else if (s.kind == _ShapeKind.struct) {
      code.write(structClass(s.type!, entry, schemaName));
    } else if (s.kind == _ShapeKind.choice) {
      code.write(choiceClass(s.type!, entry, schemaName));
    } else {
      code.write(enumClass(s.type!, entry, schemaName));
    }
    code.write(after);
    return code.toString();
  }

  /// What a class that the schema has a name for has more: its codec, and the short ways to it.
  String codecMembers(String name, String schemaName) => '''

  /// Decodes and encodes the values of [$name].
  static final codec =
      Asn1Codec<$name>(() => schema, ${_quoted(schemaName)}, $name.fromElement, (\$v) => \$v.toValue());

  /// Decodes a value: see [Asn1Schema.decode].
  static $name decode(Uint8List data, {DecodeOptions options = DecodeOptions.none}) =>
      codec.decode(data, options: options);

  /// Encodes the value: see [Asn1Schema.encode].
  Uint8List encode({EncodingRules rules = EncodingRules.der, bool checkConstraints = false}) =>
      codec.encode(this, rules: rules, checkConstraints: checkConstraints);

  /// The value read from its JSON (X.697).
  static $name fromJsonText(String json, {DecodeOptions options = DecodeOptions.none}) =>
      codec.fromJsonText(json, options: options);

  /// The value as JSON (X.697).
  String toJsonText({bool indented = false}) => codec.toJsonText(this, indented: indented);

  /// The value read from its XML (X.693).
  static $name fromXmlText(String xml, {DecodeOptions options = DecodeOptions.none}) =>
      codec.fromXmlText(xml, options: options);

  /// The value as XML (X.693).
  String toXmlText({bool indented = false}) => codec.toXmlText(this, indented: indented);
''';

  /// The Dart literal of a DEFAULT, where a constructor can have it; null where it can't.
  String? defaultLiteral(_Member m, String context) {
    final value = m.defaultValue;
    if (value == null) {
      return null;
    }
    final s = shape(m.type);
    switch (s.kind) {
      case _ShapeKind.boolean when value.kind == Asn1ValueKind.boolean:
        final word = value.text.toUpperCase();
        return word == 'TRUE' ? 'true' : (word == 'FALSE' ? 'false' : null);
      case _ShapeKind.integer when value.kind == Asn1ValueKind.integer:
        final number = value.number;
        return number != null && number >= _minExactInt && number <= _maxExactInt
            ? '$number'
            : null;
      case _ShapeKind.enumerated when value.kind == Asn1ValueKind.identifier:
        final item = itemsOf(s.type!)[value.text];
        return item == null ? null : '${text(m.type, context)}.$item';
      default:
        return null;
    }
  }

  String structClass(Asn1Type type, _Entry entry, String? schemaName) {
    final name = entry.name;
    final (:members, :skipped) = _membersOf(type);
    if (skipped > 0) {
      warnings.add('$declaring: only one component without a name per type is supported: '
          'the others are not generated.');
    }
    final parts = _StructParts();
    for (final m in members) {
      if (shape(m.type).kind == _ShapeKind.asn1Null) {
        _structNull(parts, m);
        continue;
      }
      _structComponent(parts, m, '$name${_dartName(m.key)}');
      if (m.decodedKind != _DecodedKind.none) {
        _structDecoded(parts, m, name);
      }
    }
    final _StructParts(:fields, :parameters, :initializers, :arguments, :values) = parts;
    if (type.isExtensible) {
      fields
        ..write(_docComment('Components of later versions of the type, kept as they are.', '  '))
        ..write('  List<Node> unknownExtensions;\n\n');
      parameters.add('List<Node>? unknownExtensions');
      initializers.add('unknownExtensions = unknownExtensions ?? []');
      arguments.write('      unknownExtensions: [...$_e.unknownExtensions],\n');
      values.write('    \$m.unknownExtensions.addAll(this.unknownExtensions);\n');
    }
    final code = StringBuffer('final class $name {\n  $name(');
    if (parameters.isNotEmpty) {
      code.write('{\n    ${parameters.join(',\n    ')},\n  }');
    }
    code.write(')');
    if (initializers.isNotEmpty) {
      code.write(' : ${initializers.join(', ')}');
    }
    code
      ..write(';\n\n')
      ..write('  /// The value of a decoded element.\n')
      ..write('  factory $name.fromElement(Asn1Element $_e) => $name(\n$arguments    );\n\n')
      ..write(fields)
      ..write('  /// What [Asn1Schema.encode] takes for the value.\n')
      ..write(
          '  Object? toValue() {\n    final \$m = Asn1Fields();\n$values    return \$m;\n  }\n');
    if (schemaName != null) {
      code.write(codecMembers(name, schemaName));
    }
    code.write('}\n\n');
    return code.toString();
  }

  /// A NULL component of a SEQUENCE or SET: no field, or a bool that says it is there.
  void _structNull(_StructParts parts, _Member m) {
    final asn1Name = _quoted(m.name);
    if (!m.optional) {
      // A NULL that is always there says nothing: no field.
      parts.values.write('    \$m[$asn1Name] = null;\n');
      return;
    }
    parts.fields
      ..write(_docComment('True if the NULL is there.', '  '))
      ..write('  bool ${m.key};\n\n');
    parts.parameters.add('this.${m.key} = false');
    parts.arguments.write('      ${m.key}: Asn1Codec.present($_e, $asn1Name) != null,\n');
    parts.values.write('    if (this.${m.key}) \$m[$asn1Name] = null;\n');
  }

  /// A component of a SEQUENCE or SET: its field, and how it is read and written.
  void _structComponent(_StructParts parts, _Member m, String context) {
    final _StructParts(:fields, :parameters, :arguments, :values) = parts;
    final field = '$_e.field(${_quoted(m.name)})';
    final asn1Name = _quoted(m.name);
    final dartType = text(m.type, context);
    final literal = defaultLiteral(m, context);
    if (m.name.isEmpty) {
      fields.write(_docComment('The component without a name.', '  '));
    }
    if (!m.optional) {
      fields.write('  $dartType ${m.key};\n\n');
      parameters.add('required this.${m.key}');
      arguments.write('      ${m.key}: ${from(m.type, '$field!', context)},\n');
      values.write('    \$m[$asn1Name] = ${to(m.type, 'this.${m.key}', context)};\n');
    } else if (literal != null) {
      fields
        ..write(_docComment('DEFAULT ${m.defaultValue}.', '  '))
        ..write('  $dartType ${m.key};\n\n');
      parameters.add('this.${m.key} = $literal');
      arguments.write('      ${m.key}: switch ($field) { final \$f? => '
          '${from(m.type, r'$f', context)}, _ => $literal },\n');
      values.write('    \$m[$asn1Name] = ${to(m.type, 'this.${m.key}', context)};\n');
    } else {
      if (m.defaultValue != null) {
        fields.write(_docComment(
            'DEFAULT ${m.defaultValue}: null stands for it, in a value to encode.', '  '));
      }
      fields.write('  $dartType? ${m.key};\n\n');
      parameters.add('this.${m.key}');
      // A DEFAULT that is absent is given with its value.
      final read = m.defaultValue != null ? field : 'Asn1Codec.present($_e, $asn1Name)';
      arguments.write('      ${m.key}: switch ($read) { '
          'final \$f? => ${from(m.type, r'$f', context)}, _ => null },\n');
      values.write('    if (this.${m.key} case final \$f?) '
          '\$m[$asn1Name] = ${to(m.type, r'$f', context)};\n');
    }
  }

  /// The field with the value of a component as it was decoded, for the class [name].
  void _structDecoded(_StructParts parts, _Member m, String name) {
    final field = '$_e.field(${_quoted(m.name)})';
    final asn1Name = _quoted(m.name);
    var decoded = 'Asn1Element';
    var what = 'with the type the object set of the schema gives for it';
    var read = '$field?.definedValue';
    switch (m.decodedKind) {
      case _DecodedKind.list:
        decoded = 'List<Asn1Element?>';
        read = 'switch (Asn1Codec.present($_e, $asn1Name)) { '
            'final \$f? => Asn1Codec.decodedItems(\$f), _ => null }';
      case _DecodedKind.typed:
        final decodedContext = '$name${_dartName(m.decodedKey)}';
        decoded = text(m.decodedType, decodedContext);
        what = 'with the type the schema says it contains';
        read = 'switch ($field?.definedValue) { final \$f? => '
            '${from(m.decodedType, r'$f', decodedContext)}, _ => null }';
      default:
        break;
    }
    parts.fields
      ..write(_docComment(
          'The value in [${m.key}] as it was when this value was decoded, $what. Null if '
              'there is none, or if the value was not decoded. It is not used to encode.',
          '  '))
      ..write('  $decoded? ${m.decodedKey};\n\n');
    parts.parameters.add('this.${m.decodedKey}');
    parts.arguments.write('      ${m.decodedKey}: $read,\n');
  }

  String choiceClass(Asn1Type type, _Entry entry, String? schemaName) {
    final name = entry.name;
    final (:members, :skipped) = _membersOf(type);
    if (skipped > 0) {
      warnings.add('$declaring: only one alternative without a name per type is supported: '
          'the others are not generated.');
    }
    final cases = StringBuffer();
    final classes = StringBuffer();
    for (final m in members) {
      final className = take('$name${_dartName(m.key)}');
      final context = '${className}Value';
      final asn1Name = _quoted(m.name);
      classes.write(_docComment(
          m.name.isEmpty
              ? 'The alternative without a name of [$name].'
              : 'The alternative ${m.name} of [$name].',
          ''));
      if (shape(m.type).kind == _ShapeKind.asn1Null) {
        cases.write('      case $asn1Name:\n        return $className();\n');
        classes
          ..write('final class $className extends $name {\n  $className() : super._();\n\n')
          ..write('  @override\n  Object? toValue() => const Asn1Choice($asn1Name, null);\n}\n\n');
        continue;
      }
      final dartType = text(m.type, context);
      cases.write('      case $asn1Name:\n'
          '        return $className(${from(m.type, '$_e.chosen!', context)});\n');
      classes
        ..write('final class $className extends $name {\n')
        ..write('  $className(this.value) : super._();\n\n  $dartType value;\n\n')
        ..write('  @override\n  Object? toValue() => ')
        ..write('Asn1Choice($asn1Name, ${to(m.type, 'value', context)});\n}\n\n');
    }
    if (type.isExtensible) {
      final className = take('${name}Unknown');
      cases.write('      default:\n        return $className(Asn1Codec.nodeOf($_e));\n');
      classes
        ..write(_docComment('An alternative of a later version of [$name], kept as it is.', ''))
        ..write('final class $className extends $name {\n')
        ..write('  $className(this.node) : super._();\n\n  Node node;\n\n')
        ..write('  @override\n  Object? toValue() => node;\n}\n\n');
    } else {
      cases.write('      default:\n        throw StateError(\'\${$_e.choice} is not an '
          'alternative of $name.\');\n');
    }
    final code = StringBuffer()
      ..write('///\n/// One of the classes that extend it, for each alternative.\n')
      ..write('sealed class $name {\n  $name._();\n\n')
      ..write('  /// The value of a decoded element.\n')
      ..write('  factory $name.fromElement(Asn1Element $_e) {\n')
      ..write('    switch ($_e.choice) {\n$cases    }\n  }\n\n')
      ..write('  /// What [Asn1Schema.encode] takes for the value.\n')
      ..write('  Object? toValue();\n');
    if (schemaName != null) {
      code.write(codecMembers(name, schemaName));
    }
    code
      ..write('}\n\n')
      ..write(classes);
    return code.toString();
  }

  /// The names of the items of an ENUMERATED in Dart, by their ASN.1 names. An item whose
  /// number is not exact on every platform has none.
  Map<String, String> itemsOf(Asn1Type type) => enumItems.putIfAbsent(type, () {
        final items = <String, String>{};
        final names = {..._enumNames};
        for (final n in type.namedNumbers) {
          if (n.number >= _minExactInt && n.number <= _maxExactInt) {
            items[n.name] = _uniqueName(_lowerName(n.name), names);
          }
        }
        return items;
      });

  /// An ENUMERATED: an enum with the number of each item.
  String enumClass(Asn1Type type, _Entry entry, String? schemaName) {
    final name = entry.name;
    final items = itemsOf(type);
    final code = StringBuffer('enum $name {\n');
    final seen = <BigInt>{};
    final lines = <String>[];
    for (final n in type.namedNumbers) {
      final item = items[n.name];
      if (item == null) {
        warnings.add('$declaring: the item ${n.name} has no number an int holds: not generated.');
      } else if (!seen.add(n.number)) {
        warnings.add('$declaring: the item ${n.name} has the number of another: not generated.');
      } else {
        lines.add('  $item(${n.number})');
      }
    }
    final extensible = type.isExtensible || lines.isEmpty;
    if (extensible) {
      lines.add('  /// An item of a later version of the type. It can\'t be encoded.\n'
          '  unknown(null)');
    }
    code
      ..write('${lines.join(',\n')};\n\n')
      ..write('  const $name(this.number);\n\n');
    if (extensible) {
      code
        ..write('  /// The number of the item; null for [unknown].\n')
        ..write('  final int? number;\n\n')
        ..write('  /// The item of a number; [unknown] if no item has it.\n')
        ..write('  static $name fromNumber(int number) =>\n')
        ..write(
            '      values.firstWhere((\$i) => \$i.number == number, orElse: () => unknown);\n\n')
        ..write('  /// What [Asn1Schema.encode] takes for the value.\n')
        ..write('  Object? toValue() => number ?? (throw ArgumentError(\n')
        ..write("      'An item of a later version of $name can\\'t be encoded.'));\n");
    } else {
      code
        ..write('  /// The number of the item.\n')
        ..write('  final int number;\n\n')
        ..write('  /// The item of a number.\n')
        ..write('  static $name fromNumber(int number) => values.firstWhere(\n')
        ..write('      (\$i) => \$i.number == number,\n')
        ..write("      orElse: () => throw Asn1ParseException('\$number is not an item of "
            "$name.'));\n\n")
        ..write('  /// What [Asn1Schema.encode] takes for the value.\n')
        ..write('  Object? toValue() => number;\n');
    }
    if (schemaName != null) {
      code
        ..write('\n  /// Decodes and encodes the values of [$name].\n')
        ..write('  static final codec = Asn1Codec<$name>(() => schema, ${_quoted(schemaName)},\n')
        ..write('      ($_e) => $name.fromNumber($_e.number), ($_v) => $_v.toValue());\n');
    }
    code.write('}\n\n');
    return code.toString();
  }

  /// A constant for each named bit of a BIT STRING: its position, for BitString.
  void namedBits(Asn1Type t, String context) {
    final constants = StringBuffer();
    final names = {..._enumNames};
    for (final n in t.namedNumbers) {
      if (n.number.isNegative || n.number > BigInt.from(0x7fffffff)) {
        continue;
      }
      constants.write('  static const ${_uniqueName(_lowerName(n.name), names)} = ${n.number};\n');
    }
    if (constants.isNotEmpty) {
      final name = take('${context}Bits');
      after
        ..write('/// The named bits of $context: their positions.\n')
        ..write('abstract final class $name {\n$constants}\n\n');
    }
  }
}
