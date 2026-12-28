// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

part of '../schema.dart';

// What ASN.1 modules are made of: modules, types, values, and the information object classes,
// objects and object sets of X.681.

/// The tagging environment of a module (X.680 13.1).
enum Asn1TagDefault { explicit, implicit, automatic }

/// How a tag is applied (X.680 31.2).
enum Asn1TagMode {
  /// The tag wraps the encoding of the inner type (`[n] EXPLICIT`).
  explicit,

  /// The tag replaces the tag of the inner type (`[n] IMPLICIT`).
  implicit,
}

/// The kind of an ASN.1 type.
enum Asn1TypeKind {
  boolean('Boolean'),
  integer('Integer'),
  enumerated('Enumerated'),
  real('Real'),
  asn1Null('Null'),
  bitString('BitString'),
  octetString('OctetString'),
  objectIdentifier('ObjectIdentifier'),
  relativeOid('RelativeOid'),

  /// A restricted character string: [Asn1Type.universalType] says which one.
  characterString('CharacterString'),

  /// UTCTime, GeneralizedTime and the X.680 time types: [Asn1Type.universalType] says which.
  time('Time'),
  sequence('Sequence'),
  set('Set'),
  sequenceOf('SequenceOf'),
  setOf('SetOf'),
  choice('Choice'),

  /// ANY or ANY DEFINED BY (1988 syntax).
  any('Any'),

  /// A type MiniBer can't describe (information object class fields, parameterized references,
  /// INSTANCE OF): its values are kept as plain nodes.
  openType('OpenType'),

  /// EXTERNAL, EMBEDDED PDV, CHARACTER STRING.
  other('Other'),

  /// A reference to a type defined elsewhere: see [Asn1Type.referenceName] and
  /// [Asn1Type.resolve].
  reference('Reference');

  const Asn1TypeKind(this.label);

  /// The name the other MiniBer libraries give it.
  final String label;
}

/// The kind of an ASN.1 value in module text.
enum Asn1ValueKind {
  integer('Integer'),
  boolean('Boolean'),
  asn1Null('Null'),

  /// "text"
  string('String'),

  /// '0101'B
  binaryString('BinaryString'),

  /// '0AFF'H
  hexString('HexString'),

  /// A name: a value reference, a named number, an enumeration item; the number is set for
  /// name(number).
  identifier('Identifier'),

  /// { ... }: OBJECT IDENTIFIER, SEQUENCE, SET, BIT STRING named bits... [Asn1Value.elements]
  /// has the contents.
  braces('Braces'),

  /// name : value, a CHOICE value.
  choice('Choice'),

  /// MIN, MAX, PLUS-INFINITY, MINUS-INFINITY.
  special('Special'),

  /// A real number with a fraction or an exponent: 3.14, 1.5E3.
  real('Real');

  const Asn1ValueKind(this.label);

  /// The name the other MiniBer libraries give it.
  final String label;
}

/// A name and number: INTEGER named numbers, ENUMERATED items, BIT STRING named bits.
final class Asn1NamedNumber {
  Asn1NamedNumber._(this.name, this.value, this.isExtensionAddition);

  final String name;

  /// The number, once resolved (ENUMERATED items without a number are numbered automatically).
  BigInt number = BigInt.zero;

  /// The value as written (a number, or a value reference), null if not written.
  final Asn1Value? value;

  /// True for ENUMERATED items after the extension marker.
  final bool isExtensionAddition;

  @override
  String toString() => '$name($number)';
}

/// The types whose DEFAULT is given as a node, built from the value written in the module, and
/// as the element decoded from it: a REAL, and what has other values inside.
bool _isStructuredDefault(Asn1Type? definition) {
  final kind = definition?.kind;
  return kind == Asn1TypeKind.real ||
      kind == Asn1TypeKind.sequence ||
      kind == Asn1TypeKind.set ||
      kind == Asn1TypeKind.sequenceOf ||
      kind == Asn1TypeKind.setOf ||
      kind == Asn1TypeKind.choice;
}

/// A component of a SEQUENCE or SET, or an alternative of a CHOICE.
final class Asn1Component {
  Asn1Component._(this._name, this.type, this.isOptional, this.defaultValue,
      this.isExtensionAddition, this.line, this.column);

  String _name;

  /// The name; empty for a component written without one.
  String get name => _name;
  Asn1Type type;

