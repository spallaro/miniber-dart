// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

part of '../schema.dart';

/// The classes every module has without defining or importing them (X.681 annex A and B).
const _builtinClasses = '''
    ASN1 DEFINITIONS ::= BEGIN
        TYPE-IDENTIFIER ::= CLASS { &id OBJECT IDENTIFIER UNIQUE, &Type }
            WITH SYNTAX { &Type IDENTIFIED BY &id }
        ABSTRACT-SYNTAX ::= CLASS {
            &id OBJECT IDENTIFIER UNIQUE,
            &Type,
            &property BIT STRING { handles-invalid-encodings(0) } DEFAULT {}
        } WITH SYNTAX { &Type IDENTIFIED BY &id [HAS PROPERTY &property] }
    END''';

bool _isBuiltinClass(String name) {
  return name == 'TYPE-IDENTIFIER' || name == 'ABSTRACT-SYNTAX';
}

/// An optional sign and digits alone, as a number; null for anything else.
BigInt? _parseSignedInteger(String text) {
  final digits = text.startsWith('-') || text.startsWith('+') ? text.substring(1) : text;
  if (digits.isEmpty) return null;
  if (!_onlyDigits(digits)) return null;
  return text.startsWith('-') ? -BigInt.parse(digits) : BigInt.parse(digits);
}

/// A set of ASN.1 modules, parsed from text, with references resolved across them.
///
/// Supported: the X.680 type notation (SEQUENCE, SET, CHOICE, OF, OPTIONAL, DEFAULT, extensions,
/// COMPONENTS OF, tags with EXPLICIT/IMPLICIT/AUTOMATIC TAGS), the 1988 ANY DEFINED BY, value
/// assignments (OBJECT IDENTIFIER and INTEGER values are resolved), IMPORTS between the given
/// modules, information object classes, objects and object sets (X.681), parameterized types
/// (X.683). MACROs are not supported: they are reported in [diagnostics], and types depending on
/// them become [Asn1TypeKind.openType]. Imports from modules that are not given are reported in
/// [diagnostics] too, and their references have a null target.
final class Asn1Schema {
  Asn1Schema._(this.modules, this.diagnostics)
      : _builtin = _Parser.parse(_builtinClasses, <Asn1Diagnostic>[])[0];

  /// Parses ASN.1 modules. Each text can hold one or more modules; modules can import from each
  /// other. Throws [Asn1SchemaException] for a syntax error, an unknown reference, an invalid
  /// value.
  factory Asn1Schema.parse(Iterable<String> texts) {
    final diagnostics = <Asn1Diagnostic>[];
    final modules = <Asn1Module>[];
    for (final text in texts) {
      modules.addAll(_Parser.parse(text, diagnostics));
    }
    final names = <String>{};
    for (final module in modules) {
      if (!names.add(module.name)) {
        // The first name given twice, at its second module.
        final first = modules.firstWhere((m) => modules.where((o) => o.name == m.name).length > 1);
        final second = modules.where((m) => m.name == first.name).elementAt(1);
        throw Asn1SchemaException(
            'Module ${second.name} is given twice.', second.name, second.line, second.column);
      }
    }
    final schema = Asn1Schema._(modules, diagnostics);
    try {
      _Resolver(schema).run();
    } on _UnsupportedAssignment catch (ex) {
      // Inside a parameterized type, read when it is used: there is no assignment to skip.
      throw Asn1SchemaException(
          ex.message.replaceFirst(': skipped.', ' here.'), ex.moduleName, ex.line, ex.column);
    }
    return schema;
  }

  /// The modules, in the order given.
  final List<Asn1Module> modules;

  /// Warnings: unsupported constructs, imports from modules that were not given.
  final List<Asn1Diagnostic> diagnostics;

  // Not one of modules: it holds the built-in classes alone.
  final Asn1Module _builtin;

  /// The module with the given name, or null.
  Asn1Module? getModule(String name) => modules.find((m) => m.name == name);

  /// Decodes BER/DER/CER data as a value of the given type.
  ///
  /// [data] holds exactly one value. [type] is an [Asn1Type], or the name of one: "Type" or
  /// "Module.Type". With [DecodeOptions.requireDer] or [DecodeOptions.requireCer], the rules that
  /// need the schema are checked too: contents of implicitly tagged values, DEFAULT values not
  /// encoded, SET in tag order and SET OF in encoding order. [DecodeOptions.checkConstraints]
  /// checks the constraints of the schema. [definedBy] gives the types for ANY DEFINED BY: the
  /// key is the value of the identifying component (dotted OBJECT IDENTIFIER, or INTEGER); see
  /// [Asn1Element.definedValue]. [maxDepth] and [maxNodes] are the limits of the function
  /// `decode`: they hold for the nodes read from the contents of a string too (CONTAINING),
  /// whose levels go on from the string and whose nodes count with the others.
  ///
  /// Throws [Asn1ParseException] when the data is not a valid value of the type, or is beyond
  /// the limits.
  Asn1Element decode(
    Uint8List data,
    Object type, {
    DecodeOptions options = DecodeOptions.none,
    int maxDepth = defaultMaxDepth,
    int maxNodes = noNodeLimit,
    Map<String, Asn1Type>? definedBy,
  }) =>
      _decodeData(this, data, type, options, maxDepth, maxNodes, definedBy);

  /// Decodes an already decoded node as a value of the given type: e.g. the contents of an OCTET
  /// STRING, decoded apart. The rules on identifier and length octets were, or were not, checked
  /// when the node was decoded.
  ///
  /// Throws [Asn1ParseException] when the node is not a valid value of the type.
  Asn1Element decodeNode(
    Node node,
    Object type, {
    DecodeOptions options = DecodeOptions.none,
    Map<String, Asn1Type>? definedBy,
  }) =>
      _decodeNode(this, node, type, options, definedBy);

  /// Encodes a value of the given type.
  ///
  /// [type] is an [Asn1Type], or the name of one: "Type" or "Module.Type". [value] is: a [bool];
  /// a [BigInt], an [int] or a named number as a [String] (INTEGER, ENUMERATED); a [String]
  /// (character strings, OBJECT IDENTIFIER); a [Uint8List] (OCTET STRING); a [BitString], a
  /// [Uint8List] or a list with the names of the bits set (BIT STRING); an [Asn1Time] or a
  /// [DateTime] (times); a `Map<String, Object?>` of field names, or an [Asn1Fields] (SEQUENCE,
  /// SET); a [List] or another [Iterable] (SEQUENCE OF, SET OF); an [Asn1Choice] or a map with
  /// one entry (CHOICE); a [double] (REAL); a [Node] or an encoded [Uint8List] (ANY, open types);
  /// or an [Asn1Element] (at any level). null is NULL, and an OPTIONAL component left out.
  ///
  /// [checkConstraints] checks the value against the constraints of the schema first (the ones
  /// [DecodeOptions.checkConstraints] checks when decoding).
  ///
  /// Throws [ArgumentError] when the value doesn't fit the type, or a constraint doesn't allow
  /// it, and [Asn1ParseException] when bytes given for an ANY or an open type are not an
  /// encoding.
  Uint8List encode(
    Object type,
    Object? value, {
    EncodingRules rules = EncodingRules.der,
    bool checkConstraints = false,
  }) =>
      _encodeValue(this, type, value, rules, checkConstraints);

  /// Encodes a decoded element again, from its values: the result is canonical for the rules
  /// (e.g. a DEFAULT value written in BER is left out). For a byte-for-byte copy of BER data
  /// encode `element.node` with [EncodingRules.ber]. Elements are read-only: to change a value,
  /// give [encode] a map mixing decoded elements and new values.
  ///
  /// Throws [Asn1ParseException] when the contents of a value are not valid and were not checked
  /// when it was decoded: a character that a string type doesn't allow.
  Uint8List encodeElement(Asn1Element element, {EncodingRules rules = EncodingRules.der}) =>
      tree.encode([_buildDecoded(() => _buildNode(this, element.type, element))], rules);

  /// Writes a value of the given type as JSON, by the JSON Encoding Rules (X.697): [type] and
  /// [value] are those of [encode]. With [indented] the text is on several lines.
  ///
  /// Throws [ArgumentError] when the value doesn't fit the type. Throws [Asn1ParseException]
  /// for an INTEGER of more than 4096 characters, which [fromJson] doesn't read, and, for a
  /// [value] that is a decoded element, for what the data caused, as for [elementToJson].
  String toJson(Object type, Object? value, {bool indented = false}) =>
      _toJson(_elementOf(this, type, value), indented, _isDecoded(type, value));

  /// Writes a decoded element as JSON (X.697). With [indented] the text is on several lines.
  ///
  /// Throws [Asn1ParseException] when the contents of a value are not valid and were not checked
  /// when it was decoded (a REAL that is not a number), and for an INTEGER of more than 4096
  /// characters, which [fromJson] doesn't read.
  String elementToJson(Asn1Element element, {bool indented = false}) =>
      _toJson(element, indented, true);

  /// Reads the JSON of a value of the given type (X.697). The element is the one [decode] gives
  /// for the DER encoding of the value; [DecodeOptions.checkConstraints] checks the constraints
  /// of the schema, the other options have no meaning here.
  ///
  /// Throws [Asn1ParseException] when the text is not JSON, or not a value of the type.
  Asn1Element fromJson(String json, Object type, {DecodeOptions options = DecodeOptions.none}) =>
      _fromJson(this, json, type, options);

  /// Writes a value of the given type as XML, by the basic XML Encoding Rules (X.693): [type]
  /// and [value] are those of [encode]. With [indented] the text is on several lines.
  ///
  /// Throws [ArgumentError] when the value doesn't fit the type, or holds a character that XML
  /// can't have. Throws [Asn1ParseException] for an INTEGER of more than 4096 characters, which
  /// [fromXml] doesn't read, and, for a [value] that is a decoded element, for what the data
  /// caused, as for [elementToXml].
  String toXml(Object type, Object? value, {bool indented = false}) =>
      _toXml(_elementOf(this, type, value), indented, _isDecoded(type, value));

  /// Writes a decoded element as XML (X.693). With [indented] the text is on several lines.
  ///
  /// Throws [Asn1ParseException] when a string holds a character that XML can't have, when the
  /// contents of a value are not valid and were not checked when it was decoded, and for an
  /// INTEGER of more than 4096 characters, which [fromXml] doesn't read.
  String elementToXml(Asn1Element element, {bool indented = false}) =>
      _toXml(element, indented, true);

  /// Reads the XML of a value of the given type (X.693). The element is the one [decode] gives
  /// for the DER encoding of the value; [DecodeOptions.checkConstraints] checks the constraints
  /// of the schema, the other options have no meaning here. A DTD is refused, and no entities
  /// are read but the five of XML: the text is not trusted.
  ///
  /// Throws [Asn1ParseException] when the text is not XML, or not a value of the type.
  Asn1Element fromXml(String xml, Object type, {DecodeOptions options = DecodeOptions.none}) =>
      _fromXml(this, xml, type, options);

  /// Builds the node of a value of the given type (see [encode]), to be encoded later or nested.
  Node toNode(Object type, Object? value) => _buildNode(this, type, value);

  /// A type by name: "Type" (it must be defined in a single module) or "Module.Type". Throws
  /// [ArgumentError] if there is none.
  Asn1Type getType(String name) => _get(name, (m) => m.types);

  /// A type by name: "Type" (it must be defined in a single module) or "Module.Type"; null if
  /// there is none.
  Asn1Type? tryGetType(String name) => _find(name, (m) => m.types).found;

  /// A value assignment by name: "value" (defined in a single module) or "Module.value". Throws
  /// [ArgumentError] if there is none.
  Asn1ValueAssignment getValue(String name) => _get(name, (m) => m.values);

  /// A value assignment by name: "value" (defined in a single module) or "Module.value"; null
  /// if there is none.
  Asn1ValueAssignment? tryGetValue(String name) => _find(name, (m) => m.values).found;

  /// An information object class by name: "CLASS" (defined in a single module) or
  /// "Module.CLASS". Throws [ArgumentError] if there is none.
  Asn1Class getClass(String name) {
    final found = tryGetClass(name);
    if (found == null) {
      final direct = _find(name, (m) => m.classes);
      throw ArgumentError(direct.found != null ? '$name not found.' : direct.error);
    }
    return found;
  }

  /// An information object class by name: "CLASS" (defined in a single module) or
  /// "Module.CLASS"; null if there is none.
  Asn1Class? tryGetClass(String name) {
    final found = _find(name, (m) => m.classes).found;
    if (found != null) {
      return found;
    }
    // TYPE-IDENTIFIER and ABSTRACT-SYNTAX, unless a module defines its own.
    return _isBuiltinClass(name) && !modules.any((m) => m.classes.containsKey(name))
        ? _builtin.classes[name]
        : null;
  }

  /// An information object by name: "name" (defined in a single module) or "Module.name".
  /// Throws [ArgumentError] if there is none.
  Asn1Object getObject(String name) => _get(name, (m) => m.objects);

