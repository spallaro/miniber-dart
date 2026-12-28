// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

part of '../schema.dart';

// A constraint of X.680 (clauses 49 to 51), parsed from the text kept in Asn1Type.constraint, and
// tested against decoded values.
//
// A test has three answers. "Unknown" is given by what can't be decided here: user-defined and
// contents constraints, patterns, values outside the root of an extensible constraint, anything the
// parser doesn't understand. Only a definite "no" rejects a value.

enum _Answer { no, yes, unknown }

/// What a test needs besides the value: where to find referenced types, and what failed.
class _Context {
  /// What was not allowed, for the message: "the size 9", "the character 'a'"...
  String? reason;
  int depth = 0;

  // The answers found in this test for the types included, by type and value, each with what
  // was not allowed.
  Map<Asn1Type, Map<Object, ({_Answer answer, String? reason})>>? _answers;

  static const Object _noValue = _Sentinel('no value');

  _Answer? known(Asn1Type type, Object? value) {
    final found = _answers?[type]?[value ?? _noValue];
    if (found == null) {
      return null;
    }
    if (found.answer == _Answer.no) {
      reason = found.reason;
    }
    return found.answer;
  }

  void remember(Asn1Type type, Object? value, _Answer answer) {
    ((_answers ??= Map.identity())[type] ??= {})[value ?? _noValue] =
        (answer: answer, reason: answer == _Answer.no ? reason : null);
  }

  final Asn1Type? Function(String name, Asn1Module module) findType;
  final _Answer Function(Asn1Type type, Object? value, _Context context) testType;
  _Context(this.findType, this.testType);
}

abstract interface class _Asn1Constraint {
  /// [value] is a BigInt, a String, a bool, a Uint8List, a BitString, or the Asn1Element of a
  /// constructed value. [alphabet] says the test is inside FROM: the value is one character, and
  /// a string stands for the set of its characters.
  _Answer test(Object? value, bool alphabet, _Context context);
}

// ---------------------------------------------------------------
// Elements.
// ---------------------------------------------------------------

class _NotInterpreted implements _Asn1Constraint {
  const _NotInterpreted();

  @override
  @override
  _Answer test(Object? value, bool alphabet, _Context context) => _Answer.unknown;
}

const _Asn1Constraint _notInterpreted = _NotInterpreted();

bool _isHighSurrogate(int unit) {
  return unit >= 0xd800 && unit <= 0xdbff;
}

bool _isLowSurrogate(int unit) {
  return unit >= 0xdc00 && unit <= 0xdfff;
}

bool _isSurrogatePair(String text, int index) {
  return index + 1 < text.length &&
      _isHighSurrogate(text.codeUnitAt(index)) &&
      _isLowSurrogate(text.codeUnitAt(index + 1));
}

bool _isOneCharacter(String text) {
  return text.length == 1 || text.length == 2 && _isSurrogatePair(text, 0);
}

bool _isOf(Object? element) {
  return element is Asn1Element &&
      (element.kind == Asn1TypeKind.sequenceOf || element.kind == Asn1TypeKind.setOf);
}

class _SingleValue implements _Asn1Constraint {
  final Object _literal; // BigInt, bool or String
  _SingleValue(this._literal);

  @override
  _Answer test(Object? value, bool alphabet, _Context context) {
    final expected = _literal;
    if (value is BigInt && expected is BigInt || value is bool && expected is bool) {
      return value == expected ? _Answer.yes : _Answer.no;
    }
    if (value is String && expected is String) {
      // In a permitted alphabet a string is the set of its characters (51.7.3).
      final allowed = alphabet ? expected.contains(value) : value == expected;
      return allowed ? _Answer.yes : _Answer.no;
    }
    return _Answer.unknown;
  }
}

typedef _BoundValue = Object?;