  /// OPTIONAL.
  final bool isOptional;

  /// DEFAULT value, or null.
  final Asn1Value? defaultValue;

  /// True for components after the extension marker "...".
  final bool isExtensionAddition;
  final int line;
  final int column;

  /// For COMPONENTS OF: the type whose components are included (replaced by them during
  /// resolution).
  Asn1Type? _componentsOf;

  /// The DEFAULT value as a node, for the values that are given as one: built once.
  Node? _defaultNode;
  bool _defaultNodeBuilt = false;

  /// True if the component can be absent: OPTIONAL, DEFAULT, or an extension addition.
  bool get canBeAbsent => isOptional || defaultValue != null || isExtensionAddition;

  Asn1Component _withType(Asn1Type type, bool isExtension) =>
      Asn1Component._(name, type, isOptional, defaultValue, isExtension, line, column);

  @override
  String toString() {
    final text = StringBuffer('$name $type');
    if (isOptional) {
      text.write(' OPTIONAL');
    }
    if (defaultValue != null) {
      text.write(' DEFAULT $defaultValue');
    }
    return text.toString();
  }
}

/// A value written in module text: DEFAULT values and value assignments.
final class Asn1Value {
  Asn1Value._(this.kind, this.text, this.line, this.column);

  final Asn1ValueKind kind;

  /// The value as written: the number, the name, the string without quotes, the digits of a
  /// binary or hexadecimal string.
  final String text;

  /// The integer value: of a number, of name(number), or of a value reference to an INTEGER
  /// once resolved.
  BigInt? number;

  /// For name(number) in braces: the number as written.
  BigInt? _writtenNumber;

  /// The dotted OBJECT IDENTIFIER (or RELATIVE-OID), once resolved.
  String? objectIdentifier;

  /// For braces: the values inside, in order (commas are not kept). For a choice: the chosen
  /// value.
  List<Asn1Value> elements = const [];

  /// For a name inside a DEFAULT value: the value assignment it refers to, if it is one.
  Asn1ValueAssignment? _referenced;

  // name{...}: a parameterized value. Where the "{" is among the tokens of the module, and what
  // was given for the parameters of the type the value is written in.
  int _argumentsStart = -1;
  Map<String, _Argument>? _environment;

  // { ... }: where the "{" is among the tokens of the module. After a name inside other braces,
  // it is what is given for the parameters of a parameterized value: { 1 2 arc{3} }.
  int _bracesStart = -1;
  final int line;
  final int column;

  @override
  String toString() => switch (kind) {
        Asn1ValueKind.string => '"$text"',
        Asn1ValueKind.binaryString => "'$text'B",
        Asn1ValueKind.hexString => "'$text'H",
        Asn1ValueKind.braces => '{ ${elements.join(' ')} }',
        Asn1ValueKind.choice => '$text : ${elements[0]}',
        _ => kind == Asn1ValueKind.identifier && _writtenNumber != null
            ? '$text($_writtenNumber)'
            : text,
      };
}

/// A value assignment: name Type ::= value.
final class Asn1ValueAssignment {
  Asn1ValueAssignment._(this.name, this.type, this.value, this.module);

  final String name;
  final Asn1Type type;
  final Asn1Value value;
  final Asn1Module module;

  // Where the "{" of the value is among the tokens of the module, if the value is in braces and
  // its type is a plain reference: it may turn out to be an information object. -1 otherwise.
  int _bodyStart = -1;

  @override
  String toString() => '$name $type ::= $value';
}

/// "@component" in a table constraint (X.682 10.7): the component that identifies the object.
final class _AtReference {
  _AtReference(this.levels, this.path);

  /// The dots after "@": 1 for a component of the innermost SEQUENCE or SET the constraint is
  /// written in, one more for each level out; 0 for a path from the outermost.
  final int levels;

  /// The component, and the components inside it.
  final List<String> path;

  @override
  String toString() => path.join('.');
}

enum _ParameterKind { type, value, object, objectSet, classKind, valueSet, unsupported }

/// A parameter of a parameterized type (X.683 8): "Name", or "Governor : name".
final class _Parameter {
  _Parameter(this.name, this.hasGovernor, this.governor, this.governorModule);

  final String name;
  final bool hasGovernor;