  /// An information object by name: "name" (defined in a single module) or "Module.name"; null
  /// if there is none.
  Asn1Object? tryGetObject(String name) => _find(name, (m) => m.objects).found;

  /// An information object set by name: "Name" (defined in a single module) or "Module.Name".
  /// Throws [ArgumentError] if there is none.
  Asn1ObjectSet getObjectSet(String name) => _get(name, (m) => m.objectSets);

  /// An information object set by name: "Name" (defined in a single module) or "Module.Name";
  /// null if there is none.
  Asn1ObjectSet? tryGetObjectSet(String name) => _find(name, (m) => m.objectSets).found;

  T _get<T extends Object>(String name, Map<String, T> Function(Asn1Module module) table) {
    final result = _find(name, table);
    final found = result.found;
    if (found == null) {
      throw ArgumentError(result.error);
    }
    return found;
  }

  ({T? found, String error}) _find<T extends Object>(
      String name, Map<String, T> Function(Asn1Module module) table) {
    final dot = name.indexOf('.');
    if (dot > 0) {
      final module = getModule(name.substring(0, dot));
      final found = module != null ? table(module)[name.substring(dot + 1)] : null;
      return found != null ? (found: found, error: '') : (found: null, error: '$name not found.');
    }
    final matches = modules.where((m) => table(m).containsKey(name)).toList();
    if (matches.length == 1) {
      return (found: table(matches[0])[name], error: '');
    }
    return (
      found: null,
      error: matches.isEmpty
          ? '$name not found.'
          : '$name is defined in more modules (${matches.map((m) => m.name).join(', ')}): '
              'use Module.$name.',
    );
  }
}

// ---------------------------------------------------------------
// Resolution.
// ---------------------------------------------------------------

class _Resolver {
  final Asn1Schema _schema;
  final List<Asn1Module> _modules;
  final List<Asn1Diagnostic> _diagnostics;
  final _reportedMissingModules = <String>{};
  final _expanded = <Asn1Type>{};
  final _expanding = <Asn1Type>{};
  var _expandDepth = 0;

  _Resolver(this._schema)
      : _modules = _schema.modules,
        _diagnostics = _schema.diagnostics;

  void run() {
    _identifyModules();
    _reportMissingModules();
    _followImports();
    // The classes every module has: their fields have types of their own.
    for (final type in _classTypes(_schema._builtin)) {
      _walk(type, _linkReference);
      _walk(type, _expand);
      _walk(type, _finish);
    }
    _schema._builtin._tokens = null;
    _renameClasses();
    _classifyClassFields();
    // Objects and object sets: read now that the classes, which say how they are written, are known.
    _readObjects();
    _expandUntilNothingNew();
    // 1. References.
    _walkInstanceTypes(_linkReference);
    _walkObjectTypes(_linkReference);
    _everywhere(_linkReference, true, true);
    _dropUnsupportedObjects();
    // 2. COMPONENTS OF and automatic tagging (needs the referenced SEQUENCEs).
    _walkInstanceTypes(_expand);
    _walkObjectTypes(_expand);
    _everywhere(_expand, true, true);
    // 3. Tag modes, named numbers.
    _walkInstanceTypes(_finish);
    _walkObjectTypes(_finish);
    _everywhere(_finish, true, true);
    // A CHOICE can't be one of its own alternatives without a tag in between: no data could tell
    // the levels apart, and decoding would never end.
    _everywhere(_checkChoiceNesting, false, true);
    _walkInstanceTypes(_checkChoiceNesting);
    // 4. Values.
    _resolveValues();
    _everywhere(_resolveDefaults, false, false);
    _walkInstanceTypes(_resolveDefaults);
    _linkObjects();
    // 5. Value ranges of INTEGER types (needs the values).
    _everywhere(_resolveValueRange, false, false);
    _walkInstanceTypes(_resolveValueRange);
    // A DEFAULT value in which the component itself is absent has no end (needs the values).
    _everywhere(_checkDefaultNesting, false, false);
    _walkInstanceTypes(_checkDefaultNesting);
    _checkConstrainedTypes();
    // The text of the modules is no longer needed.
    for (final module in _modules) {
      module._tokens = null;
    }
  }

  /// Gives each module its identifier, and each import the module that has the identifier written.
  void _identifyModules() {
    // A module is known by its name and by its identifier: an import that names a module no one
    // has, with the identifier of one that is there, is from that one. (RFC 5911 imports from
    // "PKIX-CommonTypes" with the identifier of PKIX-CommonTypes-2009.)
    for (final module in _modules) {
      if (module._headerOid != null) {
        module.objectIdentifier = _tryOid(module._headerOid!, module, false);
      }
    }
    for (final module in _modules) {
      for (final imported in module._importedModules) {
        _importByIdentifier(module, imported);
      }
    }
  }

  /// An import from a module no one has by name: taken from the one module with its identifier.
  void _importByIdentifier(Asn1Module module, _ImportedModule imported) {
    if (imported.identifier == null || _schema.getModule(imported.module) != null) {
      return;
    }
    final identifier = _tryOid(imported.identifier!, module, false);
    if (identifier == null) {
      return;
    }
    final same = _modules.where((m) => m.objectIdentifier == identifier).toList();
    if (same.length != 1) {
      return;
    }
    for (final MapEntry(key: symbol, value: from) in module.imports.entries.toList()) {
      if (from == imported.module) {
        module.imports[symbol] = same[0].name;
      }
    }
    imported.module = same[0].name;
  }

  /// Reports, once for each pair of modules, the imports from modules that are not given.
  void _reportMissingModules() {
    for (final module in _modules) {
      for (final imported in module._importedModules) {
        final key = '${module.name}>${imported.module}';
        if (_schema.getModule(imported.module) == null && !_reportedMissingModules.contains(key)) {
          _reportedMissingModules.add(key);
          _diagnostics.add(Asn1Diagnostic._(
              'Module ${imported.module} is not given: types imported from it can\'t be resolved.',
              module.name,
              imported.line,
              imported.column));
        }
      }
    }
  }

  /// Takes each import from the module that defines the name, through the modules that pass it on.
  void _followImports() {
    // A name imported from a module that imports it in turn (X.680 13.13: a module exports what
    // it imports too): the import is taken from the module that defines the name.
    for (final module in _modules) {
      for (final name in [...module.imports.keys]) {
        final source = _definingModule(module.imports[name]!, name);
        if (source != null && _defines(source, name)) {
          module.imports[name] = source.name;
        }
      }
    }
  }

  /// The module that defines a name imported from the given one, or the last one found on the way.
  Asn1Module? _definingModule(String from, String name) {
    var source = _schema.getModule(from);
    for (var guard = 0; source != null && guard < 100 && !_defines(source, name); guard++) {
      final next = source.imports[name];
      final further = next != null ? _schema.getModule(next) : null;
      if (further == null) break;
      source = further;
    }
    return source;
  }

  /// Makes classes of the types that are other names for a class, until no more are found.
  void _renameClasses() {
    // OTHER-NAME ::= TYPE-IDENTIFIER: another name for a class, read as a type that is a
    // reference. Known only now that every module is there.
    for (var round = 0, renamed = 1; renamed > 0 && round < 100; round++) {
      renamed = 0;
      for (final module in _modules) {
        renamed += _renameClassesOf(module);
      }
    }
  }

  /// Makes classes of the types of a module that are other names for a class; how many they were.
  int _renameClassesOf(Asn1Module module) {
    var renamed = 0;
    for (final type in [...module.types.values]) {
      if (type.kind != Asn1TypeKind.reference ||
          type.tag != null ||
          type.constraint != null ||
          type.target != null ||
          type._argumentsStart >= 0) {
        continue;
      }
      final same = _findClass(type.referenceName!, type.referenceModule, module);
      if (same != null) {
        module.types.remove(type.name!);
        module.classes[type.name!] = same;
        module._unsupportedNames.add(type.name!);
        renamed++;
      }
    }
    return renamed;
  }

  /// Tells the object fields and the object set fields of the classes of the modules.
  void _classifyClassFields() {
    // The fields of the classes: a field written with the name of a class holds objects, not
    // values. Known only now that every module is there.
    for (final module in _modules) {
      for (final objectClass in module.classes.values) {
        for (final field in objectClass.fields) {
          _classifyField(field, module);
        }
      }
    }
  }

  /// How many sets, objects and parameterized types were read so far.
  int _expansionCount() => _allSets.length + _allObjects.length + _instances.length;

  /// Reads what is parameterized and the fields of classes, until nothing new comes out.
  void _expandUntilNothingNew() {
    // Parameterized objects and object sets, parameterized types (read once for each way they
    // are used), CLASS.&field as a type and the object sets of the table constraints. What one
    // of these reads can use the others: again, until nothing new comes out.
    for (var round = 0, before = -1; round < 20 && before != _expansionCount(); round++) {
      before = _expansionCount();
      _expandParameterizedObjects();
      _expandParameterized();
      _resolveClassFields();
    }
  }

  /// Visits the types of every module, with those of the classes and of the values if asked.
  void _everywhere(void Function(Asn1Type t) action, bool classes, bool values) {
    for (final module in _modules) {
      _walkModule(module, action, classes, values);
    }
  }

  /// Visits the types of a module, with those of its classes and of its values if asked.
  void _walkModule(Asn1Module module, void Function(Asn1Type t) action, bool classes, bool values) {
    if (classes) {
      for (final type in _classTypes(module)) {
        _walk(type, action);
      }
    }
    for (final type in module.types.values) {
      _walk(type, action);
    }
    if (values) {
      for (final value in module.values.values) {
        _walk(value.type, action);
      }
    }
  }

  /// Visits the types that are in no module (see [_instanceTypes]).
  void _walkInstanceTypes(void Function(Asn1Type t) action) {
    for (final type in _instanceTypes()) {
      _walk(type, action);
    }
  }

  /// Visits the types the objects give for their type fields.
  void _walkObjectTypes(void Function(Asn1Type t) action) {
    for (final type in _objectTypes()) {
      _walk(type, action);
    }
  }

  /// Drops the values that are information objects of a class that is not there.
  void _dropUnsupportedObjects() {
    // Information objects of a class that is not there (skipped, or one of the classes every
    // module has) can't be described: dropped.
    for (final module in _modules) {
      for (final value in [...module.values.values]) {
        if (value.type.resolve()?.kind != Asn1TypeKind.openType) {
          continue;
        }
        module.values.remove(value.name);
        module._unsupportedNames.add(value.name);
        _diagnostics.add(Asn1Diagnostic._(
            'Information object ${value.name} is not supported: skipped.',
            module.name,
            value.value.line,
            value.value.column));
      }
    }
  }

  /// Resolves the identifiers of the modules and their value assignments.
  void _resolveValues() {
    for (final module in _modules) {
      if (module._headerOid != null) {
        module.objectIdentifier = _tryOid(module._headerOid!, module, false);
      }
      for (final value in module.values.values) {
        _resolveValueAssignment(value, {});
      }
    }
  }

  /// A constraint can't include the type it is written for (needs the values).
  void _checkConstrainedTypes() {
    final List<Asn1Type> constrained = [];
    void addConstrained(Asn1Type type) {
      if (type.constraint != null) constrained.add(type);
    }

    for (final module in _modules) {
      for (final type in module.types.values) {
        _walk(type, addConstrained);
      }
    }
    _walkInstanceTypes(addConstrained);
    _checkContainedSubtypes(_schema, constrained);
  }

  /// The types that are in no module: parameterized types read for their uses, and the types in the
  /// fields of parameterized classes read for theirs.
  List<Asn1Type> _instanceTypes() {
    final types = [..._instances.values];
    for (final instance in [..._classInstances.values]) {
      for (final field in instance.fields) {
        if (field.type != null) types.add(field.type!);
        if (field.defaultType != null) types.add(field.defaultType!);
      }
    }
    return types;
  }

  /// "(lower..upper)" alone: other constraints (unions, extensible ranges, SIZE, FROM...) are left as text.
  void _resolveValueRange(Asn1Type type) {
    final text = type.constraint?.trim();
    if (text == null || text.length < 2 || !text.startsWith('(') || !text.endsWith(')')) return;
    final parts = text.substring(1, text.length - 1).split('..');
    if (parts.length != 2) return;
    final minimum = _tryBound(parts[0].trim(), 'MIN', type);
    final maximum = _tryBound(parts[1].trim(), 'MAX', type);
    if (!minimum.known || !maximum.known) {
      return;
    }
    type._rangeMinimum = minimum.value;
    type._rangeMaximum = maximum.value;
    type._hasValueRange = true;
  }

  /// The bound, null for MIN or MAX; known says whether it was understood.
  ({bool known, BigInt? value}) _tryBound(String text, String unbounded, Asn1Type type) {
    if (text == unbounded) {
      return (known: true, value: null);
    }
    // A named number of the type: INTEGER { low(0), high(9) } (low..high).
    final named = type.resolve()?.namedNumbers.find((n) => n.name == text);
    if (named != null) {
      return (known: true, value: named.number);
    }
    final number = _parseSignedInteger(text);
    if (number != null) {
      return (known: true, value: number);
    }
    if (text.isNotEmpty && _isLower(text[0])) {
      final value = _findValue(text, type.module)?.value.number;
      if (value != null) {
        return (known: true, value: value);
      }
    }
    return (known: false, value: null);
  }