/// Bounds are BigInt or one-character strings; null is MIN or MAX.
class _ValueRange implements _Asn1Constraint {
  final _BoundValue _minimum;
  final bool _minimumOpen;
  final _BoundValue _maximum;
  final bool _maximumOpen;
  _ValueRange(this._minimum, this._minimumOpen, this._maximum, this._maximumOpen);

  @override
  _Answer test(Object? value, bool alphabet, _Context context) {
    // Numbers are compared with numbers, characters with characters.
    final characters = _minimum is String || _maximum is String;
    if (value is String && !characters || value is BigInt && characters) {
      return _Answer.unknown;
    }
    final point = _pointOf(value, alphabet);
    if (point == null || !_isBound(_minimum) || !_isBound(_maximum)) {
      return _Answer.unknown;
    }
    return _holds(point) ? _Answer.yes : _Answer.no;
  }

  /// True if the number is between the bounds.
  bool _holds(BigInt point) {
    final low = _ValueRange._bound(_minimum);
    final high = _ValueRange._bound(_maximum);
    final above = low == null || (_minimumOpen ? point > low : point >= low);
    final below = high == null || (_maximumOpen ? point < high : point <= high);
    return above && below;
  }

  /// The value as a number: an INTEGER, or the one character of a string; null for anything else.
  static BigInt? _pointOf(Object? value, bool alphabet) {
    if (value is BigInt) {
      return value;
    }
    if (value is String && value.isNotEmpty && (alphabet || _isOneCharacter(value))) {
      return BigInt.from(value.runes.first);
    }
    return null;
  }

  /// True for MIN and MAX (null), a number or one character: what can be a bound.
  static bool _isBound(_BoundValue bound) =>
      bound == null || bound is BigInt || bound is String && _isOneCharacter(bound);

  /// The bound as a number; null for MIN and MAX.
  static BigInt? _bound(_BoundValue bound) => bound is BigInt
      ? bound
      : bound is String
          ? BigInt.from(bound.runes.first)
          : null;
}

class _Size implements _Asn1Constraint {
  final _Asn1Constraint _inner;
  _Size(this._inner);

  @override
  _Answer test(Object? value, bool alphabet_, _Context context) {
    int size;
    if (value is String) {
      // Characters, not UTF-16 units.
      size = value.length;
      for (var i = 0; i < value.length; i++) {
        if (_isLowSurrogate(value.codeUnitAt(i))) size--;
      }
    } else if (value is Uint8List) {
      size = value.length;
    } else if (value is BitString) {
      size = value.length;
    } else if (value is Asn1Element && _isOf(value)) {
      size = value.items.length;
    } else {
      return _Answer.unknown;
    }
    final answer = _inner.test(BigInt.from(size), false, context);
    if (answer == _Answer.no) {
      context.reason = 'the size $size';
    }
    return answer;
  }
}

class _From implements _Asn1Constraint {
  final _Asn1Constraint _inner;
  _From(this._inner);

  @override
  _Answer test(Object? value, bool alphabet_, _Context context) {
    if (value is! String) {
      return _Answer.unknown;
    }
    var result = _Answer.yes;
    for (var i = 0; i < value.length; i++) {
      final character = _isSurrogatePair(value, i) ? value.substring(i++, i + 1) : value[i];
      final answer = _inner.test(character, true, context);
      if (answer == _Answer.no) {
        final code = character.runes.first;
        context.reason = code >= 0x20 && code <= 0x7e
            ? 'the character \'$character\''
            : 'the character U+${code.toRadixString(16).toUpperCase().padLeft(4, '0')}';
        return _Answer.no;
      }
      if (answer == _Answer.unknown) result = _Answer.unknown;
    }
    return result;
  }
}

/// WITH COMPONENT: every element of a SEQUENCE OF or SET OF.
class _WithComponent implements _Asn1Constraint {
  final _Asn1Constraint _inner;
  _WithComponent(this._inner);