  /// The governor, when it is a reference: a type or a class. Null for other types (INTEGER...).
  final String? governor;
  final String? governorModule;
}

/// "Name { parameters } ::= Type", kept as it is: the type is read each time it is used, with
/// what is given for the parameters.
final class _ParameterizedType {
  _ParameterizedType(this.name, this.module, this.parameters, this._bodyStart);

  // For a parameterized object or object set, "name { parameters } CLASS ::= { ... }": the class
  // as written (it can be one of the parameters), and whether it is a set.
  String? governor;
  String? governorModule;
  bool isSet = false;

  // Name { parameters } Type ::= { values }: a parameterized set of values of a type. The body
  // starts at the type.
  bool isValueSet = false;
  int line = 0;
  int column = 0;
  final String name;
  final Asn1Module module;
  final List<_Parameter> parameters;
  final int _bodyStart;
}

/// What is given for a parameter where a parameterized type is used.
final class _Argument {
  Asn1Type? type;
  Asn1Value? value;
  Asn1Object? object;
  Asn1ObjectSet? objectSet;

  // For a parameter that stands for a class: AlgorithmIdentifier{SIGNATURE-ALGORITHM, {...}}.
  Asn1Class? objectClass;

  // An object given by name, until it is found.
  String? _reference;

  // As written, with the parameters of the type it is written in replaced.
  String text = '';
}

/// "Name GOVERNOR ::= { ... }", kept until the modules are resolved: an object set if the
/// governor is a class.
final class _PendingSet {
  _PendingSet(
      this.name, this.governor, this.governorModule, this._bodyStart, this.line, this.column);

  // Name CLASS{...} ::= { ... }: where the "{" of what is given for the parameters of the class
  // is.
  int governorArguments = -1;
  final String name;
  final String governor;
  final String? governorModule;
  final int _bodyStart;
  final int line;
  final int column;

  // Where the governor is among the tokens: one name, or Module.Name, then "::=" and the "{".
  int get governorStart => governorArguments >= 0
      ? governorArguments - 1
      : _bodyStart - (governorModule != null ? 4 : 2);
}

/// A module named in IMPORTS, with the position of its name.
final class _ImportedModule {
  _ImportedModule(this.module, this.line, this.column);

  // The identifier written after the name: FROM Name { iso(1) ... }.
  Asn1Value? identifier;

  // The name as written; the name of the module with the same identifier, if no module has that
  // name.
  String module;
  final int line;
  final int column;
}

/// An ASN.1 module: its type and value assignments.
final class Asn1Module {
  Asn1Module._(this.name, this.line, this.column);

  final String name;

  /// The module identifier (DefinitiveIdentification), dotted, if given and resolvable.
  String? objectIdentifier;
  Asn1TagDefault tagDefault = Asn1TagDefault.explicit;

  /// EXTENSIBILITY IMPLIED: every SEQUENCE, SET, CHOICE and ENUMERATED is extensible.
  bool extensibilityImplied = false;

  /// Type assignments, by name, in text order.
  final Map<String, Asn1Type> types = {};

  /// Value assignments, by name.
  final Map<String, Asn1ValueAssignment> values = {};

  /// Imported symbols, with the name of the module they come from.
  final Map<String, String> imports = {};

  /// Information object classes (X.681), by name.
  final Map<String, Asn1Class> classes = {};

  /// Information objects (X.681), by name.
  final Map<String, Asn1Object> objects = {};

  /// Information object sets (X.681), by name.
  final Map<String, Asn1ObjectSet> objectSets = {};
  final int line;
  final int column;

  /// The module identifier as written, resolved into [objectIdentifier].
  Asn1Value? _headerOid;

  // Until the modules are resolved: objects and object sets are read then, when their classes
  // are known, from the tokens of the module.
  final List<_PendingSet> _pendingSets = [];

  // Their names: asked for every assignment of the module.
  final Set<String> _pendingSetNames = {};
  final Map<String, _ParameterizedType> _parameterized = {};
  final Map<String, _ParameterizedType> _parameterizedObjects = {};
  final Map<String, _ParameterizedType> _parameterizedValues = {};
  final Map<String, _ParameterizedType> _parameterizedClasses = {};
  List<_Token>? _tokens;

  /// Names of skipped assignments (classes, object sets, parameterized assignments, MACROs):
  /// references to them become open types instead of errors.
  final Set<String> _unsupportedNames = {};
  final List<_ImportedModule> _importedModules = [];