  // ---------------------------------------------------------------
  // Information objects and object sets.
  // ---------------------------------------------------------------

  // Every object, those written in place inside sets and other objects included.
  final List<Asn1Object> _allObjects = [];
  final List<Asn1ObjectSet> _allSets = [];

  // The same, to tell at once if one is there.
  final Set<Asn1Object> _knownObjects = Set.identity();
  final Set<Asn1ObjectSet> _knownSets = Set.identity();

  // The objects in all the sets, counted in each set that lists them.
  int _objectsInSets = 0;

  final Map<Asn1Object, Asn1Value?> _uniqueValues = Map.identity();

  /// A class with a definition among the given modules, by the name written in a module.
  Asn1Class? _findClass(String name, String? qualifier, Asn1Module module) {
    if (qualifier != null) {
      return _schema.getModule(qualifier)?.classes[name];
    }
    final own = module.classes[name];
    if (own != null) {
      return own;
    }
    if (module.types.containsKey(name)) {
      return null;
    }
    final from = module.imports[name];
    final imported = from != null ? _schema.getModule(from)?.classes[name] : null;
    if (imported != null) {
      return imported;
    }
    // The classes every module has (X.681 annex A and B).
    return _isBuiltinClass(name) ? _schema._builtin.classes[name] : null;
  }

  /// A class by the name written in a type that is part of a parameterized type: the class given
  /// for a parameter, or a class of the modules.
  Asn1Class? _classIn(
      Map<String, _Argument>? environment, String name, String? qualifier, Asn1Module module) {
    final given = qualifier == null && environment != null ? environment[name]?.objectClass : null;
    return given ?? _findClass(name, qualifier, module);
  }

  void _readObjects() {
    // name{parameters} GOVERNOR ::= { ... }: a parameterized object or object set if the governor
    // is a class, or one of the parameters. A parameterized value otherwise.
    for (final module in _modules) {
      for (final definition in [...module._parameterizedObjects.values]) {
        _sortParameterized(module, definition);
      }
    }
    for (final module in _modules) {
      // name CLASS ::= { ... } was read as a value: an object, if CLASS is a class.
      for (final value in [...module.values.values].where((v) => v._bodyStart >= 0)) {
        _readValueAsObject(module, value);
      }
      for (final pending in module._pendingSets) {
        _readPendingSet(module, pending);
      }
    }
    _collectReadObjects();
  }

  /// Reports an object or a set that could not be read; what is not a schema error is thrown again.
  void _objectNotSupported(
      String what, String name, Object ex, Asn1Module module, int line, int column) {
    if (ex is! Asn1SchemaException) throw ex;
    _diagnostics.add(Asn1Diagnostic._(
        '$what $name is not supported (${_trimEnd(ex.message, '.')}): skipped.',
        module.name,
        line,
        column));
  }

  /// What was read as a parameterized object: kept, or a parameterized value or value set if the
  /// governor is not a class.
  void _sortParameterized(Asn1Module module, _ParameterizedType definition) {
    if (_findClass(definition.governor!, definition.governorModule, module) != null ||
        definition.governorModule == null &&
            definition.parameters.any((p) => p.name == definition.governor)) {
      return;
    }
    module._parameterizedObjects.remove(definition.name);
    final typeStart = definition._bodyStart - (definition.governorModule != null ? 4 : 2);
    if (!definition.isSet && !module._parameterizedValues.containsKey(definition.name)) {
      // name{...} Type ::= { ... }: a parameterized value of a type, in braces.
      final value = _ParameterizedType(definition.name, module, definition.parameters, typeStart);
      value.line = definition.line;
      value.column = definition.column;
      module._parameterizedValues[definition.name] = value;
      return;
    }
    if (definition.isSet &&
        !module._parameterized.containsKey(definition.name) &&
        !module.types.containsKey(definition.name)) {
      // Name{...} Type ::= { ... }: a parameterized set of values of a type.
      final valueSet =
          _ParameterizedType(definition.name, module, definition.parameters, typeStart);
      valueSet.isValueSet = true;
      valueSet.line = definition.line;
      valueSet.column = definition.column;
      module._parameterized[definition.name] = valueSet;
      return;
    }
    _diagnostics.add(Asn1Diagnostic._(
        'Parameterized assignment ${definition.name} is not supported: skipped.',
        module.name,
        definition.line,
        definition.column));
  }

  /// A value written in braces after the name of a class: read as an object of the class.
  void _readValueAsObject(Asn1Module module, Asn1ValueAssignment value) {
    var objectClass = _findClass(value.type.referenceName!, value.type.referenceModule, module);
    if (objectClass == null && value.type._argumentsStart >= 0) {
      // name CLASS{...} ::= { ... }: an object of a parameterized class.
      try {
        objectClass = _classInstance(value.type.referenceName!, value.type.referenceModule, module,
            value.type._argumentsStart, value.type._environment);
      } catch (ex) {
        module.values.remove(value.name);
        module._unsupportedNames.add(value.name);
        _objectNotSupported(
            'Information object', value.name, ex, module, value.value.line, value.value.column);
        return;
      }
    }
    if (objectClass == null) {
      return;
    }
    module.values.remove(value.name);
    try {
      module.objects[value.name] =
          _Parser.parseObjectAt(module, value._bodyStart, value.name, objectClass, _diagnostics);
    } catch (ex) {
      module._unsupportedNames.add(value.name);
      _objectNotSupported(
          'Information object', value.name, ex, module, value.value.line, value.value.column);
    }
  }

  /// A set written in braces after a governor: an object set of the class, or a set of values.
  void _readPendingSet(Asn1Module module, _PendingSet pending) {
    var objectClass = _findClass(pending.governor, pending.governorModule, module);
    if (objectClass == null && pending.governorArguments >= 0) {
      // Name CLASS{...} ::= { ... }: an object set of a parameterized class.
      try {
        objectClass =
            _classInstance(pending.governor, null, module, pending.governorArguments, null);
      } catch (ex) {
        _objectNotSupported(
            'Information object set', pending.name, ex, module, pending.line, pending.column);
        return;
      }
    }
    if (objectClass == null) {
      _readValueSet(module, pending);
      return;
    }
    try {
      module.objectSets[pending.name] = _Parser.parseObjectSetAt(
          module, pending._bodyStart, pending.name, objectClass, _diagnostics);
    } catch (ex) {
      _objectNotSupported(
          'Information object set', pending.name, ex, module, pending.line, pending.column);
    }
  }

  /// A set whose governor is not a class: a type with the set as a constraint, or skipped.
  void _readValueSet(Asn1Module module, _PendingSet pending) {
    // A set of values of a type (X.680 16.6): the type with the set as a constraint.
    final subtype = _valueSetType(module, pending);
    if (subtype != null) {
      subtype.name = pending.name;
      module.types[pending.name] = subtype;
      module._unsupportedNames.remove(pending.name);
      return;
    }
    // Or a set of objects of a class that is not there.
    _diagnostics.add(Asn1Diagnostic._(
        'Information object (set) ${pending.name} is not supported: skipped.',
        module.name,
        pending.line,
        pending.column));
  }

  /// Lists the objects and the sets of the modules, with those written inside them.
  void _collectReadObjects() {
    for (final module in _modules) {
      for (final item in module.objects.values) {
        _collect(item);
      }
      for (final set in module.objectSets.values) {
        _collectSet(set);
      }
      module._pendingSets.length = 0;
      module._pendingSetNames.clear();
    }
  }

  // ---------------------------------------------------------------
  // Parameterized types (X.683).
  // ---------------------------------------------------------------

  // A parameterized type with what is given for its parameters: read once.
  final _instances = <String, Asn1Type>{};

  void _expandParameterized() {
    final pending = _parameterizedUses();
    for (var next = 0; next < pending.length; next++) {
      _expandUse(pending[next].type, pending[next].depth, pending);
    }
  }

  /// Adds the uses of parameterized types, not read yet, written in a type and inside it.
  void _addParameterizedUses(Asn1Type root, int depth, List<({Asn1Type type, int depth})> pending) {
    _walk(root, (t) {
      if (t._argumentsStart >= 0 && t.target == null && t.kind == Asn1TypeKind.reference) {
        pending.add((type: t, depth: depth));
      }
    });
  }

  /// The uses of parameterized types, not read yet, in the modules and in the objects.
  List<({Asn1Type type, int depth})> _parameterizedUses() {
    final List<({Asn1Type type, int depth})> pending = [];
    for (final module in _modules) {
      for (final type in _classTypes(module)) {
        _addParameterizedUses(type, 1, pending);
      }
      for (final type in module.types.values) {
        _addParameterizedUses(type, 1, pending);
      }
      for (final value in module.values.values) {
        _addParameterizedUses(value.type, 1, pending);
      }
    }
    for (final type in _objectTypes()) {
      _addParameterizedUses(type, 1, pending);
    }
    return pending;
  }

  /// Reads the parameterized type of a use; an open type, with a warning, if it can't be read.
  void _expandUse(Asn1Type use, int depth, List<({Asn1Type type, int depth})> pending) {
    if (use.target != null) {
      return;
    }
    final name = use.referenceModule != null
        ? '${use.referenceModule}.${use.referenceName}'
        : use.referenceName!;
    final definition = _findNamed(name, use.module, (m) => m._parameterized);
    var reason = '';
    if (definition != null) {
      _checkExpansionLimits(use, depth);
      try {
        final before = _instances.length;
        use.target = _instantiate(use, definition);
        if (_instances.length > before) {
          // the parameterized types it uses in turn
          _addParameterizedUses(use.target!, depth + 1, pending);
        }
        return;
      } catch (ex) {
        if (ex is! Asn1SchemaException) rethrow;
        reason = ' (${_trimEnd(ex.message, '.')})';
      }
    }
    _warn(
        'Parameterized type ${use.referenceName}{...} is not supported$reason: its values are kept as plain nodes.',
        use);
    use.kind = Asn1TypeKind.openType;
    use.referenceName = null;
    use.referenceModule = null;
  }

  /// Throws if parameterized types were expanded too many times, or one in the other too deep.
  void _checkExpansionLimits(Asn1Type use, int depth) {
    if (_instances.length >= _maxExpansions) {
      throw _error(
          'Parameterized types expanded more than $_maxExpansions times: ${use.referenceName}{...} never ends.',
          use);
    }
    if (depth > _maxInstantiationDepth) {
      throw _error(
          'Parameterized types used one in the other for more than $_maxInstantiationDepth levels: ${use.referenceName}{...} never ends.',
          use);
    }
  }

  // ---------------------------------------------------------------
  // Fields of classes as types, table constraints (X.681 14, X.682 10).
  // ---------------------------------------------------------------

  final _classFieldsDone = <Asn1Type>{};

  void _resolveClassFields() {
    for (final type in _classFieldUses()) {
      if (_classFieldsDone.contains(type)) {
        continue;
      }
      _classFieldsDone.add(type);
      _resolveClassField(type);
    }
  }

  /// Adds the types written as CLASS.&field in a type and inside it.
  void _addClassFieldUses(Asn1Type root, Set<Asn1Type> found) {
    _walk(root, (t) {
      if (t._classReference != null) found.add(t);
    });
  }

  /// The types written as CLASS.&field in the modules, in the objects and in what was expanded.
  Set<Asn1Type> _classFieldUses() {
    final found = <Asn1Type>{};
    for (final module in _modules) {
      for (final type in _classTypes(module)) {
        _addClassFieldUses(type, found);
      }
      for (final type in module.types.values) {
        _addClassFieldUses(type, found);
      }
      for (final value in module.values.values) {
        _addClassFieldUses(value.type, found);
      }
    }
    for (final type in _objectTypes()) {
      _addClassFieldUses(type, found);
    }
    for (final type in _instanceTypes()) {
      _addClassFieldUses(type, found);
    }
    return found;
  }

  /// The class of a type written as CLASS.&field; null if it is not there or can't be read.
  Asn1Class? _classOfFieldUse(Asn1Type type) {
    if (type._classArgumentsStart < 0) {
      return _classIn(type._environment, type._classReference!, type._classModule, type.module);
    }
    // CLASS{...}.&field: the parameterized class, with what is given for its parameters.
    try {
      return _classInstance(type._classReference!, type._classModule, type.module,
          type._classArgumentsStart, type._environment);
    } catch (ex) {
      if (ex is! Asn1SchemaException) rethrow;
      return null;
    }
  }