  @override
  _Answer test(Object? value, bool alphabet_, _Context context) {
    if (value is! Asn1Element || !_isOf(value)) {
      return _Answer.unknown;
    }
    var result = _Answer.yes;
    for (final item in value.items) {
      final answer = _inner.test(_valueOf(item), false, context);
      if (answer == _Answer.no) return _Answer.no;
      if (answer == _Answer.unknown) result = _Answer.unknown;
    }
    return result;
  }
}

enum _Presence { any, present, absent, optional }

class _Component {
  final String name;
  final _Asn1Constraint? value;
  final _Presence presence;
  _Component(this.name, this.value, this.presence);
}

/// WITH COMPONENTS: the components of a SEQUENCE, SET or CHOICE.
class _WithComponents implements _Asn1Constraint {
  final List<_Component> _components;
  final bool _partial;
  _WithComponents(this._components, this._partial);

  @override
  _Answer test(Object? value, bool alphabet_, _Context context) {
    if (value is! Asn1Element ||
        value.kind != Asn1TypeKind.sequence &&
            value.kind != Asn1TypeKind.set &&
            value.kind != Asn1TypeKind.choice) {
      return _Answer.unknown;
    }
    final element = value;
    final isChoice = element.kind == Asn1TypeKind.choice;
    var result = _Answer.yes;
    for (final c in _components) {
      final answer = _testComponent(c, element, isChoice, context);
      if (answer == _Answer.no) {
        return _Answer.no;
      }
      if (answer == _Answer.unknown) result = _Answer.unknown;
    }
    // 51.8.9: components that are not listed must be absent.
    final extra = _partial ? null : _unlistedIn(element, isChoice);
    if (extra != null) {
      context.reason = 'the presence of $extra';
      return _Answer.no;
    }
    return result;
  }

  /// The component of the value with the given name: the chosen alternative, or a field that is
  /// not a DEFAULT left out.
  static Asn1Element? _fieldNamed(Asn1Element element, bool isChoice, String name) {
    if (isChoice) {
      return element.choice == name ? element.chosen : null;
    }
    return element.fields.find((f) => f.name == name && !f.isDefault);
  }

  /// 51.8.9: in a full specification, a component without PRESENT or ABSENT is PRESENT.
  _Presence _presenceOf(_Component c) =>
      c.presence == _Presence.any && !_partial && c.value == null ? _Presence.present : c.presence;

  /// One component of the list: its presence, then its value.
  _Answer _testComponent(_Component c, Asn1Element element, bool isChoice, _Context context) {
    final field = _fieldNamed(element, isChoice, c.name);
    final presence = _presenceOf(c);
    if (presence == _Presence.present && field == null ||
        presence == _Presence.absent && field != null) {
      context.reason =
          presence == _Presence.present ? 'the absence of ${c.name}' : 'the presence of ${c.name}';
      return _Answer.no;
    }
    if (field == null || c.value == null) {
      return _Answer.yes;
    }
    final answer = c.value!.test(_valueOf(field), false, context);
    if (answer == _Answer.no) {
      context.reason = '${context.reason ?? 'the value'} of ${c.name}';
    }
    return answer;
  }

  /// The name of a component of the value that is not in the list, or null.
  String? _unlistedIn(Asn1Element element, bool isChoice) {
    final listed = _components.map((c) => c.name).toSet();
    if (isChoice) {
      return element.choice != null && !listed.contains(element.choice) ? element.choice : null;
    }
    return element.fields.find((f) => !f.isDefault && !listed.contains(f.name))?.name;
  }
}

/// Adds the types a constraint includes for the value itself (contained subtypes), in the order
/// they are written: not those for its size or for what is inside it.
void _addContained(_Asn1Constraint? constraint, List<_Contained> found) {
  switch (constraint) {
    case _Contained():
      found.add(constraint);
    case _From():
      // The characters of a string of one character are the string.
      _addContained(constraint._inner, found);
    case _Union():
      for (final part in constraint._parts) {
        _addContained(part, found);
      }
    case _Intersection():
      for (final part in constraint._parts) {
        _addContained(part, found);
      }
    case _Except():
      _addContained(constraint._included, found);
      _addContained(constraint._excluded, found);
    case _Extensible():
      _addContained(constraint._root, found);
    default:
      break;
  }
}