  @override
  String toString() => name;
}

/// An ASN.1 type, as written in a module.
///
/// [tag] and [tagMode] describe the tag written on this type (after automatic tagging). A
/// reference keeps its own tag; [resolve] gives the referenced definition. Use [Asn1Schema] to
/// get types.
final class Asn1Type {
  Asn1Type._(this.kind, this.module, this.line, this.column);

  Asn1TypeKind kind;

  /// The module where the type is written.
  final Asn1Module module;

  /// The name, for types defined by a type assignment (Name ::= ...); null for inner types.
  String? name;

  /// The universal type, for built-in types (e.g. utf8String for a character string, utcTime
  /// for a time, sequence for a SEQUENCE). Null for CHOICE, ANY, open types and references.
  UniversalTypes? universalType;

  /// The tag written on this type ([APPLICATION 1], [0]...), or null.
  Tag? tag;

  /// The mode of [tag], as resolved from the text (IMPLICIT/EXPLICIT) and the module's tag
  /// default. Null if the type has no tag.
  Asn1TagMode? tagMode;

  /// The mode written in the text, if any.
  Asn1TagMode? _writtenTagMode;

  /// Components of a SEQUENCE or SET, alternatives of a CHOICE (COMPONENTS OF already expanded).
  List<Asn1Component> components = const [];

  /// True if SEQUENCE, SET, CHOICE or ENUMERATED has the extension marker "...".
  bool isExtensible = false;

  /// The element type of SEQUENCE OF and SET OF.
  Asn1Type? elementType;

  /// The element name of SEQUENCE OF and SET OF, if written (SEQUENCE OF name Type).
  String? elementName;

  /// Named numbers of INTEGER, items of ENUMERATED, named bits of BIT STRING.
  List<Asn1NamedNumber> namedNumbers = const [];

  /// For ANY DEFINED BY: the name of the component that identifies the type.
  String? definedBy;

  /// For references: the name of the referenced type.
  String? referenceName;

  // Name{...}: where the "{" is among the tokens of the module; -1 for a plain reference.
  int _argumentsStart = -1;

  // CLASS{...}.&field: where the "{" is, for a field of a parameterized class.
  int _classArgumentsStart = -1;

  // identifier < Type, a selection type (X.680 30): the alternative, and the CHOICE as written.
  String? _selection;
  Asn1Type? _selectionOf;

  /// For a type written as a field of an information object class: the field. EXTENSION.&id is
  /// a reference to the type of the field; EXTENSION.&ExtnType is an open type.
  Asn1ClassField? classField;

  /// The object set of a table constraint (X.682 10), e.g. CertExtensions for
  /// EXTENSION.&ExtnType({CertExtensions}{@extnID}): the value is of an object of the set, the
  /// one [definedBy] says.
  Asn1ObjectSet? objectSet;

  /// The type of a contents constraint (X.682 11): for OCTET STRING (CONTAINING Type) and
  /// BIT STRING (CONTAINING Type), the type of the value encoded in the string.
  Asn1Type? contained;

  // CLASS.&field as written, until the modules are resolved.
  String? _classReference;
  String? _classModule;
  String? _classFieldPath;

  // The class of an INSTANCE OF, on the two components it stands for.
  String? _instanceOf;

  // ({ObjectSet}...): where the "{" is among the tokens of the module.
  int _tableStart = -1;

  // ({ObjectSet}{@a, @.b}): the components that say which object of the set the value is of.
  List<_AtReference>? _atComponents;

  // For a type read as part of a parameterized type: what was given for the parameters.
  Map<String, _Argument>? _environment;

  // For a parameterized type read for one of its uses: the names of what was given for its
  // parameters, when each has one (a type, a value, an object or an object set by name).
  List<String>? _argumentNames;

  /// For references written as Module.Type: the module name.
  String? referenceModule;

  /// For references, after resolution: the referenced type. Null if it comes from a module that
  /// was not given (see [Asn1Schema.diagnostics]).
  Asn1Type? target;

  /// The constraint text, if any (e.g. "SIZE (1..MAX)"), not interpreted.
  String? constraint;

  /// True when [constraint] is a single value range, "(lower..upper)", whose bounds could be
  /// resolved (numbers, MIN, MAX, INTEGER value references) and that is not extensible.
  bool _hasValueRange = false;