  /// CLASS.&field as a type: the field, its table constraint, and the type of a fixed type field.
  void _resolveClassField(Asn1Type type) {
    final objectClass = _classOfFieldUse(type);
    if (objectClass != null && type._environment?.containsKey(type._classReference!) == true) {
      type._classReference = objectClass.name; // a parameter: the class given for it
    }
    final written =
        '${type._classReference}${type._classArgumentsStart >= 0 ? '{...}' : ''}.${type._classFieldPath}';
    final field = objectClass?.getField(type._classFieldPath!);
    if (field == null ||
        field.kind != Asn1FieldKind.type &&
            field.kind != Asn1FieldKind.fixedTypeValue &&
            field.kind != Asn1FieldKind.variableTypeValue) {
      // A class that is not there, a field of a field, a set: an open type, as before.
      _reportClassFieldUse(type, objectClass, written);
      type.definedBy = null;
      type._atComponents = null;
      return;
    }
    type.classField = field;
    if (type._tableStart >= 0) {
      _resolveTableSet(type, objectClass!, written);
    }
    if (type.objectSet == null) {
      type.definedBy = null;
      type._atComponents = null;
    }
    if (field.kind == Asn1FieldKind.fixedTypeValue) {
      // EXTENSION.&id: a value of the type of the field.
      type.kind = Asn1TypeKind.reference;
      type.referenceName = written;
      type.target = field.type;
      type.definedBy = null;
      type._atComponents = null;
    }
  }

  /// Warns of a CLASS.&field that stays an open type; throws for an INSTANCE OF with a type.
  void _reportClassFieldUse(Asn1Type type, Asn1Class? objectClass, String written) {
    if (type._instanceOf == null) {
      _warn(
          'Information object class field $written is not supported: its values are kept as plain nodes.',
          type);
    } else if (objectClass == null && type._classArgumentsStart < 0 && _classNameIsAType(type)) {
      // The name of a type: X.681 annex C wants a class.
      throw _error(
          'INSTANCE OF needs an information object class: ${type._instanceOf} is a type.', type);
    } else if (type._classFieldPath == '&id') {
      // A class that is not there (of a module not given), or without &id and &Type.
      _warn('INSTANCE OF ${type._instanceOf} is not supported: its values are kept as plain nodes.',
          type);
    }
  }

  /// True if what is written for the class of CLASS.&field is the name of a type.
  bool _classNameIsAType(Asn1Type type) {
    final name = type._classModule != null
        ? '${type._classModule}.${type._classReference}'
        : type._classReference!;
    return _findNamed(name, type.module, (m) => m.types) != null ||
        type._classModule == null && _builtin(type._classReference!, type) != null;
  }

  /// Reads the object set of the table constraint of a type; warns if it can't be read.
  void _resolveTableSet(Asn1Type type, Asn1Class objectClass, String written) {
    try {
      type.objectSet = _tableSet(type, objectClass);
    } catch (ex) {
      if (ex is! Asn1SchemaException) rethrow;
      _warn(
          'The table constraint of $written is not supported (${_trimEnd(ex.message, '.')}): '
          'its values are kept as plain nodes.',
          type);
    }
  }

  /// The object set of a table constraint: the one named, if it is one alone.
  Asn1ObjectSet _tableSet(Asn1Type type, Asn1Class objectClass) {
    final set = _Parser.parseObjectSetAt(
        type.module, type._tableStart, null, objectClass, _diagnostics, type._environment);
    final same = _theSetItIs(set);
    if (same == set) {
      _collectSet(set);
    }
    return same;
  }

  /// { OtherSet } is OtherSet: the set a set written in place stands for, if it is one alone.
  Asn1ObjectSet _theSetItIs(Asn1ObjectSet set) {
    for (var guard = 0;
        guard < 100 &&
            set.name == null &&
            set._elements.length == 1 &&
            set._elements[0].isPlain &&
            !set.isExtensible;
        guard++) {
      final only = set._elements[0];
      final other = only.objectSet ??
          (only._reference != null
              ? _findNamed(only._reference!, set.module, (m) => m.objectSets)
              : null);
      if (other == null) {
        break;
      }
      set = other;
    }
    return set;
  }

  final _identities = <Object, int>{};

  /// What tells an argument from another: two uses with the same arguments are one type.
  String _argumentKey(_Argument argument, Asn1Module use) {
    Object? thing = argument.object ?? argument.objectClass;
    if (argument.type != null) {
      // Through the parameters of the types it is written in, to the type first given.
      var type = argument.type;
      while (type!.kind == Asn1TypeKind.reference &&
          type.target != null &&
          type.tag == null &&
          type.constraint == null) {
        type = type.target;
      }
      if (type.kind == Asn1TypeKind.reference &&
          type.tag == null &&
          type.constraint == null &&
          type._argumentsStart < 0) {
        return 'type ${type.module.name}:${type.referenceModule ?? ''}.${type.referenceName ?? ''}';
      }
      if (type.kind != Asn1TypeKind.reference &&
          type.tag == null &&
          type._parsedComponents.isEmpty &&
          type.elementType == null &&
          type.namedNumbers.isEmpty) {
        // BOOLEAN, UTF8String (SIZE (1..8)): written again, it is the same type.
        return 'plain ${type.module.name}:$type ${type.constraint ?? ''}';
      }
      thing = type;
    }
    if (thing == null) {
      // Values and object sets: as written, in the module they are written in.
      return '${use.name}:${argument.text}';
    }
    var id = _identities[thing];
    if (id == null) {
      id = _identities.length;
      _identities[thing] = id;
    }
    return '#$id';
  }

  String _keyOf(_ParameterizedType definition, List<_Argument> parameters, Asn1Module use) {
    return '${definition.module.name}.${definition.name}: ${parameters.map((a) => _argumentKey(a, use)).join(' , ')}';
  }

  /// What a use gives for the parameters of a parameterized type, object or object set.
  List<_Argument> _readArguments(_ParameterizedType definition, Asn1Module use, int argumentsStart,
      Map<String, _Argument>? environment) {
    final List<_ParameterKind> kinds = [];
    final List<Asn1Class?> classes = [];
    for (final parameter in definition.parameters) {
      final objectClass = parameter.governor != null
          ? _findClass(parameter.governor!, parameter.governorModule, definition.module)
          : null;
      classes.add(objectClass);
      kinds.add(_parameterKind(parameter, objectClass, definition.module));
    }
    final given = _Parser.parseArgumentsAt(
        use,
        argumentsStart,
        definition.parameters,
        kinds,
        classes,
        environment,
        (name, qualifier) => _classIn(environment, name, qualifier, use),
        _diagnostics);
    for (final argument in given) {
      if (argument.objectSet != null) {
        argument.objectSet = _theSetItIs(argument.objectSet!);
      }
    }
    _linkArgumentObjects(given, use);
    // Sets and objects written in place for a parameter are read like the others.
    _collectArguments(given);
    return given;
  }

  /// What a parameter stands for, by its name and by its governor, whose class is given if it is one.
  _ParameterKind _parameterKind(_Parameter parameter, Asn1Class? objectClass, Asn1Module module) {
    final lower = _isLower(parameter.name[0]);
    if (!parameter.hasGovernor) {
      return lower ? _ParameterKind.unsupported : _ParameterKind.type;
    }
    if (objectClass != null) {
      return lower ? _ParameterKind.object : _ParameterKind.objectSet;
    }
    if (lower) {
      return _ParameterKind.value;
    }
    // Type:Name with a capital letter is a set of values of the type; not if the governor
    // comes from a module that is not given, where it can be a class.
    return _governorIsUnknown(parameter, module)
        ? _ParameterKind.unsupported
        : _ParameterKind.valueSet;
  }

  /// True if the governor of a parameter comes from a module that is not given.
  bool _governorIsUnknown(_Parameter parameter, Asn1Module module) {
    if (parameter.governor != null && parameter.governorModule == null) {
      final from = module.imports[parameter.governor];
      return from != null && _schema.getModule(from) == null;
    }
    return parameter.governorModule != null && _schema.getModule(parameter.governorModule!) == null;
  }

  /// Gives the arguments written as the name of an object the object; throws if it is not there.
  void _linkArgumentObjects(List<_Argument> given, Asn1Module use) {
    for (final argument in given) {
      if (argument._reference != null) {
        argument.object = _findNamed(argument._reference!, use, (m) => m.objects);
        if (argument.object == null) {
          throw Asn1SchemaException('${argument._reference} is not available.', use.name, 0, 0);
        }
      }
    }
  }

  void _collectArguments(List<_Argument> given) {
    for (final argument in given) {
      if (argument.objectSet != null && !_knownSets.contains(argument.objectSet)) {
        _collectSet(argument.objectSet!);
      }
      if (argument.object != null &&
          argument._reference == null &&
          !_knownObjects.contains(argument.object)) {
        _collect(argument.object!);
      }
    }
  }

  static Map<String, _Argument> _environmentOf(
      _ParameterizedType definition, List<_Argument> given) {
    final environment = <String, _Argument>{};
    for (var i = 0; i < given.length; i++) {
      environment[definition.parameters[i].name] = given[i];
    }
    return environment;
  }

  // ---------------------------------------------------------------
  // Parameterized classes and values (X.683).
  // ---------------------------------------------------------------

  // A parameterized class, or value, with what is given for its parameters: read once.
  final _classInstances = <String, Asn1Class>{};
  final _valueInstances = <String, Asn1ValueAssignment>{};

  /// CLASS{...}: the parameterized class, read with what is given for its parameters. Null if no
  /// parameterized class has that name.
  Asn1Class? _classInstance(String name, String? qualifier, Asn1Module module, int argumentsStart,
      Map<String, _Argument>? environment) {
    final definition = _findNamed(
        qualifier != null ? '$qualifier.$name' : name, module, (m) => m._parameterizedClasses);
    if (definition == null) {
      return null;
    }
    final given = _readArguments(definition, module, argumentsStart, environment);
    final key = _keyOf(definition, given, module);
    final known = _classInstances[key];
    if (known != null) {
      return known;
    }
    if (_classInstances.length >= _maxExpansions) {
      throw Asn1SchemaException('Parameterized classes expanded more than $_maxExpansions times.',
          module.name, definition.line, definition.column);
    }
    final instance = _Parser.parseClassAt(definition.module, definition._bodyStart, definition.name,
        _Resolver._environmentOf(definition, given), _diagnostics);
    for (final field in instance.fields) {
      _classifyField(field, definition.module);
    }
    _classInstances[key] = instance;
    return instance;
  }

  /// name{...}: the parameterized value, read with what is given for its parameters. Null if no
  /// parameterized value has that name.
  Asn1ValueAssignment? _valueInstance(Asn1Value use, Asn1Module module) {
    final definition = _findNamed(use.text, module, (m) => m._parameterizedValues);
    if (definition == null) {
      return null;
    }
    final given = _readArguments(definition, module, use._argumentsStart, use._environment);
    final key = _keyOf(definition, given, module);
    final known = _valueInstances[key];
    if (known != null) {
      return known;
    }
    if (_valueInstances.length >= _maxExpansions) {
      throw _errorAt(
          'Parameterized values expanded more than $_maxExpansions times: ${use.text}{...} never ends.',
          use,
          module);
    }
    final read = _Parser.parseValueDefinitionAt(definition.module, definition._bodyStart,
        _Resolver._environmentOf(definition, given), _diagnostics);
    _walk(read.type, (t) => _linkReference(t));
    _walk(read.type, (t) => _expand(t));
    _walk(read.type, (t) => _finish(t));
    final instance =
        Asn1ValueAssignment._(definition.name, read.type, read.value, definition.module);
    _valueInstances[key] = instance;
    return instance;
  }

  /// The value a name in a value stands for: a value of the modules, or a parameterized value with
  /// what is given for its parameters.
  Asn1ValueAssignment? _referencedValue(Asn1Value reference, Asn1Module module) {
    return reference._argumentsStart >= 0
        ? _valueInstance(reference, module)
        : _findValue(reference.text, module);
  }

  // ---------------------------------------------------------------
  // Parameterized objects and object sets (X.683).
  // ---------------------------------------------------------------

  // A parameterized object or object set with what is given for its parameters: read once.
  final _objectInstances = <String, Object /*Asn1Object | Asn1ObjectSet*/ >{};
  var _checkedSets = 0;

  /// Name{...} in the object sets read so far: the object or the set, read with what is given for the parameters.
  void _expandParameterizedObjects() {
    for (; _checkedSets < _allSets.length; _checkedSets++) {
      final set = _allSets[_checkedSets];
      for (final element in set._elements.expand((e) => [...e.all()])) {
        _expandParameterizedElement(set, element);
      }
    }
  }