/// A contained subtype: the values of another type.
class _Contained implements _Asn1Constraint {
  final String _typeName;
  final Asn1Module _module;
  _Contained(this._typeName, this._module);

  @override
  _Answer test(Object? value, bool alphabet_, _Context context) {
    final type = context.findType(_typeName, _module);
    return type == null ? _Answer.unknown : context.testType(type, value, context);
  }
}

class _Union implements _Asn1Constraint {
  final List<_Asn1Constraint> _parts;
  _Union(this._parts);

  @override
  _Answer test(Object? value, bool alphabet, _Context context) {
    var result = _Answer.no;
    String? reason;
    for (final part in _parts) {
      final answer = part.test(value, alphabet, context);
      if (answer == _Answer.yes) {
        context.reason = null;
        return _Answer.yes;
      }
      if (answer == _Answer.unknown) result = _Answer.unknown;
      reason ??= context.reason;
    }
    context.reason = _parts.length == 1 ? reason : null;
    return result;
  }
}

class _Intersection implements _Asn1Constraint {
  final List<_Asn1Constraint> _parts;
  _Intersection(this._parts);

  @override
  _Answer test(Object? value, bool alphabet, _Context context) {
    var result = _Answer.yes;
    for (final part in _parts) {
      final answer = part.test(value, alphabet, context);
      if (answer == _Answer.no) return _Answer.no;
      if (answer == _Answer.unknown) result = _Answer.unknown;
    }
    return result;
  }
}

/// "included EXCEPT excluded"; ALL EXCEPT has no included part.
class _Except implements _Asn1Constraint {
  final _Asn1Constraint? _included;
  final _Asn1Constraint _excluded;
  _Except(this._included, this._excluded);

  @override
  _Answer test(Object? value, bool alphabet, _Context context) {
    final inside = _included?.test(value, alphabet, context) ?? _Answer.yes;
    if (inside == _Answer.no) return _Answer.no;
    final outside = _excluded.test(value, alphabet, context);
    context.reason = null;
    if (outside == _Answer.yes) return _Answer.no;
    return inside == _Answer.yes && outside == _Answer.no ? _Answer.yes : _Answer.unknown;
  }
}

/// "root, ...": values outside the root may come from a later version, so they are not rejected
/// (X.680 50.4).
class _Extensible implements _Asn1Constraint {
  final _Asn1Constraint _root;
  _Extensible(this._root);

  @override
  _Answer test(Object? value, bool alphabet, _Context context) {
    final answer = _root.test(value, alphabet, context);
    context.reason = null;
    return answer == _Answer.yes ? _Answer.yes : _Answer.unknown;
  }
}

/// The value a constraint is tested against: plain for the simple types, the element itself for the
/// constructed ones.
Object? _valueOf(Asn1Element element) {
  if (element.kind == Asn1TypeKind.choice && element.choice != null && element.chosen != null) {
    return element;
  }
  switch (element.kind) {
    case Asn1TypeKind.sequence:
    case Asn1TypeKind.set:
    case Asn1TypeKind.sequenceOf:
    case Asn1TypeKind.setOf:
      return element;
    case Asn1TypeKind.time:
      return element._timeText ?? element.value;
    default:
      return element.value;
  }
}

// ---------------------------------------------------------------
// Parser.
// ---------------------------------------------------------------

class _NotUnderstood extends Error {}