  /// Used by the decoder: the tags a value of this type can start with, once computed (a set of
  /// tags, or a marker for "any tag").
  Object? _firstTagsCache;

  /// Used by the decoder: [constraint], parsed, once it was needed.
  Object? _constraintCache;

  /// Bounds of the value range; null for MIN and MAX.
  BigInt? _rangeMinimum;
  BigInt? _rangeMaximum;
  final int line;
  final int column;
  List<Asn1Component> _parsedComponents = [];

  /// The definition behind references: follows [target] until a type that is not a reference.
  /// Null if a reference can't be resolved (import from a module not given). Tags of the
  /// references followed are not part of the result: see [tag] on each type.
  Asn1Type? resolve() {
    Asn1Type? t = this;
    for (var guard = 0; t != null && t.kind == Asn1TypeKind.reference; guard++) {
      if (guard > 1000) {
        return null;
      }
      t = t.target;
    }
    return t;
  }

  /// A copy that shares what this type refers to.
  Asn1Type _clone() => Asn1Type._(kind, module, line, column)
    ..name = name
    ..universalType = universalType
    ..tag = tag
    ..tagMode = tagMode
    .._writtenTagMode = _writtenTagMode
    ..components = components
    ..isExtensible = isExtensible
    ..elementType = elementType
    ..elementName = elementName
    ..namedNumbers = namedNumbers
    ..definedBy = definedBy
    ..referenceName = referenceName
    .._argumentsStart = _argumentsStart
    .._classArgumentsStart = _classArgumentsStart
    .._selection = _selection
    .._selectionOf = _selectionOf
    ..classField = classField
    ..objectSet = objectSet
    ..contained = contained
    .._classReference = _classReference
    .._classModule = _classModule
    .._classFieldPath = _classFieldPath
    .._instanceOf = _instanceOf
    .._tableStart = _tableStart
    .._atComponents = _atComponents
    .._environment = _environment
    .._argumentNames = _argumentNames
    ..referenceModule = referenceModule
    ..target = target
    ..constraint = constraint
    .._hasValueRange = _hasValueRange
    .._firstTagsCache = _firstTagsCache
    .._constraintCache = _constraintCache
    .._rangeMinimum = _rangeMinimum
    .._rangeMaximum = _rangeMaximum
    .._parsedComponents = _parsedComponents;

  @override
  String toString() {
    final text = StringBuffer();
    if (tag != null) {
      text.write('$tag ');
      if (tagMode != null) {
        text.write(tagMode == Asn1TagMode.explicit ? 'EXPLICIT ' : 'IMPLICIT ');
      }
    }
    switch (kind) {
      case Asn1TypeKind.reference:
        text.write(_referenceText());
      case Asn1TypeKind.sequence || Asn1TypeKind.set || Asn1TypeKind.choice:
        _writeComponentsText(text);
      case Asn1TypeKind.sequenceOf || Asn1TypeKind.setOf:
        _writeElementTypeText(text);
      case Asn1TypeKind.any:
        text.write(definedBy != null ? 'ANY DEFINED BY $definedBy' : 'ANY');
      case Asn1TypeKind.openType:
        text.write(_openTypeText());
      default:
        text.write(_keywordFor(kind, universalType));
        if (namedNumbers.isNotEmpty) {
          text.write(' { ${namedNumbers.join(', ')} }');
        }
    }
    return text.toString();
  }

  /// The name a reference is written with: "Module.Name" or "Name".
  String _referenceText() =>
      referenceModule != null ? '$referenceModule.$referenceName' : (referenceName ?? '');

  /// What an open type is written as: "CLASS.&field" when it is the field of a class.
  String _openTypeText() =>
      classField != null ? '${_classReference ?? ''}.${_classFieldPath ?? ''}' : 'open type';

  /// Writes a SEQUENCE, SET or CHOICE with its components.
  void _writeComponentsText(StringBuffer text) {
    text.write(kind == Asn1TypeKind.sequence
        ? 'SEQUENCE'
        : kind == Asn1TypeKind.set
            ? 'SET'
            : 'CHOICE');
    text.write(' { ${components.join(', ')}');
    if (isExtensible) {
      text.write(components.isNotEmpty ? ', ...' : '...');
    }
    text.write(' }');
  }