  /// Name{...} as an element of a set: the object or the set it stands for; left out if not read.
  void _expandParameterizedElement(Asn1ObjectSet set, _ObjectSetElement element) {
    if (element._argumentsStart < 0 ||
        element.object != null ||
        element.objectSet != null ||
        element._reference == null) {
      return;
    }
    final definition = _findNamed(element._reference!, set.module, (m) => m._parameterizedObjects);
    if (definition == null) {
      return; // reported when the objects of the set are put together
    }
    if (_objectInstances.length >= _maxExpansions) {
      throw Asn1SchemaException(
          'Parameterized objects expanded more than $_maxExpansions times: ${element._reference}{...} never ends.',
          set.module.name,
          element.line,
          element.column);
    }
    try {
      _instantiateElement(set, element, definition);
    } catch (ex) {
      if (ex is! Asn1SchemaException) rethrow;
      _diagnostics.add(Asn1Diagnostic._(
          'Parameterized ${element._reference}{...} is not supported (${_trimEnd(ex.message, '.')}): '
          'left out of the object set${set.name != null ? ' ${set.name!}' : ''}.',
          set.module.name,
          element.line,
          element.column));
      element._reference = null;
      element._argumentsStart = -1;
      element.union = []; // nothing
    }
  }

  /// Gives an element of a set the parameterized object or set it names, read once for its arguments.
  void _instantiateElement(
      Asn1ObjectSet set, _ObjectSetElement element, _ParameterizedType definition) {
    final given =
        _readArguments(definition, set.module, element._argumentsStart, element._environment);
    final environment = _Resolver._environmentOf(definition, given);
    final objectClass =
        _classIn(environment, definition.governor!, definition.governorModule, definition.module);
    if (objectClass == null) {
      throw Asn1SchemaException(
          '${definition.governor} is not a class.', set.module.name, element.line, element.column);
    }
    final key = _keyOf(definition, given, set.module);
    var instance = _objectInstances[key];
    if (instance == null) {
      instance = _readObjectInstance(definition, objectClass, environment);
      _objectInstances[key] = instance;
    }
    element.objectSet = instance is Asn1ObjectSet ? instance : null;
    element.object = instance is Asn1Object ? instance : null;
  }

  /// Reads a parameterized object, or object set, with what is given for its parameters.
  Object _readObjectInstance(
      _ParameterizedType definition, Asn1Class objectClass, Map<String, _Argument> environment) {
    if (definition.isSet) {
      final read = _Parser.parseObjectSetAt(
          definition.module, definition._bodyStart, null, objectClass, _diagnostics, environment);
      _collectSet(read);
      return read;
    }
    final read = _Parser.parseObjectAt(
        definition.module, definition._bodyStart, null, objectClass, _diagnostics, environment);
    _collect(read);
    return read;
  }

  /// The type, read with what the use gives for the parameters; the one already read, if the same
  /// was given before.
  Asn1Type _instantiate(Asn1Type use, _ParameterizedType definition) {
    final given = _readArguments(definition, use.module, use._argumentsStart, use._environment);
    final key = _keyOf(definition, given, use.module);
    final known = _instances[key];
    if (known != null) {
      return known;
    }
    final environment = _Resolver._environmentOf(definition, given);
    final instance = definition.isValueSet
        ? _Parser.parseValueSetTypeAt(
            definition.module, definition._bodyStart, _diagnostics, environment)
        : _Parser.parseTypeAt(definition.module, definition._bodyStart, environment, _diagnostics);
    instance.name = definition.name;
    instance._argumentNames = _argumentNames(given);
    _instances[key] = instance;
    _collectArguments(given);
    return instance;
  }

  /// "Name Governor ::= { ... }" where the governor is a type that is there: the value set as a
  /// type. Null if the governor is not a type (a class of a module not given, a name that is not
  /// defined).
  Asn1Type? _valueSetType(Asn1Module module, _PendingSet pending) {
    try {
      final type = _Parser.parseValueSetTypeAt(module, pending.governorStart, _diagnostics);
      var governor = type;
      while (governor.kind == Asn1TypeKind.reference && governor.target != null) {
        governor = governor.target!;
      }
      if (governor.kind == Asn1TypeKind.reference) {
        final found = _lookup(governor);
        if (found == null || found.kind == Asn1TypeKind.openType) {
          return null;
        }
      }
      return type;
    } catch (ex) {
      if (ex is! Asn1SchemaException) rethrow;
      return null;
    }
  }

  void _collect(Asn1Object item) {
    _allObjects.add(item);
    _knownObjects.add(item);
    for (final setting in item.settings) {
      if (setting.object != null) _collect(setting.object!);
      if (setting.objectSet != null) _collectSet(setting.objectSet!);
    }
  }

  void _collectSet(Asn1ObjectSet set) {
    _allSets.add(set);
    _knownSets.add(set);
    for (final top in set._elements) {
      for (final element in top.all()) {
        if (element.object != null && !_knownObjects.contains(element.object)) {
          _collect(element.object!);
        }
      }
    }
  }

  /// The types the objects give for their type fields.
  List<Asn1Type> _objectTypes() {
    final List<Asn1Type> types = [];
    for (final item in _allObjects) {
      for (final setting in item.settings) {
        if (setting.type != null) types.add(setting.type!);
      }
    }
    return types;
  }

  T? _findNamed<T>(
      String name, Asn1Module module, Map<String, T> Function(Asn1Module module) table) {
    final dot = name.indexOf('.');
    if (dot > 0) {
      final other = _schema.getModule(name.substring(0, dot));
      return other != null ? table(other)[name.substring(dot + 1)] : null;
    }
    final local = table(module)[name];
    if (local != null) {
      return local;
    }
    final from = module.imports[name];
    final source = from != null ? _schema.getModule(from) : null;
    return source != null ? table(source)[name] : null;
  }

  /// References between objects and sets, the values of the fields, the objects of each set.
  void _linkObjects() {
    for (final item in _allObjects) {
      for (final setting in item.settings) {
        if (setting._reference != null) {
          _linkSettingReference(item, setting);
        } else if (setting.value != null &&
            (setting.field.kind == Asn1FieldKind.fixedTypeValue ||
                setting.field.kind == Asn1FieldKind.variableTypeValue)) {
          _resolveSetting(item, setting);
        }
      }
    }
    final done = <Asn1ObjectSet>{};
    for (final set in _allSets) {
      _flatten(set, done, {});
    }
  }

  /// A field given by name: the object or the object set with that name, if it is there.
  void _linkSettingReference(Asn1Object item, Asn1FieldSetting setting) {
    if (setting.field.kind == Asn1FieldKind.object) {
      setting.object = _findNamed(setting._reference!, item.module, (m) => m.objects);
    } else {
      setting.objectSet = _findNamed(setting._reference!, item.module, (m) => m.objectSets);
    }
    if (setting.object == null && setting.objectSet == null) {
      // Not defined, skipped, or of a module that was not given.
      _diagnostics.add(Asn1Diagnostic._(
          '${setting._reference}, given for &${setting.name}, is not available: the field is left empty.',
          item.module.name,
          setting.line,
          setting.column));
    }
  }

  void _resolveSetting(Asn1Object item, Asn1FieldSetting setting) {
    // The type of the value: the one of the field, or the one the object gives for the field
    // that holds it.
    final type = (setting.field.kind == Asn1FieldKind.fixedTypeValue
        ? setting.field.type?.resolve()
        : item.get(setting.field.typeField!)?.type?.resolve());
    final value = setting.value!;
    try {
      if (type?.kind == Asn1TypeKind.objectIdentifier || type?.kind == Asn1TypeKind.relativeOid) {
        value.objectIdentifier ??=
            _oid(value, item.module, {}, type!.kind == Asn1TypeKind.relativeOid);
      } else if (type?.kind == Asn1TypeKind.integer || type?.kind == Asn1TypeKind.enumerated) {
        value.number ??= _integerValue(value, item.module, {}, type);
      }
    } catch (ex) {
      if (ex is! _MissingModuleValue) rethrow;
      // Reported by the missing module diagnostic.
    }
  }

  List<Asn1Object> _flatten(
      Asn1ObjectSet set, Set<Asn1ObjectSet> done, Set<Asn1ObjectSet> visiting) {
    if (done.contains(set)) {
      return set.objects;
    }
    if (visiting.contains(set)) {
      throw Asn1SchemaException(
          'Object set ${set.name} refers back to itself.', set.module.name, set.line, set.column);
    }
    if (visiting.length >= _maxSetNesting) {
      // Each set is read inside the one that includes it: the stack has an end.
      throw Asn1SchemaException(
          'Object sets that include other object sets, more than $_maxSetNesting levels: ${set.name ?? 'a set'} never ends.',
          set.module.name,
          set.line,
          set.column);
    }
    visiting.add(set);
    final List<Asn1Object> objects = [];
    final seen = <Asn1Object>{};
    for (final element in set._elements) {
      for (final item in _evaluate(element, set, done, visiting)) {
        if (item.objectClass != set.objectClass) {
          throw Asn1SchemaException(
              '${item.name ?? 'An object'} is of class ${item.objectClass.name}, not ${set.objectClass.name}.',
              set.module.name,
              element.line,
              element.column);
        }
        if (!seen.contains(item)) {
          seen.add(item);
          objects.add(item);
        }
      }
    }
    // A set can include another, which includes another: each one lists all its objects, and a
    // chain of them takes a memory that grows with the square of its length.
    _objectsInSets += objects.length;
    if (_objectsInSets > _maxObjectsInSets) {
      throw Asn1SchemaException('The object sets hold more than $_maxObjectsInSets objects in all.',
          set.module.name, set.line, set.column);
    }
    set.objects = objects;
    visiting.remove(set);
    done.add(set);
    return objects;
  }

  /// The objects of an element of a set: an object, the objects of a set, or those of the elements
  /// it is made of, joined (UNION), in common (INTERSECTION), taken away (EXCEPT).
  List<Asn1Object> _evaluate(_ObjectSetElement element, Asn1ObjectSet set, Set<Asn1ObjectSet> done,
      Set<Asn1ObjectSet> visiting) {
    var result = _evaluateBeforeExcept(element, set, done, visiting);
    if (element.except != null) {
      final without = _SameObjects(_uniqueValues, _evaluate(element.except!, set, done, visiting));
      result = result.where((o) => !without.contains(o)).toList();
    }
    return result;
  }

  /// The objects of an element of a set, before those of its EXCEPT are taken away.
  List<Asn1Object> _evaluateBeforeExcept(_ObjectSetElement element, Asn1ObjectSet set,
      Set<Asn1ObjectSet> done, Set<Asn1ObjectSet> visiting) {
    if (element.allOfClass) {
      return _evaluateAllOfClass(set);
    }
    if (element.union != null) {
      return _evaluateUnion(element.union!, set, done, visiting);
    }
    if (element.intersection != null) {
      return _evaluateIntersection(element.intersection!, set, done, visiting);
    }
    if (element.object != null) {
      return [element.object!];
    }
    if (element.objectSet != null) {
      final result = [..._flatten(element.objectSet!, done, visiting)];
      set.isExtensible = set.isExtensible || element.objectSet!.isExtensible;
      return result;
    }
    return _evaluateReference(element, set, done, visiting);
  }

  /// Adds an object to a list, unless one that is the same is there already.
  static void _addOnce(List<Asn1Object> result, _SameObjects seen, Asn1Object item) {
    if (!seen.contains(item)) {
      result.add(item);
      seen.add(item);
    }
  }

  /// ALL: the objects of the class of the set that have a name in the modules given.
  List<Asn1Object> _evaluateAllOfClass(Asn1ObjectSet set) {
    final List<Asn1Object> result = [];
    final seen = _SameObjects(_uniqueValues);
    // Others can be met too: the set is open, like one with "...".
    for (final item in _allObjects) {
      if (item.name != null && item.objectClass == set.objectClass) _addOnce(result, seen, item);
    }
    set.isExtensible = true;
    return result;
  }

  /// UNION: the objects of each part, each one once.
  List<Asn1Object> _evaluateUnion(List<_ObjectSetElement> parts, Asn1ObjectSet set,
      Set<Asn1ObjectSet> done, Set<Asn1ObjectSet> visiting) {
    final List<Asn1Object> result = [];
    final seen = _SameObjects(_uniqueValues);
    for (final part in parts) {
      for (final item in _evaluate(part, set, done, visiting)) {
        _addOnce(result, seen, item);
      }
    }
    return result;
  }

  /// INTERSECTION: the objects of the first part that are in all the others.
  List<Asn1Object> _evaluateIntersection(List<_ObjectSetElement> parts, Asn1ObjectSet set,
      Set<Asn1ObjectSet> done, Set<Asn1ObjectSet> visiting) {
    var result = _evaluate(parts[0], set, done, visiting);
    for (final part in parts.sublist(1)) {
      final other = _SameObjects(_uniqueValues, _evaluate(part, set, done, visiting));
      result = result.where(other.contains).toList();
    }
    return result;
  }

  /// The name of a set as written at the end of a diagnostic; nothing for a set without a name.
  static String _nameAtEnd(Asn1ObjectSet set) => set.name != null ? ' ${set.name!}' : '';