/// Parses the text of Asn1Type.constraint: a series of "(...)" constraints, all of which apply, or
/// "SIZE (...)" written before OF. Text that is not understood is not interpreted.
_Asn1Constraint _parseConstraint(String text, Asn1Module module,
    Object? Function(String name, Asn1Module module) constantValue) {
  try {
    return _ConstraintParser(_tokenize(text), module, constantValue).parseAll();
  } catch (ex) {
    if (ex is _NotUnderstood || ex is Asn1SchemaException) {
      return _notInterpreted;
    }
    rethrow;
  }
}

final _maxNesting = 50;

class _ConstraintParser {
  var _pos = 0;
  var _nesting = 0;

  final List<_Token> _tokens;
  final Asn1Module _module;
  final Object? Function(String name, Asn1Module module) _constantValue;
  _ConstraintParser(this._tokens, this._module, this._constantValue);

  _Token _peek([int ahead = 0]) {
    return _tokens[math.min(_pos + ahead, _tokens.length - 1)];
  }

  _Token _next() {
    return _tokens[math.min(_pos++, _tokens.length - 1)];
  }

  bool _accept(String text) {
    if (!_peek().isText(text)) return false;
    _pos++;
    return true;
  }

  void _expect(String text) {
    if (!_accept(text)) throw _NotUnderstood();
  }

  _Asn1Constraint parseAll() {
    final List<_Asn1Constraint> all = [];
    while (_peek().kind != _TokenKind.endOfText) {
      all.add(_accept('SIZE') ? _Size(_parenthesized()) : _parenthesized());
    }
    if (all.isEmpty) throw _NotUnderstood();
    return all.length == 1 ? all[0] : _Intersection(all);
  }

  /// "(" ElementSetSpecs [ "," "..." [ "," additions ] ] [ "!" exception ] ")"
  _Asn1Constraint _parenthesized() {
    if (++_nesting > _maxNesting) throw _NotUnderstood();
    _expect('(');
    _Asn1Constraint result;
    if (_peek().isText('CONSTRAINED') ||
        _peek().isText('CONTAINING') ||
        _peek().isText('ENCODED') ||
        _peek().isText('{')) {
      // User-defined, contents and table constraints: nothing to test.
      _skipToClosing();
      result = _notInterpreted;
    } else {
      result = _elementSet();
      if (_accept(',')) {
        _expect('...');
        if (_accept(',')) _elementSet(); // additions: values of later versions
        result = _Extensible(result);
      }
      if (_peek().isText('!')) _skipToClosing(); // exception specification
    }
    _expect(')');
    _nesting--;
    return result;
  }

  void _skipToClosing() {
    var depth = 0;
    for (;;) {
      final t = _peek();
      if (t.kind == _TokenKind.endOfText) throw _NotUnderstood();
      if (t.isText('(') || t.isText('{') || t.isText('[')) {
        depth++;
      } else if (t.isText(')') && depth == 0) {
        return;
      } else if (t.isText(')') || t.isText('}') || t.isText(']')) {
        depth--;
      }
      _pos++;
    }
  }

  _Asn1Constraint _elementSet() {
    if (_accept('ALL')) {
      _expect('EXCEPT');
      return _Except(null, _elements());
    }
    final unions = [_intersections()];
    while (_accept('|') || _accept('UNION')) {
      unions.add(_intersections());
    }
    return unions.length == 1 ? unions[0] : _Union(unions);
  }

  _Asn1Constraint _intersections() {
    final parts = [_intersectionElements()];
    while (_accept('^') || _accept('INTERSECTION')) {
      parts.add(_intersectionElements());
    }
    return parts.length == 1 ? parts[0] : _Intersection(parts);
  }

  _Asn1Constraint _intersectionElements() {
    final elements = _elements();
    return _accept('EXCEPT') ? _Except(elements, _elements()) : elements;
  }