  /// Writes a SEQUENCE OF or SET OF with its element.
  void _writeElementTypeText(StringBuffer text) {
    text.write(kind == Asn1TypeKind.sequenceOf ? 'SEQUENCE OF ' : 'SET OF ');
    if (elementName != null) {
      text.write('$elementName ');
    }
    text.write(elementType == null ? '' : elementType.toString());
  }
}

String _keywordFor(Asn1TypeKind kind, UniversalTypes? type) {
  switch (kind) {
    case Asn1TypeKind.boolean:
      return 'BOOLEAN';
    case Asn1TypeKind.integer:
      return 'INTEGER';
    case Asn1TypeKind.enumerated:
      return 'ENUMERATED';
    case Asn1TypeKind.real:
      return 'REAL';
    case Asn1TypeKind.asn1Null:
      return 'NULL';
    case Asn1TypeKind.bitString:
      return 'BIT STRING';
    case Asn1TypeKind.octetString:
      return 'OCTET STRING';
    case Asn1TypeKind.objectIdentifier:
      return 'OBJECT IDENTIFIER';
    case Asn1TypeKind.relativeOid:
      return 'RELATIVE-OID';
    default:
      break;
  }
  return switch (type) {
    UniversalTypes.utf8String => 'UTF8String',
    UniversalTypes.ia5String => 'IA5String',
    UniversalTypes.bmpString => 'BMPString',
    UniversalTypes.utcTime => 'UTCTime',
    UniversalTypes.external => 'EXTERNAL',
    UniversalTypes.embeddedPdv => 'EMBEDDED PDV',
    UniversalTypes.characterString => 'CHARACTER STRING',
    UniversalTypes.timeOfDay => 'TIME-OF-DAY',
    UniversalTypes.dateTime => 'DATE-TIME',
    UniversalTypes.date => 'DATE',
    UniversalTypes.duration => 'DURATION',
    UniversalTypes.time => 'TIME',
    UniversalTypes.t61String => 'TeletexString',
    UniversalTypes.objectDescriptor => 'ObjectDescriptor',
    UniversalTypes.oidIri => 'OID-IRI',
    UniversalTypes.relativeOidIri => 'RELATIVE-OID-IRI',
    null => kind.label,
    _ => type.label,
  };
}

// ---------------------------------------------------------------
// Information object classes (X.681).
// ---------------------------------------------------------------

/// What a field of an information object class holds (X.681 9).
enum Asn1FieldKind {
  /// A type: &Type.
  type('Type'),

  /// A value of a given type: &id OBJECT IDENTIFIER.
  fixedTypeValue('FixedTypeValue'),

  /// A value of the type held by another field: &value &Type.
  variableTypeValue('VariableTypeValue'),

  /// A set of values of a given type: &Values INTEGER.
  valueSet('ValueSet'),

  /// A set of values of the type held by another field: &Values &Type.
  variableTypeValueSet('VariableTypeValueSet'),

  /// An object of a class: &algorithm ALGORITHM.
  object('Object'),

  /// A set of objects of a class: &Algorithms ALGORITHM.
  objectSet('ObjectSet');

  const Asn1FieldKind(this.label);

  /// The name the other MiniBer libraries give it.
  final String label;
}

/// A field of an information object class.
final class Asn1ClassField {
  Asn1ClassField._(this.name, this.kind, this.line, this.column);

  /// The name, without the ampersand: "id" for &id, "Type" for &Type.
  final String name;
  Asn1FieldKind kind;

  /// The type of the values: for a fixed type value and a value set.
  Asn1Type? type;

  /// The field that holds the type of the values, as written (e.g. "&Type"): for a variable
  /// type value and a variable type value set.
  String? typeField;

  /// The name of the class of the objects: for an object and an object set.
  String? className;

  /// The class of the objects; null if it is of a module that was not given.
  Asn1Class? objectClass;

  /// UNIQUE: no two objects of a set have the same value in this field, which so identifies
  /// them.
  bool isUnique = false;
  bool isOptional = false;

  /// True if the field has a DEFAULT, of any kind.
  bool hasDefault = false;

  /// The DEFAULT of a value field.
  Asn1Value? defaultValue;

  /// The DEFAULT of a type field.
  Asn1Type? defaultType;
  final int line;
  final int column;