  /// An element written as a name: the object, the objects of the set, or nothing with a diagnostic.
  List<Asn1Object> _evaluateReference(_ObjectSetElement element, Asn1ObjectSet set,
      Set<Asn1ObjectSet> done, Set<Asn1ObjectSet> visiting) {
    final named = element._argumentsStart < 0
        ? _findNamed(element._reference!, set.module, (m) => m.objects)
        : null;
    if (named != null) {
      return _evaluateNamed(named, element, set, done, visiting);
    }
    final inner = element._argumentsStart < 0
        ? _findNamed(element._reference!, set.module, (m) => m.objectSets)
        : null;
    if (inner != null) {
      final result = [..._flatten(inner, done, visiting)];
      set.isExtensible =
          set.isExtensible || inner.isExtensible; // objects not listed can be met in it too
      return result;
    }
    // Not defined, skipped, or of a module that was not given.
    _diagnostics.add(Asn1Diagnostic._(
        '${element._reference}${element._argumentsStart >= 0 ? '{...}' : ''} is not available: '
        'left out of the object set${_nameAtEnd(set)}.',
        set.module.name,
        element.line,
        element.column));
    return [];
  }

  /// An element written as the name of an object: the object, or what it gives for a field.
  List<Asn1Object> _evaluateNamed(Asn1Object named, _ObjectSetElement element, Asn1ObjectSet set,
      Set<Asn1ObjectSet> done, Set<Asn1ObjectSet> visiting) {
    if (element.field == null) {
      return [named];
    }
    final List<Asn1Object> result = [];
    final fieldKind = named.objectClass.getField(element.field!)?.kind;
    if (fieldKind != Asn1FieldKind.object && fieldKind != Asn1FieldKind.objectSet) {
      _diagnostics.add(Asn1Diagnostic._(
          '${element._reference}.&${element.field} is not an object or an object set: left out of the object set${_nameAtEnd(set)}.',
          set.module.name,
          element.line,
          element.column));
      return result;
    }
    final given = named.get(element.field!);
    if (given != null) {
      // object.&field: the object, or the objects of the set, given for the field.
      if (given.object != null) result.add(given.object!);
      if (given.objectSet != null) result.addAll(_flatten(given.objectSet!, done, visiting));
    }
    return result;
  }

  /// X.681 9.9, 9.11: a field followed by the name of a class is an object field (lower case) or an
  /// object set field (upper case).
  void _classifyField(Asn1ClassField field, Asn1Module module) {
    final reference = field.type;
    if (reference == null || reference.kind != Asn1TypeKind.reference || reference.tag != null) {
      return;
    }
    final name = reference.referenceName!;
    final found = _findClass(name, reference.referenceModule, module);
    if (found == null) {
      return;
    }
    field.kind =
        field.kind == Asn1FieldKind.valueSet ? Asn1FieldKind.objectSet : Asn1FieldKind.object;
    field.className = name;
    field.objectClass = found;
    field.type = null;
  }

  /// Visits a type and the types inside it (not through references), once per pass.
  void _walk(Asn1Type root, void Function(Asn1Type type) action) {
    final stack = [root];
    final seen = <Asn1Type>{};
    while (stack.isNotEmpty) {
      final t = stack.removeLast();
      if (seen.contains(t)) continue;
      seen.add(t);
      action(t);
      for (final c in t._parsedComponents) {
        stack.add(c.type);
      }
      for (final c in t.components) {
        stack.add(c.type);
      }
      if (t.elementType != null) stack.add(t.elementType!);
      if (t.contained != null) stack.add(t.contained!);
      if (t.kind == Asn1TypeKind.reference && t.target != null && t.target!.name == null) {
        stack.add(t.target!);
      }
    }
  }

  // --- 1. References ---

  void _linkReference(Asn1Type type) {
    if (type.kind != Asn1TypeKind.reference || type.target != null) {
      return;
    }
    if (type._selection != null) {
      type.target = _selected(type);
      return;
    }
    type.target = _lookup(type);
  }

  /// identifier < Type (X.680 30): the type of that alternative of the CHOICE, with its tag. An
  /// open type if the CHOICE can't be resolved.
  Asn1Type _selected(Asn1Type type) {
    _walk(type._selectionOf!, (t) => _linkReference(t));
    var choice = type._selectionOf;
    for (var guard = 0;
        choice != null && choice.kind == Asn1TypeKind.reference && guard < 1000;
        guard++) {
      choice = choice.target;
    }
    if (choice == null ||
        choice.kind == Asn1TypeKind.openType ||
        choice.kind == Asn1TypeKind.reference) {
      return _unsupported(type.referenceName!, type); // of a module not given: reported there
    }
    if (choice.kind != Asn1TypeKind.choice) {
      throw _error(
          '${type._selectionOf} is not a CHOICE: ${type.referenceName} selects nothing.', type);
    }
    final alternative = choice._parsedComponents.find((c) => c.name == type._selection);
    if (alternative == null) {
      throw _error('${type._selection} is not an alternative of ${type._selectionOf}.', type);
    }
    return alternative.type;
  }

  Asn1Type? _lookup(Asn1Type reference) {
    final module = reference.module;
    final name = reference.referenceName!;
    if (reference.referenceModule != null) {
      return _lookupInModule(reference, name);
    }
    final local = module.types[name];
    if (local != null) {
      return local;
    }
    if (module._unsupportedNames.contains(name)) {
      return _unsupported(name, reference);
    }
    final from = module.imports[name];
    if (from != null) {
      return _lookupImported(reference, name, from);
    }
    if (_isBuiltinClass(name)) {
      return _unsupported(
          name, reference); // built-in information object classes (X.681 annex A, B)
    }
    final found = _builtin(name, reference);
    if (found == null) {
      throw _error('Type $name is not defined.', reference);
    }
    return found;
  }

  /// The type of a reference written as Module.Name; null, with a warning, if the module is not given.
  Asn1Type? _lookupInModule(Asn1Type reference, String name) {
    final other = _schema.getModule(reference.referenceModule!);
    if (other == null) {
      _warn(
          'Module ${reference.referenceModule} is not given: ${reference.referenceModule}.$name can\'t be resolved.',
          reference);
      return null;
    }
    final t = other.types[name];
    if (t == null) {
      throw _error('Type $name is not defined in module ${other.name}.', reference);
    }
    return t;
  }

  /// The type of a reference to an imported name; null if the module it comes from is not given.
  Asn1Type? _lookupImported(Asn1Type reference, String name, String from) {
    final other = _schema.getModule(from);
    if (other == null) {
      return null; // reported once per module
    }
    final imported = other.types[name];
    if (imported != null) {
      return imported;
    }
    if (other._unsupportedNames.contains(name) || _isBuiltinClass(name)) {
      return _unsupported(name, reference);
    }
    final builtinImported = _builtin(name, reference);
    if (builtinImported == null) {
      throw _error('Type $name is imported from $from, but $from doesn\'t define it.', reference);
    }
    return builtinImported;
  }

  /// Useful and character string types written as type references (X.680 41, 45, 46, 47).
  Asn1Type? _builtin(String name, Asn1Type at) {
    final universal = _builtinTypes[name];
    if (universal == null) {
      return null;
    }
    final type = Asn1Type._(
        _timeTypes.contains(universal) ? Asn1TypeKind.time : Asn1TypeKind.characterString,
        at.module,
        at.line,
        at.column);
    type.universalType = universal;
    type.name = name;
    return type;
  }

  // --- 2. COMPONENTS OF, automatic tagging ---

  void _expand(Asn1Type type) {
    if (type.kind != Asn1TypeKind.sequence &&
        type.kind != Asn1TypeKind.set &&
        type.kind != Asn1TypeKind.choice) {
      return;
    }
    if (_expanded.contains(type)) {
      return;
    }
    if (_expanding.contains(type)) {
      throw _error('COMPONENTS OF refers back to the type itself.', type);
    }
    _expanding.add(type);
    final List<Asn1Component> components = [];
    for (final c in type._parsedComponents) {
      if (c._componentsOf == null) {
        components.add(c);
      } else {
        _includeComponentsOf(type, c, components);
      }
    }
    if (components.length > _maxComponents &&
        type._parsedComponents.any((c) => c._componentsOf != null)) {
      throw _error(
          "A type with COMPONENTS OF can't have more than $_maxComponents components.", type);
    }
    _tagAutomatically(type, components);
    // COMPONENTS OF can bring in a second component without a name: it is named as one written here.
    _nameUnnamed(components);
    type.components = components;
    // The types written inside the components, while this one is still being expanded: one that
    // includes the components of this type would hold itself, and be expanded without end.
    for (final c in components) {
      _expandInside(c.type);
    }
    _expanding.remove(type);
    _expanded.add(type);
  }

  /// COMPONENTS OF: adds copies of the root components of the type it names.
  void _includeComponentsOf(Asn1Type type, Asn1Component c, List<Asn1Component> components) {
    final of = c._componentsOf!.resolve();
    if (of == null) {
      _warn(
          "COMPONENTS OF a type that can't be resolved: no components included.", c._componentsOf!);
      return;
    }
    if (of.kind != type.kind) {
      final kind = type.kind.label;
      throw _error('COMPONENTS OF in a $kind must refer to a $kind.', c._componentsOf!);
    }
    if (++_expandDepth > _Parser._maxNesting) {
      throw _error(
          'COMPONENTS OF nested more than ${_Parser._maxNesting} levels.', c._componentsOf!);
    }
    _expand(of);
    _expandDepth--;
    // X.690 25.5: only the root components are included, as copies (they may be re-tagged).
    for (final included in of.components) {
      if (!included.isExtensionAddition) {
        // A type can include another twice over, which includes another twice over: the
        // components double at every level.
        if (components.length >= _maxComponents) {
          throw _error(
              "A type with COMPONENTS OF can't have more than $_maxComponents components.", type);
        }
        components.add(included._withType(included.type._clone(), c.isExtensionAddition));
      }
    }
  }

  /// AUTOMATIC TAGS: tags the components [0], [1]... unless one written in the type has a tag.
  void _tagAutomatically(Asn1Type type, List<Asn1Component> components) {
    // X.680 25.3: AUTOMATIC TAGS tags the components [0], [1]... if none of the root components
    // written in this type has a tag.
    if (type.module.tagDefault != Asn1TagDefault.automatic ||
        type._parsedComponents
            .any((c) => c._componentsOf == null && !c.isExtensionAddition && c.type.tag != null)) {
      return;
    }
    var number = 0;
    final ordered = [
      ...components.where((c) => !c.isExtensionAddition),
      ...components.where((c) => c.isExtensionAddition)
    ];
    for (final c in ordered) {
      final tagged = c.type.tag != null ? c.type._clone() : c.type;
      if (tagged != c.type) c.type = tagged;
      tagged.tag = Tag.context(number++);
      tagged._writtenTagMode = null;
      tagged.tagMode = null;
    }
  }

  /// Expands the SEQUENCE, SET or CHOICE written inside a type: the type itself, or what its
  /// elements or its contents are. Not through references.
  void _expandInside(Asn1Type? inside) {
    var type = inside;
    while (type != null && type.kind != Asn1TypeKind.reference) {
      if (type.kind == Asn1TypeKind.sequence ||
          type.kind == Asn1TypeKind.set ||
          type.kind == Asn1TypeKind.choice) {
        _expand(type);
        return;
      }
      type = type.elementType ?? type.contained;
    }
  }

  /// Reads the DEFAULT values that are read as data is (those of the structured types), as
  /// decoding does the first time one is needed: one that holds its own component, absent, is
  /// found now.
  void _checkDefaultNesting(Asn1Type type) {
    for (final c in type.components) {
      if (c.defaultValue != null && _isStructuredDefault(c.type.resolve())) {
        _readDefault(c, _schema);
      }
    }
  }

  // --- 3. Tag modes, named numbers ---

  void _finish(Asn1Type type) {
    if (type.tag != null && type.tagMode == null) {
      _setTagMode(type);
    }
    if (type.module.extensibilityImplied &&
        (type.kind == Asn1TypeKind.sequence ||
            type.kind == Asn1TypeKind.set ||
            type.kind == Asn1TypeKind.choice ||
            type.kind == Asn1TypeKind.enumerated)) {
      type.isExtensible = true;
    }
    if (type.namedNumbers.isNotEmpty) {
      _resolveNamedNumbers(type);
      if (type.kind == Asn1TypeKind.bitString) {
        _checkNamedBitNumbers(type);
      }
    }
  }

  /// The mode of the tag of a type: the one written, or the one of its module.
  void _setTagMode(Asn1Type type) {
    final choiceLike = _isUntaggedChoiceLike(type);
    if (type._writtenTagMode == Asn1TagMode.implicit && choiceLike) {
      _warn(
          "IMPLICIT can't be used on an untagged CHOICE, ANY or open type (X.680 31.2.9): taken as EXPLICIT.",
          type);
      type.tagMode = Asn1TagMode.explicit;
    } else if (type._writtenTagMode != null) {
      type.tagMode = type._writtenTagMode;
    } else {
      // X.680 31.2.7: in IMPLICIT and AUTOMATIC modules, tags are implicit unless the tagged
      // type is an untagged CHOICE, ANY or open type.
      type.tagMode = type.module.tagDefault == Asn1TagDefault.explicit || choiceLike
          ? Asn1TagMode.explicit
          : Asn1TagMode.implicit;
    }
  }