  _Asn1Constraint _elements() {
    final t = _peek();
    if (t.isText('(')) return _nestedElementSet();
    if (_accept('SIZE')) return _Size(_parenthesized());
    if (_accept('FROM')) return _From(_parenthesized());
    if (_accept('PATTERN')) {
      _next();
      return _notInterpreted;
    }
    if (_accept('WITH')) {
      if (_accept('COMPONENT')) return _WithComponent(_parenthesized());
      _expect('COMPONENTS');
      return _components();
    }
    if (_accept('INCLUDES') || _startsContainedType(t)) return _containedType();
    return _valueOrRange();
  }

  /// "(" ElementSetSpec ")"
  _Asn1Constraint _nestedElementSet() {
    if (++_nesting > _maxNesting) throw _NotUnderstood();
    _pos++;
    final inner = _elementSet();
    _expect(')');
    _nesting--;
    return inner;
  }

  /// True for the name of a type: a contained subtype written without INCLUDES.
  static bool _startsContainedType(_Token t) =>
      t.isTypeReference &&
      !t.isText('MIN') &&
      !t.isText('MAX') &&
      !t.isText('TRUE') &&
      !t.isText('FALSE');

  /// A single value, or "lower..upper" with "<" at an open bound.
  _Asn1Constraint _valueOrRange() {
    final low = _bound();
    final lowOpen = _accept('<');
    if (!_accept('..')) {
      if (lowOpen || low.unbounded || low.value == null) throw _NotUnderstood();
      return _SingleValue(low.value!);
    }
    final highOpen = _accept('<');
    final high = _bound();
    return _ValueRange(low.value, lowOpen, high.value, highOpen);
  }

  _Contained _containedType() {
    final name = _next();
    if (!name.isTypeReference) throw _NotUnderstood();
    var text = name.text;
    if (_peek().isText('.') && _peek(1).isTypeReference) {
      _pos++;
      text += '.${_next().text}';
    }
    return _Contained(text, _module);
  }

  /// "{" [ "..." "," ] name [ "(" constraint ")" ] [ PRESENT | ABSENT | OPTIONAL ] "," ... "}"
  _WithComponents _components() {
    _expect('{');
    var partial = false;
    if (_accept('...')) {
      partial = true;
      _expect(',');
    }
    final List<_Component> components = [];
    do {
      final name = _next();
      if (!name.isValueReference) throw _NotUnderstood();
      final value = _peek().isText('(') ? _parenthesized() : null;
      final presence = _accept('PRESENT')
          ? _Presence.present
          : _accept('ABSENT')
              ? _Presence.absent
              : _accept('OPTIONAL')
                  ? _Presence.optional
                  : _Presence.any;
      components.add(_Component(name.text, value, presence));
    } while (_accept(','));
    _expect('}');
    return _WithComponents(components, partial);
  }

  /// A value: a number, a string, TRUE or FALSE, an INTEGER value reference; null for MIN and MAX.
  ({_BoundValue value, bool unbounded}) _bound() {
    var t = _next();
    if (t.isText('MIN') || t.isText('MAX')) {
      return (value: null, unbounded: true);
    }
    if (t.isText('TRUE')) return (value: true, unbounded: false);
    if (t.isText('FALSE')) return (value: false, unbounded: false);
    if (t.kind == _TokenKind.cString) return (value: t.text, unbounded: false);
    var negative = false;
    if (t.isText('-')) {
      negative = true;
      t = _next();
    }
    if (t.kind == _TokenKind.number && _onlyDigits(t.text)) {
      final number = BigInt.parse(t.text);
      return (value: negative ? -number : number, unbounded: false);
    }
    if (!negative && t.isValueReference) {
      // An INTEGER value, or an OBJECT IDENTIFIER value (dotted, as the decoder gives it).
      final value = _constantValue(t.text, _module);
      if (value != null) return (value: value, unbounded: false);
    }
    throw _NotUnderstood();
  }
}

bool _onlyDigits(String text) =>
    text.isNotEmpty && text.codeUnits.every((c) => c >= 0x30 && c <= 0x39);