  /// True if an object can leave the field out: OPTIONAL or with a DEFAULT.
  bool get canBeAbsent => isOptional || hasDefault;

  /// ASN.1 notation, e.g. "&id OBJECT IDENTIFIER UNIQUE".
  @override
  String toString() {
    final text = StringBuffer('&$name');
    if (type != null) {
      text.write(' $type');
    }
    if (typeField != null) {
      text.write(' $typeField');
    }
    if (className != null) {
      text.write(' $className');
    }
    if (isUnique) {
      text.write(' UNIQUE');
    }
    if (isOptional) {
      text.write(' OPTIONAL');
    }
    if (defaultValue != null) {
      text.write(' DEFAULT $defaultValue');
    } else if (defaultType != null) {
      text.write(' DEFAULT $defaultType');
    } else if (hasDefault) {
      text.write(' DEFAULT ...');
    }
    return text.toString();
  }
}

/// An item of the WITH SYNTAX of a class (X.681 10): a word to write, a field to give, or a
/// group of items that can be left out.
final class Asn1SyntaxItem {
  Asn1SyntaxItem._(this.literal, this.field, this.group);

  /// A word (or a comma) written as it is, e.g. "IDENTIFIED" or "BY"; null for a field or a
  /// group.
  final String? literal;

  /// The name of a field, without the ampersand; null for a word or a group.
  final String? field;

  /// The items of an optional group, written in brackets; null for a word or a field.
  final List<Asn1SyntaxItem>? group;

  @override
  String toString() => literal ?? (field != null ? '&$field' : '[${group!.join(' ')}]');
}

extension _Find<T> on Iterable<T> {
  /// The first item the test is true for, or null.
  T? find(bool Function(T item) test) {
    for (final item in this) {
      if (test(item)) {
        return item;
      }
    }
    return null;
  }
}

String _withoutAmpersand(String name) => name.startsWith('&') ? name.substring(1) : name;

/// An information object class (X.681): the definition of the rows of a table, each row being
/// an information object, e.g. the extensions of a certificate with their identifier and their
/// type.
final class Asn1Class {
  Asn1Class._(this.name, this.module, this.fields, this.syntax, this.line, this.column);

  final String name;

  /// The module the class is defined in.
  final Asn1Module module;

  /// The fields, in the order of the definition.
  final List<Asn1ClassField> fields;

  /// The WITH SYNTAX of the class: how its objects are written. Null if it has none (objects
  /// are then written as a list of fields: { &id value, &Type Type }).
  final List<Asn1SyntaxItem>? syntax;
  final int line;
  final int column;

  /// A field by name, with or without the ampersand; null if the class has no such field.
  Asn1ClassField? getField(String name) {
    final plain = _withoutAmpersand(name);
    for (final field in fields) {
      if (field.name == plain) {
        return field;
      }
    }
    return null;
  }

  /// ASN.1 notation: CLASS { fields } [WITH SYNTAX { ... }].
  @override
  String toString() {
    final text = StringBuffer('CLASS { ${fields.join(', ')} }');
    if (syntax != null) {
      text.write(' WITH SYNTAX { ${syntax!.join(' ')} }');
    }
    return text.toString();
  }
}

/// What an information object gives for a field of its class (X.681 11).
final class Asn1FieldSetting {
  Asn1FieldSetting._(this.field, this.line, this.column);

  /// The field of the class.
  final Asn1ClassField field;

  /// The type: for a type field.
  Asn1Type? type;

  /// The value: for a value field ([Asn1Value.objectIdentifier] and [Asn1Value.number] are
  /// resolved for OBJECT IDENTIFIER and INTEGER values). For a value set field, the set as it
  /// is written, in braces, not interpreted.
  Asn1Value? value;

  /// The object: for an object field.
  Asn1Object? object;

  /// The object set: for an object set field.
  Asn1ObjectSet? objectSet;

  // A reference to an object or to an object set, until it is linked.
  String? _reference;
  final int line;
  final int column;

  /// The name of the field, without the ampersand.
  String get name => field.name;

  /// ASN.1 notation, e.g. "&id 2.5.29.15" or "&ExtnType KeyUsage".
  @override
  String toString() {
    final String what;
    if (type != null) {
      what = type.toString();
    } else if (value != null) {
      what = value!.objectIdentifier ?? value!.number?.toString() ?? value.toString();
    } else if (object != null) {
      what = object!.name ?? object.toString();
    } else if (objectSet != null) {
      what = objectSet!.name ?? objectSet.toString();
    } else {
      what = _reference ?? '';
    }
    return '&$name $what';
  }
}