  /// Throws if a named bit of a BIT STRING has a number no string can have.
  void _checkNamedBitNumbers(Asn1Type type) {
    // The number of a bit is its place in the string: a value with the bit set has all the
    // octets before it.
    for (final bit in type.namedNumbers) {
      if (bit.number < BigInt.zero || bit.number > _maxNamedBit) {
        throw _error(
            '${bit.name}: the number of a named bit must be from 0 to $_maxNamedBit.', type);
      }
    }
  }

  final _checkedChoices = <Asn1Type>{};

  void _checkChoiceNesting(Asn1Type type) {
    if (type.kind == Asn1TypeKind.choice) {
      _checkChoice(type, {}, type);
    }
  }

  /// Follows the alternatives that are untagged CHOICEs (directly or through references).
  void _checkChoice(Asn1Type choice, Set<Asn1Type> path, Asn1Type root) {
    if (_checkedChoices.contains(choice)) return;
    if (path.contains(choice)) {
      throw _error("A CHOICE can't be an alternative of itself without a tag.", root);
    }
    path.add(choice);
    if (path.length > _maxChoiceNesting) {
      throw _error('Untagged CHOICEs nested more than $_maxChoiceNesting levels.', root);
    }
    for (final alternative in choice.components) {
      Asn1Type? t = alternative.type;
      for (var guard = 0; t != null && t.tag == null && guard < 1000; guard++) {
        if (t.kind == Asn1TypeKind.choice) {
          _checkChoice(t, path, root);
          break;
        }
        t = t.kind == Asn1TypeKind.reference ? t.target : null;
      }
    }
    path.remove(choice);
    _checkedChoices.add(choice);
  }

  void _resolveNamedNumbers(Asn1Type type) {
    final used = <BigInt>{};
    for (final n in type.namedNumbers) {
      if (n.value == null) continue;
      final number = _writtenNumberOf(n, type);
      n.number = number;
      used.add(number);
    }
    _numberTheOthers(type, used);
  }

  /// The number written for a named number; 0, with a warning, if it comes from a module not given.
  BigInt _writtenNumberOf(Asn1NamedNumber n, Asn1Type type) {
    BigInt? number;
    try {
      number = _integerValue(n.value!, type.module, {});
    } catch (ex) {
      if (ex is! _MissingModuleValue) rethrow;
      number = null;
    }
    if (number == null &&
        n.value!.kind == Asn1ValueKind.identifier &&
        _fromMissingModule(n.value!.text, type.module)) {
      _warn('${n.name}: ${n.value} comes from a module that is not given: numbered 0.', type);
      number = BigInt.zero;
    }
    if (number == null) {
      throw _error('${n.name}: ${n.value} is not an INTEGER value.', type);
    }
    return number;
  }

  /// X.680 20.3: ENUMERATED items without a number get the lowest numbers not used.
  void _numberTheOthers(Asn1Type type, Set<BigInt> used) {
    var next = BigInt.zero;
    var maxRoot = _largestOf(used);
    for (final n in type.namedNumbers) {
      if (n.value != null) continue;
      if (n.isExtensionAddition && maxRoot + BigInt.one > next) {
        next = maxRoot + BigInt.one;
      }
      while (used.contains(next)) {
        next += BigInt.one;
      }
      n.number = next;
      used.add(next);
      if (!n.isExtensionAddition && next > maxRoot) maxRoot = next;
    }
  }

  /// The largest of the numbers; -1 if there are none (or all are lower).
  static BigInt _largestOf(Set<BigInt> numbers) {
    var largest = -BigInt.one;
    for (final u in numbers) {
      if (u > largest) largest = u;
    }
    return largest;
  }

  // --- 4. Values ---

  final _resolved = <Asn1ValueAssignment>{};

  void _resolveValueAssignment(Asn1ValueAssignment assignment, Set<Asn1ValueAssignment> visiting) {
    if (_resolved.contains(assignment)) {
      return;
    }
    if (visiting.contains(assignment)) {
      throw _errorAt(
          'Value ${assignment.name} refers back to itself.', assignment.value, assignment.module);
    }
    visiting.add(assignment);
    if (visiting.length > _maxValueNesting) {
      visiting.remove(assignment);
      throw _errorAt(
          'Values that refer to other values, more than $_maxValueNesting levels: ${assignment.name} never ends.',
          assignment.value,
          assignment.module);
    }
    try {
      final type = assignment.type.resolve();
      final value = assignment.value;
      if (type?.kind == Asn1TypeKind.objectIdentifier || type?.kind == Asn1TypeKind.relativeOid) {
        value.objectIdentifier ??=
            _oid(value, assignment.module, visiting, type!.kind == Asn1TypeKind.relativeOid);
      } else if (type?.kind == Asn1TypeKind.integer || type?.kind == Asn1TypeKind.enumerated) {
        value.number ??= _integerValue(value, assignment.module, visiting, type);
      }
    } catch (ex) {
      if (ex is! _MissingModuleValue) rethrow;
      // Reported by the missing module diagnostic: objectIdentifier and number stay null.
    } finally {
      visiting.remove(assignment);
      _resolved.add(assignment);
    }
  }

  /// True if the name is imported from a module that was not given (or is Module.value of one).
  bool _fromMissingModule(String name, Asn1Module module) {
    final dot = name.indexOf('.');
    if (dot > 0) {
      return _schema.getModule(name.substring(0, dot)) == null;
    }
    final from = module.imports[name];
    return !module.values.containsKey(name) && from != null && _schema.getModule(from) == null;
  }

  Asn1ValueAssignment _findValueOrThrow(Asn1Value at, String name, Asn1Module module) {
    final found = _findValue(name, module);
    if (found != null) return found;
    if (_fromMissingModule(name, module)) throw _MissingModuleValue();
    throw _errorAt('Value $name is not defined.', at, module);
  }

  void _resolveDefaults(Asn1Type type) {
    for (final c in type.components) {
      final value = c.defaultValue;
      if (value == null || value.number != null) continue;
      final t = c.type.resolve();
      if (t?.kind == Asn1TypeKind.integer || t?.kind == Asn1TypeKind.enumerated) {
        value.number = _integerValue(value, type.module, {}, t);
      } else if (t?.kind == Asn1TypeKind.objectIdentifier &&
          (value.kind == Asn1ValueKind.braces || value.kind == Asn1ValueKind.identifier)) {
        value.objectIdentifier = _tryOid(value, type.module, true);
      } else if (_isStructuredDefault(t)) {
        _linkReferences(value, type.module, 0);
      }
    }
  }

  /// The names in a DEFAULT value that are value assignments: what they refer to is kept with them.
  void _linkReferences(Asn1Value value, Asn1Module module, int depth) {
    if (depth > _maxValueNesting) return;
    if (value.kind == Asn1ValueKind.identifier) {
      final assignment = value._referenced == null && value._argumentsStart < 0
          ? _findValue(value.text, module)
          : null;
      if (assignment != null) {
        _resolveValueAssignment(assignment, {});
        value._referenced = assignment;
        _linkReferences(assignment.value, assignment.module, depth + 1);
      }
      return;
    }
    for (final inner in value.elements) {
      _linkReferences(inner, module, depth + 1);
    }
  }

  /// INTEGER value: a number, a named number of the type, or a reference to an INTEGER value.
  BigInt? _integerValue(Asn1Value value, Asn1Module module, Set<Asn1ValueAssignment> visiting,
      [Asn1Type? type]) {
    if (value.number != null) return value.number;
    if (value.kind != Asn1ValueKind.identifier) return null;
    final named = type?.namedNumbers.find((n) => n.name == value.text);
    if (named != null) {
      return named.value != null ? _integerValue(named.value!, module, visiting) : named.number;
    }
    final assignment = _referencedValue(value, module);
    if (assignment == null) return null;
    _resolveValueAssignment(assignment, visiting);
    return assignment.value.number;
  }

  Asn1ValueAssignment? _findValue(String name, Asn1Module module) {
    return _findNamed(name, module, (m) => m.values);
  }

  String? _tryOid(Asn1Value value, Asn1Module module, bool allowReferences) {
    try {
      return _oid(value, module, allowReferences ? <Asn1ValueAssignment>{} : null, false);
    } catch (ex) {
      if (ex is Asn1SchemaException || ex is _MissingModuleValue) {
        return null;
      }
      rethrow;
    }
  }

  /// The OBJECT IDENTIFIER a value assignment was resolved to; throws if it has none.
  String _oidOf(Asn1ValueAssignment target, String name, Asn1Value at, Asn1Module module) {
    final found = target.value.objectIdentifier;
    if (found != null) {
      return found;
    }
    if (_fromUnresolved(target)) {
      throw _MissingModuleValue();
    }
    throw _errorAt('$name is not an OBJECT IDENTIFIER value.', at, module);
  }

  /// OBJECT IDENTIFIER value { ... } (X.680 32.3): numbers, name(number), well-known names, a
  /// reference to another OBJECT IDENTIFIER as first component.
  String _oid(
      Asn1Value value, Asn1Module module, Set<Asn1ValueAssignment>? visiting, bool relative) {
    if (value.kind == Asn1ValueKind.identifier && visiting != null) {
      return _oidOfReference(value, module, visiting);
    }
    if (value.kind != Asn1ValueKind.braces) {
      throw _errorAt('Expected an OBJECT IDENTIFIER value, found $value.', value, module);
    }
    final List<BigInt> arcs = [];
    for (var i = 0; i < value.elements.length; i++) {
      i = _addOidComponent(value, i, arcs, module, visiting, relative);
    }
    if (arcs.isEmpty || !relative && arcs.length < 2) {
      throw _errorAt('An OBJECT IDENTIFIER needs at least two components.', value, module);
    }
    // A value can start with another, which starts with another: each one is written whole, and
    // a chain of them takes a memory that grows with the square of its length.
    if (arcs.length > _maxOidComponents) {
      throw _errorAt(
          'An OBJECT IDENTIFIER value of more than $_maxOidComponents components is not supported.',
          value,
          module);
    }
    // What no encoding can hold.
    if (arcs.any((a) => a > _maxOidComponent)) {
      throw _errorAt(
          '${relative ? 'RELATIVE-OID' : 'OBJECT IDENTIFIER'} arc too large (maximum 64 octets).',
          value,
          module);
    }
    return arcs.join('.');
  }

  /// oid-value ::= other-oid-value: the OBJECT IDENTIFIER of the value the name stands for.
  String _oidOfReference(Asn1Value value, Asn1Module module, Set<Asn1ValueAssignment> visiting) {
    Asn1ValueAssignment? target;
    if (value._argumentsStart >= 0) {
      target = _valueInstance(value, module);
      if (target == null) {
        throw _errorAt('Parameterized value ${value.text}{...} is not defined.', value, module);
      }
    } else {
      target = _findValueOrThrow(value, value.text, module);
    }
    _resolveValueAssignment(target, visiting);
    return _oidOf(target, value.text, value, module);
  }

  /// Adds the arcs of the component at an index of an OBJECT IDENTIFIER value; the index of the
  /// last element read, which is the next one when it holds the arguments of the component.
  int _addOidComponent(Asn1Value value, int i, List<BigInt> arcs, Asn1Module module,
      Set<Asn1ValueAssignment>? visiting, bool relative) {
    final e = value.elements[i];
    if (e.kind == Asn1ValueKind.integer && e.number != null && e.number! >= BigInt.zero) {
      arcs.add(e.number!);
      return i;
    }
    if (e.kind != Asn1ValueKind.identifier) {
      throw _errorAt('Invalid OBJECT IDENTIFIER component $e.', e, module);
    }
    if (e._writtenNumber != null) {
      arcs.add(e._writtenNumber!);
      return i;
    }
    // name{...}: a parameterized value with what is given for its parameters, written here
    // (the braces are the next element) or given for a parameter. First, it can be an OBJECT
    // IDENTIFIER the others follow; anywhere, an INTEGER.
    final given = i + 1 < value.elements.length ? value.elements[i + 1] : null;
    final use = _parameterizedUseOf(e, given, module);
    final last = use != null && !identical(use, e) ? i + 1 : i;
    if (use != null && visiting != null) {
      _addInstanceArcs(use, e, arcs, module, visiting);
    } else {
      _addNamedArcs(e, i == 0, arcs, module, visiting, relative);
    }
    return last;
  }

  /// The use of a parameterized value an OBJECT IDENTIFIER component is, with the arguments it has
  /// or those in the braces that follow; null if it is not one.
  Asn1Value? _parameterizedUseOf(Asn1Value e, Asn1Value? given, Asn1Module module) {
    if (e._argumentsStart >= 0) {
      return e;
    }
    if (given == null ||
        given.kind != Asn1ValueKind.braces ||
        given._bracesStart < 0 ||
        _findNamed(e.text, module, (m) => m._parameterizedValues) == null) {
      return null;
    }
    final use = Asn1Value._(Asn1ValueKind.identifier, e.text, e.line, e.column);
    use._argumentsStart = given._bracesStart;
    use._environment = given._environment;
    return use;
  }