/// An information object (X.681 11): a row of the table its class describes, e.g. an extension
/// of a certificate with its identifier and the type of its value.
final class Asn1Object {
  Asn1Object._(this.name, this.objectClass, this.module, this.line, this.column);

  /// The name; null for an object written in place, inside an object set or another object.
  final String? name;

  /// The class of the object.
  final Asn1Class objectClass;

  /// The module the object is defined in.
  final Asn1Module module;

  /// The fields the object gives, in the order they are written. Fields left out (OPTIONAL, or
  /// with a DEFAULT) are not there.
  final List<Asn1FieldSetting> settings = [];
  final int line;
  final int column;

  /// What the object gives for a field, by name, with or without the ampersand; null if the
  /// object leaves the field out, or the class has no such field.
  Asn1FieldSetting? get(String field) {
    final plain = _withoutAmpersand(field);
    for (final setting in settings) {
      if (setting.name == plain) {
        return setting;
      }
    }
    return null;
  }

  /// The fields, in the notation every class has: { &id 2.5.29.15, &ExtnType KeyUsage }.
  @override
  String toString() => settings.isEmpty ? '{ }' : '{ ${settings.join(', ')} }';
}

/// An element of an object set as written: an object in place, or a reference to an object or
/// to a set.
final class _ObjectSetElement {
  Asn1Object? object;
  Asn1ObjectSet? objectSet;
  String? _reference;

  // object.&field: the object, or the objects of the set, the object gives for the field.
  String? field;

  // Name{...}: a parameterized object or object set. Where the "{" is among the tokens of the
  // module, and what was given for the parameters of the type the element is written in.
  int _argumentsStart = -1;
  Map<String, _Argument>? _environment;

  // The elements joined with "|" or UNION, or with "^" or INTERSECTION; what EXCEPT takes away.
  List<_ObjectSetElement>? union;
  List<_ObjectSetElement>? intersection;
  _ObjectSetElement? except;

  // ALL EXCEPT ...: the objects of the class that are known, without those taken away.
  bool allOfClass = false;
  int line = 0;
  int column = 0;

  /// True for one object or one set alone, as written.
  bool get isPlain =>
      union == null &&
      intersection == null &&
      except == null &&
      field == null &&
      _argumentsStart < 0 &&
      !allOfClass;

  /// This element and those it is made of.
  Iterable<_ObjectSetElement> all() sync* {
    yield this;
    for (final part in [...?union, ...?intersection, if (except != null) except!]) {
      yield* part.all();
    }
  }
}

/// An information object set (X.681 12): the rows of a table, e.g. the extensions a certificate
/// can have.
final class Asn1ObjectSet {
  Asn1ObjectSet._(this.name, this.objectClass, this.module, this.line, this.column);

  /// The name; null for a set written in place, inside an object.
  final String? name;

  /// The class of the objects.
  final Asn1Class objectClass;

  /// The module the set is defined in.
  final Asn1Module module;
  final List<_ObjectSetElement> _elements = [];

  /// The objects of the set, those of the sets it refers to included, each once, in the order
  /// they are written.
  List<Asn1Object> objects = [];

  /// True if the set has an extension marker ("..."): objects not listed can be met.
  bool isExtensible = false;
  final int line;
  final int column;

  /// The object with the given OBJECT IDENTIFIER (dotted) in the given field, e.g.
  /// `find('id', '2.5.29.15')`; null if the set has no such object.
  Asn1Object? find(String field, String objectIdentifier) {
    for (final object in objects) {
      if (object.get(field)?.value?.objectIdentifier == objectIdentifier) {
        return object;
      }
    }
    return null;
  }

  /// The names of the objects (their fields, for objects written in place), e.g.
  /// "{ ext-KeyUsage | ext-BasicConstraints, ... }".
  @override
  String toString() {
    final text = StringBuffer('{ ${objects.map((o) => o.name ?? o.toString()).join(' | ')}');
    if (isExtensible) {
      text.write(objects.isNotEmpty ? ', ...' : '...');
    }
    text.write(' }');
    return text.toString();
  }
}