  /// Adds the arcs of a parameterized value: an OBJECT IDENTIFIER the others follow, or an INTEGER.
  void _addInstanceArcs(Asn1Value use, Asn1Value e, List<BigInt> arcs, Asn1Module module,
      Set<Asn1ValueAssignment> visiting) {
    final instance = _valueInstance(use, module);
    if (instance == null) {
      throw _errorAt('Parameterized value ${e.text}{...} is not defined.', e, module);
    }
    _resolveValueAssignment(instance, visiting);
    final start = instance.value.objectIdentifier;
    final one = instance.value.number;
    if (arcs.isEmpty && start != null) {
      arcs.addAll(start.split('.').map(BigInt.parse));
    } else if (one != null && one >= BigInt.zero) {
      arcs.add(one);
    } else {
      throw _errorAt('${e.text}{...} is not an INTEGER value.', e, module);
    }
  }

  /// Adds the arcs of a component written as a name: name(value), a well-known name, a value.
  void _addNamedArcs(Asn1Value e, bool first, List<BigInt> arcs, Asn1Module module,
      Set<Asn1ValueAssignment>? visiting, bool relative) {
    if (e.elements.length == 1) {
      // name(valuereference)
      final number = _integerValue(e.elements[0], module, visiting ?? <Asn1ValueAssignment>{});
      if (number == null) {
        throw _errorAt('${e.elements[0]} is not an INTEGER value.', e, module);
      }
      arcs.add(number);
      return;
    }
    final wellKnown = _wellKnownArc(e.text, arcs, relative);
    if (wellKnown != null) {
      arcs.add(BigInt.from(wellKnown));
      return;
    }
    if (first && visiting != null) {
      if (_findValue(e.text, module) == null && _fromMissingModule(e.text, module)) {
        throw _MissingModuleValue();
      }
      final target = _findValueOrThrow(e, e.text, module);
      _resolveValueAssignment(target, visiting);
      arcs.addAll(_oidOf(target, e.text, e, module).split('.').map(BigInt.parse));
      return;
    }
    final number = visiting != null ? _numberOfValue(e.text, module, visiting) : null;
    if (number != null) {
      arcs.add(number);
      return;
    }
    if (_fromMissingModule(e.text, module)) {
      throw _MissingModuleValue();
    }
    throw _errorAt('Unknown OBJECT IDENTIFIER component ${e.text}.', e, module);
  }

  /// The number a well-known name stands for as the first or the second arc; null if it is not one.
  static int? _wellKnownArc(String name, List<BigInt> arcs, bool relative) {
    if (relative) {
      return null;
    }
    if (arcs.isEmpty) {
      return _wellKnownRoot(name);
    }
    return arcs.length == 1 ? _wellKnownSecond(arcs[0], name) : null;
  }

  /// The number of the value assignment with a name, resolved; null if there is none.
  BigInt? _numberOfValue(String name, Asn1Module module, Set<Asn1ValueAssignment> visiting) {
    final found = _findValue(name, module);
    if (found == null) {
      return null;
    }
    _resolveValueAssignment(found, visiting);
    return found.value.number;
  }

  void _warn(String message, Asn1Type at) {
    _diagnostics.add(Asn1Diagnostic._(message, at.module.name, at.line, at.column));
  }

  Asn1SchemaException _error(String message, Asn1Type at) {
    return Asn1SchemaException(message, at.module.name, at.line, at.column);
  }

  Asn1SchemaException _errorAt(String message, Asn1Value at, Asn1Module module) {
    return Asn1SchemaException(message, module.name, at.line, at.column);
  }
}

/// A value depends on a module that was not given: it stays unresolved (null).
class _MissingModuleValue extends Error {}

final _maxChoiceNesting = 100;

// A value that refers to a value that refers to a value: how far it is followed. A parameterized
// value can refer to itself with other arguments, and never end.
final _maxValueNesting = 100;

const _builtinTypes = <String, UniversalTypes>{
  'UTF8String': UniversalTypes.utf8String,
  'NumericString': UniversalTypes.numericString,
  'PrintableString': UniversalTypes.printableString,
  'TeletexString': UniversalTypes.t61String,
  'T61String': UniversalTypes.t61String,
  'VideotexString': UniversalTypes.videotexString,
  'IA5String': UniversalTypes.ia5String,
  'GraphicString': UniversalTypes.graphicString,
  'VisibleString': UniversalTypes.visibleString,
  'ISO646String': UniversalTypes.visibleString,
  'GeneralString': UniversalTypes.generalString,
  'UniversalString': UniversalTypes.universalString,
  'BMPString': UniversalTypes.bmpString,
  'ObjectDescriptor': UniversalTypes.objectDescriptor,
  'UTCTime': UniversalTypes.utcTime,
  'GeneralizedTime': UniversalTypes.generalizedTime,
  'DATE': UniversalTypes.date,
  'TIME-OF-DAY': UniversalTypes.timeOfDay,
  'DATE-TIME': UniversalTypes.dateTime,
  'DURATION': UniversalTypes.duration,
  'TIME': UniversalTypes.time,
};

const _timeTypes = <UniversalTypes>{
  UniversalTypes.utcTime,
  UniversalTypes.generalizedTime,
  UniversalTypes.date,
  UniversalTypes.timeOfDay,
  UniversalTypes.dateTime,
  UniversalTypes.duration,
  UniversalTypes.time,
};

/// The types written in the fields of the classes of a module.
List<Asn1Type> _classTypes(Asn1Module module) {
  final List<Asn1Type> types = [];
  for (final objectClass in module.classes.values) {
    for (final field in objectClass.fields) {
      if (field.type != null) types.add(field.type!);
      if (field.defaultType != null) types.add(field.defaultType!);
    }
  }
  return types;
}

/// A reference to something skipped (information object class, object set, parameterized assignment,
/// MACRO): an open type.
Asn1Type _unsupported(String name, Asn1Type at) {
  final type = Asn1Type._(Asn1TypeKind.openType, at.module, at.line, at.column);
  type.name = name;
  return type;
}

/// The type, without its own tag, is an untagged CHOICE, ANY or open type.
bool _isUntaggedChoiceLike(Asn1Type type) {
  bool choiceLike(Asn1TypeKind kind) =>
      kind == Asn1TypeKind.choice || kind == Asn1TypeKind.any || kind == Asn1TypeKind.openType;
  if (choiceLike(type.kind)) {
    return true;
  }
  var t = type.kind == Asn1TypeKind.reference ? type.target : null;
  for (var guard = 0; t != null && guard < 1000; guard++) {
    if (t.tag != null) return false;
    if (t.kind != Asn1TypeKind.reference) return choiceLike(t.kind);
    t = t.target;
  }
  return false;
}

/// A resolved value assignment whose value stayed null because of a missing module.
bool _fromUnresolved(Asn1ValueAssignment assignment) {
  final kind = assignment.type.resolve()?.kind;
  return assignment.value.objectIdentifier == null &&
      assignment.value.number == null &&
      (kind == null || kind == Asn1TypeKind.objectIdentifier || kind == Asn1TypeKind.relativeOid);
}

/// The names of what is given for the parameters. A class is left out when other parameters follow
/// (the set it governs says more), and is the only name when one of them has none (a set written in
/// place). Null if something has no name, and no class is given.
List<String>? _argumentNames(List<_Argument> given) {
  final List<String> names = [];
  final className = given.find((a) => a.objectClass != null)?.objectClass!.name;
  for (final argument in given) {
    if (argument.objectClass != null && given.length > 1) continue;
    final name = argument.objectClass?.name ?? _argumentNameOf(argument);
    if (name == null ||
        name.isEmpty ||
        name.split('').any((c) => !(_isLetterOrDigit(c) || c == '-' || c == ' '))) {
      return className != null ? [className] : null;
    }
    names.add(name);
  }
  return names;
}

/// The name of a type, a value, an object or an object set given for a parameter; null if none.
String? _argumentNameOf(_Argument argument) {
  if (argument.type != null) {
    return _typeArgumentName(argument.type!);
  }
  if (argument.value != null) {
    return argument.value!.kind == Asn1ValueKind.identifier ||
            argument.value!.kind == Asn1ValueKind.integer
        ? argument.text
        : null;
  }
  return argument.object?.name ?? argument.objectSet?.name;
}

/// The name of a type given for a parameter: a reference, or a type written with its name alone.
String? _typeArgumentName(Asn1Type type) {
  if (type.kind == Asn1TypeKind.reference) {
    return type._argumentsStart < 0 && type.tag == null ? type.referenceName : null;
  }
  return type.tag == null &&
          type._parsedComponents.isEmpty &&
          type.elementType == null &&
          type.namedNumbers.isEmpty
      ? type.toString()
      : null;
}

/// X.660 A.2 names of the root arcs.
int? _wellKnownRoot(String name) {
  switch (name) {
    case 'itu-t':
    case 'ccitt':
    case 'itu-r':
      return 0;
    case 'iso':
      return 1;
    case 'joint-iso-itu-t':
    case 'joint-iso-ccitt':
      return 2;
    default:
      return null;
  }
}

/// X.660 A.3 and A.4 names of the arcs under itu-t and iso.
int? _wellKnownSecond(BigInt root, String name) {
  final names = root == BigInt.zero
      ? [
          'recommendation',
          'question',
          'administration',
          'network-operator',
          'identified-organization'
        ]
      : root == BigInt.one
          ? ['standard', 'registration-authority', 'member-body', 'identified-organization']
          : const <String>[];
  final index = names.indexOf(name);
  return index >= 0 ? index : null;
}

/// Parameterized types that never stop expanding (A{T} ::= SEQUENCE { a A{SEQUENCE OF T} }) are
/// refused. Real modules use each parameterized type in a few ways.
final _maxExpansions = 10000;

bool _defines(Asn1Module module, String name) {
  return module.types.containsKey(name) ||
      module.values.containsKey(name) ||
      module.classes.containsKey(name) ||
      module._parameterized.containsKey(name) ||
      module._parameterizedObjects.containsKey(name) ||
      module._parameterizedValues.containsKey(name) ||
      module._parameterizedClasses.containsKey(name) ||
      module._unsupportedNames.contains(name) ||
      module._pendingSetNames.contains(name);
}

/// A parameterized type used in a parameterized type, used in another: how many levels are read.
/// What is given for a parameter can hold the parameter of the level before more than once, and
/// be twice as large at every level; real modules have a few levels.
const _maxInstantiationDepth = 16;

// The components a type can have, once those of COMPONENTS OF are in it.
const _maxComponents = 10000;

// The objects the object sets of the modules can hold, counted in each set that lists them.
const _maxObjectsInSets = 1000000;

// A set that includes a set that includes a set, written before them: how far it is followed.
const _maxSetNesting = 100;

// The largest number a named bit can have: a string of 128 KiB.
final BigInt _maxNamedBit = BigInt.from(1048575);

// The components an OBJECT IDENTIFIER or RELATIVE-OID value can have in a module.
const _maxOidComponents = 256;

// The largest component: 64 octets of 7 bits.
final BigInt _maxOidComponent = (BigInt.one << 448) - BigInt.one;

/// Objects that are the same as one of those given (see [_same]): found at once, however many
/// they are. A set that includes a set that includes a set compares each object with all the
/// others otherwise.
final class _SameObjects {
  _SameObjects(this._uniqueValues, [Iterable<Asn1Object> objects = const []]) {
    objects.forEach(add);
  }

  final Set<Asn1Object> _items = Set.identity();
  final Map<Asn1Class, Set<String>> _identifiers = Map.identity();
  final Map<Asn1Class, Set<BigInt>> _numbers = Map.identity();

  // What each object gives for the UNIQUE field of its class: looked for once.
  final Map<Asn1Object, Asn1Value?> _uniqueValues;

  Asn1Value? _uniqueValue(Asn1Object item) {
    if (!_uniqueValues.containsKey(item)) {
      final unique = item.objectClass.fields.find((f) => f.isUnique);
      _uniqueValues[item] = unique != null ? item.get(unique.name)?.value : null;
    }
    return _uniqueValues[item];
  }

  bool contains(Asn1Object item) {
    if (_items.contains(item)) {
      return true;
    }
    final value = _uniqueValue(item);
    if (value == null) {
      return false;
    }
    final identifier = value.objectIdentifier;
    final number = value.number;
    return identifier != null && (_identifiers[item.objectClass]?.contains(identifier) ?? false) ||
        number != null && (_numbers[item.objectClass]?.contains(number) ?? false);
  }

  void add(Asn1Object item) {
    if (!_items.add(item)) {
      return;
    }
    final value = _uniqueValue(item);
    final identifier = value?.objectIdentifier;
    if (identifier != null) {
      (_identifiers[item.objectClass] ??= {}).add(identifier);
    }
    final number = value?.number;
    if (number != null) {
      (_numbers[item.objectClass] ??= {}).add(number);
    }
  }
}
