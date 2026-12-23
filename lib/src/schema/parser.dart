// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

part of '../schema.dart';

/// An assignment that can't be parsed as a whole: it is skipped with a diagnostic.
final class _UnsupportedAssignment implements Exception {
  _UnsupportedAssignment(this.message, [this.moduleName, this.line = 0, this.column = 0]);

  final String message;

  // Where it is, when it is known: for what is found while a parameterized type is read again.
  final String? moduleName;
  final int line;
  final int column;
}

final RegExp _exponentPattern = RegExp(r'^[eE]-?[0-9]+$');

/// The text without the given character at its end, however many times it is there.
String _trimEnd(String text, String ch) {
  var end = text.length;
  while (end > 0 && text[end - 1] == ch) {
    end--;
  }
  return text.substring(0, end);
}

/// Recursive-descent parser of ASN.1 modules (X.680), 1988 syntax included (ANY DEFINED BY).
///
/// MACROs and parameterized assignments other than types are skipped with a diagnostic. Inside
/// types, selection types become open types, with a diagnostic. References are resolved afterwards
/// by Asn1Schema.
class _Parser {
  final List<_Token> _tokens;
  final List<Asn1Diagnostic> _diagnostics;
  var _pos = 0;
  Asn1Module? _module;

  _Parser(this._tokens, this._diagnostics);

  static List<Asn1Module> parse(String text, List<Asn1Diagnostic> diagnostics) {
    final parser = _Parser(_tokenize(text), diagnostics);
    final List<Asn1Module> modules = [];
    while (parser._peek().kind != _TokenKind.endOfText) {
      modules.add(parser._parseModule());
    }
    if (modules.isEmpty) {
      throw parser._error('No ASN.1 module found.', parser._peek());
    }
    return modules;
  }

  // ---------------------------------------------------------------
  // Tokens.
  // ---------------------------------------------------------------

  _Token _peek([int ahead = 0]) {
    return _tokens[math.min(_pos + ahead, _tokens.length - 1)];
  }

  _Token _next() {
    final t = _tokens[_pos];
    if (t.kind != _TokenKind.endOfText) _pos++;
    return t;
  }

  bool _accept(String text) {
    if (_peek().isText(text)) {
      _pos++;
      return true;
    }
    return false;
  }

  _Token _expect(String text) {
    final t = _peek();
    if (!t.isText(text)) {
      throw _error('Expected "$text", found $t.', t);
    }
    return _next();
  }

  _Token _expectIdentifier(String what) {
    final t = _peek();
    if (t.kind != _TokenKind.identifier) {
      throw _error('Expected $what, found $t.', t);
    }
    return _next();
  }

  Asn1SchemaException _error(String message, _Token at) {
    return Asn1SchemaException(message, _module?.name, at.line, at.column);
  }

  // True while a type is read only to find where it ends: nothing is reported.
  var _muted = false;

  void _warn(String message, _Token at) {
    if (!_muted) {
      _diagnostics.add(Asn1Diagnostic._(message, _module?.name, at.line, at.column));
    }
  }

  // ---------------------------------------------------------------
  // Modules.
  // ---------------------------------------------------------------

  Asn1Module _parseModule() {
    final nameToken = _expectIdentifier('a module name');
    if (!nameToken.isTypeReference) {
      throw _error('Module names start with an upper-case letter: $nameToken.', nameToken);
    }
    final module = Asn1Module._(nameToken.text, nameToken.line, nameToken.column);
    module._tokens = _tokens;
    _module = module;
    if (_peek().isText('{')) {
      module._headerOid = _parseBraces();
    }
    if (_peek().kind == _TokenKind.cString) {
      _next(); // IRI value of the module
    }
    _expect('DEFINITIONS');
    if (_peek().kind == _TokenKind.identifier && _peek(1).isText('INSTRUCTIONS')) {
      _pos += 2; // encoding reference default, e.g. XER INSTRUCTIONS
    }
    if (_accept('EXPLICIT')) {
      _expect('TAGS');
      module.tagDefault = Asn1TagDefault.explicit;
    } else if (_accept('IMPLICIT')) {
      _expect('TAGS');
      module.tagDefault = Asn1TagDefault.implicit;
    } else if (_accept('AUTOMATIC')) {
      _expect('TAGS');
      module.tagDefault = Asn1TagDefault.automatic;
    }
    if (_accept('EXTENSIBILITY')) {
      _expect('IMPLIED');
      module.extensibilityImplied = true;
    }
    _expect('::=');
    _expect('BEGIN');
    if (_accept('EXPORTS')) {
      while (!_accept(';')) {
        if (_peek().kind == _TokenKind.endOfText || _peek().isText('END')) {
          throw _error('Expected ";" at the end of EXPORTS.', _peek());
        }
        _next();
      }
    }
    if (_accept('IMPORTS')) {
      _parseImports();
    }
    while (!_peek().isText('END')) {
      if (_peek().kind == _TokenKind.endOfText) {
        throw _error('Module ${module.name} has no END.', _peek());
      }
      _parseAssignment();
    }
    _expect('END');
    _module = null;
    return module;
  }

  void _parseImports() {
    final module = _module!;
    while (!_accept(';')) {
      final List<_Token> symbols = [];
      do {
        final symbol = _expectIdentifier('an imported symbol');
        if (_peek().isText('{') && _peek(1).isText('}')) {
          _pos += 2; // parameterized reference: Name{}
        }
        symbols.add(symbol);
      } while (_accept(','));
      _expect('FROM');
      final from = _expectIdentifier('a module name');
      // AssignedIdentifier: an OID, or a value reference not followed by "," or FROM (X.680 13.13).
      Asn1Value? identifier;
      if (_peek().isText('{')) {
        identifier = _parseBraces();
      } else if (_peek().isValueReference && !_peek(1).isText(',') && !_peek(1).isText('FROM')) {
        _next();
      }
      if (_peek().isText('WITH') &&
          (_peek(1).isText('SUCCESSORS') || _peek(1).isText('DESCENDANTS'))) {
        _pos += 2;
      }
      final imported = _ImportedModule(from.text, from.line, from.column);
      imported.identifier = identifier;
      module._importedModules.add(imported);
      for (final symbol in symbols) {
        module.imports[symbol.text] = from.text;
      }
      if (_peek().kind == _TokenKind.endOfText || _peek().isText('END')) {
        throw _error('Expected ";" at the end of IMPORTS.', _peek());
      }
    }
  }

  // ---------------------------------------------------------------
  // Assignments.
  // ---------------------------------------------------------------

  void _parseAssignment() {
    final module = _module!;
    final tokens = _tokens;
    final start = _pos;
    final first = _peek();
    final pending = (String name) => module._pendingSetNames.contains(name);
    try {
      if (first.isTypeReference) {
        if (_peek(1).isText('::=')) {
          _pos += 2;
          if (_peek().isText('CLASS')) {
            Asn1Class parsed;
            try {
              parsed = _parseClass(first);
            } catch (ex) {
              if (ex is! Asn1SchemaException) rethrow;
              // A form of class definition that is not understood: the module is still read.
              _syntaxHalf = 0;
              throw _UnsupportedAssignment(
                  'Information object class ${first.text} is not supported (${_trimEnd(ex.message, '.')}): skipped.');
            }
            if (module.classes.containsKey(first.text) || module.types.containsKey(first.text)) {
              throw _error('${first.text} is defined twice.', first);
            }
            module.classes[first.text] = parsed;
            // Not a type: where it is written as one, it stands for an open type.
            module._unsupportedNames.add(first.text);
            return;
          }
          final type = _parseType();
          type.name = first.text;
          _addType(first, type);
          return;
        }
        if (_peek(1).isText('MACRO')) {
          _skipMacro(first);
          return;
        }
        if (_peek(1).isText('{')) {
          // Name { parameters } ::= Type: kept, and read where it is used.
          _pos++;
          final parameters = _parseParameters();
          if (parameters != null && _tryParameterizedObjects(first, parameters, true)) {
            return;
          }
          if (parameters != null && !_peek().isText('::=') && _isValueSetOfType(0)) {
            // Name { parameters } Type ::= { values }: a parameterized set of values of a
            // type (X.683), kept and read where it is used.
            if (module.types.containsKey(first.text) ||
                module.classes.containsKey(first.text) ||
                module._parameterized.containsKey(first.text) ||
                pending(first.text)) {
              throw _error('${first.text} is defined twice.', first);
            }
            final valueSet = _ParameterizedType(first.text, module, parameters, _pos);
            valueSet.isValueSet = true;
            valueSet.line = first.line;
            valueSet.column = first.column;
            module._parameterized[first.text] = valueSet;
            module._unsupportedNames.add(first.text); // without parameters, it is not a type
            _skipDefinition(start, () => _parseValueSetType());
            return;
          }
          if (parameters == null || !_accept('::=')) {
            _pos = start;
            throw _UnsupportedAssignment(
                'Parameterized assignment ${first.text} is not supported: skipped.');
          }
          if (_peek().isText('CLASS')) {
            // NAME { parameters } ::= CLASS { ... }: kept, and read for the objects and the
            // object sets that are of it.
            if (module.classes.containsKey(first.text) ||
                module.types.containsKey(first.text) ||
                module._parameterizedClasses.containsKey(first.text) ||
                module._parameterized.containsKey(first.text)) {
              throw _error('${first.text} is defined twice.', first);
            }
            final parameterizedClass = _ParameterizedType(first.text, module, parameters, _pos);
            parameterizedClass.line = first.line;
            parameterizedClass.column = first.column;
            module._parameterizedClasses[first.text] = parameterizedClass;
            module._unsupportedNames.add(first.text); // not a type
            _skipDefinition(start, () => _parseClass(first));
            return;
          }
          if (module.types.containsKey(first.text) ||
              module.classes.containsKey(first.text) ||
              module._parameterized.containsKey(first.text) ||
              pending(first.text)) {
            throw _error('${first.text} is defined twice.', first);
          }
          module._parameterized[first.text] =
              _ParameterizedType(first.text, module, parameters, _pos);
          module._unsupportedNames.add(first.text); // without parameters, it is not a type
          // To the end of the type: read once, with the parameters as plain names. If it is
          // not understood, that is reported where the type is used.
          _muted = true;
          try {
            _parseType();
          } catch (ex) {
            if (ex is! Asn1SchemaException) rethrow;
            _nesting = 0;
            _skipToNextAssignment(start);
          } finally {
            _muted = false;
          }
          return;
        }
        // Name GOVERNOR ::= { ... }, Name Module.GOVERNOR ::= { ... }: an object set, if the
        // governor is a class. Known when the modules are resolved.
        final after =
            _peek(1).isTypeReference && _peek(2).isText('.') && _peek(3).isTypeReference ? 4 : 2;
        if (_peek(1).isTypeReference && _peek(after).isText('::=')) {
          if (!_peek(after + 1).isText('{')) {
            throw _UnsupportedAssignment(
                'Information object (set) ${first.text} is not supported: skipped.');
          }
          if (module.types.containsKey(first.text) ||
              module.classes.containsKey(first.text) ||
              pending(first.text)) {
            throw _error('${first.text} is defined twice.', first);
          }
          final governor = _peek(after - 1).text;
          final governorModule = after == 4 ? _peek(1).text : null;
          _pos += after + 1;
          module._pendingSets.add(
              _PendingSet(first.text, governor, governorModule, _pos, first.line, first.column));
          module._pendingSetNames.add(first.text);
          module._unsupportedNames.add(first.text); // not a type either
          _skipBalanced('{', '}');
          return;
        }
        if (_peek(1).isTypeReference && _peek(2).isText('{')) {
          // Name CLASS{...} ::= { ... }: an object set of a parameterized class, if CLASS is one.
          var close = _pos + 2;
          for (var depth = 0; close < tokens.length; close++) {
            if (tokens[close].isText('{')) {
              depth++;
            } else if (tokens[close].isText('}') && --depth == 0) {
              break;
            }
          }
          if (close + 2 < tokens.length &&
              tokens[close + 1].isText('::=') &&
              tokens[close + 2].isText('{') &&
              !module.types.containsKey(first.text) &&
              !module.classes.containsKey(first.text) &&
              !pending(first.text)) {
            final set =
                _PendingSet(first.text, _peek(1).text, null, close + 2, first.line, first.column);
            set.governorArguments = _pos + 2;
            module._pendingSets.add(set);
            module._pendingSetNames.add(first.text);
            module._unsupportedNames.add(first.text);
            _pos = close + 2;
            _skipBalanced('{', '}');
            return;
          }
        }
        if (_isValueSetOfType()) {
          // Name OBJECT IDENTIFIER ::= { a | b, ... }: a set of values of a type (X.680 16.6).
          _pos++;
          final subtype = _parseValueSetType();
          subtype.name = first.text;
          _addType(first, subtype);
          return;
        }
        throw _error('Expected "::=" after $first, found ${_peek(1)}.', _peek(1));
      }
      if (first.isValueReference) {
        if (_peek(1).isText('{')) {
          // name { parameters } CLASS ::= { ... }: a parameterized object, kept and read where it is used.
          _pos++;
          final parameters = _parseParameters();
          if (parameters != null && _tryParameterizedObjects(first, parameters, false)) {
            return;
          }
          if (parameters != null && _tryParameterizedValue(first, parameters, start)) {
            return;
          }
          _pos = start;
          throw _UnsupportedAssignment(
              'Parameterized assignment ${first.text} is not supported: skipped.');
        }
        _next();
        final type = _parseType();
        _expect('::=');
        final bodyStart =
            type.kind == Asn1TypeKind.reference && type.tag == null && _peek().isText('{')
                ? _pos
                : -1;
        final value = _parseValueOrUse();
        if (module.values.containsKey(first.text)) {
          throw _error('Value ${first.text} is defined twice.', first);
        }
        final assignment = Asn1ValueAssignment._(first.text, type, value, module);
        assignment._bodyStart = bodyStart;
        module.values[first.text] = assignment;
        return;
      }
      throw _error('Expected an assignment, found $first.', first);
    } catch (_unsupported) {
      if (_unsupported is! _UnsupportedAssignment) rethrow;
      _warn(_unsupported.message, first);
      module._unsupportedNames.add(first.text);
      _skipToNextAssignment(start);
    }
  }

  /// Reads a definition that is kept as it is, only to find where it ends: nothing is reported. If
  /// it is not understood (that is reported where it is used), the next assignment is looked for.
  void _skipDefinition(int start, void Function() read) {
    final wasMuted = _muted;
    _muted = true;
    try {
      read();
    } catch (ex) {
      if (ex is Asn1SchemaException) {
        _nesting = 0;
        _syntaxHalf = 0;
        _skipToNextAssignment(start);
      } else if (ex is _UnsupportedAssignment) {
        _nesting = 0;
        _skipToNextAssignment(start);
      } else {
        rethrow;
      }
    } finally {
      _muted = wasMuted;
    }
  }

  /// After the parameters: Type "::=" value, a parameterized value. Kept as it is, and read where
  /// it is used. False (and nothing kept) if what follows is something else.
  bool _tryParameterizedValue(_Token name, List<_Parameter> parameters, int start_) {
    final module = _module!;
    final typeStart = _pos;
    final depth = _nesting;
    final wasMuted = _muted;
    _muted = true;
    try {
      _parseType();
      _expect('::=');
      _parseValueOrUse();
    } catch (ex) {
      if (ex is Asn1SchemaException || ex is _UnsupportedAssignment) {
        _nesting = depth;
        return false;
      }
      rethrow;
    } finally {
      _muted = wasMuted;
    }
    if (module._parameterizedValues.containsKey(name.text) ||
        module.values.containsKey(name.text)) {
      throw _error('${name.text} is defined twice.', name);
    }
    final kept = _ParameterizedType(name.text, module, parameters, typeStart);
    kept.line = name.line;
    kept.column = name.column;
    module._parameterizedValues[name.text] = kept;
    return true;
  }

  /// A value, or name{...}: a parameterized value with what is given for its parameters, read when
  /// the modules are resolved. Where a value stands alone: after "::=" and after DEFAULT.
  Asn1Value _parseValueOrUse() {
    final t = _peek();
    if (!t.isValueReference || !_peek(1).isText('{')) {
      return _parseValue();
    }
    _pos++;
    final use = Asn1Value._(Asn1ValueKind.identifier, t.text, t.line, t.column);
    use._argumentsStart = _pos;
    use._environment = _environment;
    _skipBalanced('{', '}');
    return use;
  }

  static _Parser _at(Asn1Module module, int start, Map<String, _Argument>? environment,
      List<Asn1Diagnostic> diagnostics) {
    final parser = _Parser(module._tokens!, diagnostics);
    parser._module = module;
    parser._pos = start;
    parser._environment = environment;
    return parser;
  }

  static Asn1Class parseClassAt(Asn1Module module, int start, String name,
      Map<String, _Argument> environment, List<Asn1Diagnostic> diagnostics) {
    final parser = _Parser._at(module, start, environment, diagnostics);
    final at = module._tokens![start];
    return parser._parseClass(_Token(_TokenKind.identifier, name, at.line, at.column, false));
  }

  /// Type "::=" value, of a parameterized value read for one of its uses.
  static ({Asn1Type type, Asn1Value value}) parseValueDefinitionAt(Asn1Module module, int start,
      Map<String, _Argument> environment, List<Asn1Diagnostic> diagnostics) {
    final parser = _Parser._at(module, start, environment, diagnostics);
    final type = parser._parseType();
    parser._expect('::=');
    return (type: type, value: parser._parseValueOrUse());
  }

  /// After the parameters: CLASS "::=" "{" ... "}", a parameterized object or object set. Kept as
  /// it is, and read where it is used. False (and nothing read) if what follows is something else.
  bool _tryParameterizedObjects(_Token name, List<_Parameter> parameters, bool isSet) {
    final module = _module!;
    final qualified = _peek().isTypeReference && _peek(1).isText('.') && _peek(2).isTypeReference;
    final after = qualified ? 3 : 1;
    if (!_peek().isTypeReference || !_peek(after).isText('::=') || !_peek(after + 1).isText('{')) {
      return false;
    }
    if (module._parameterizedObjects.containsKey(name.text) ||
        module.types.containsKey(name.text) ||
        module.values.containsKey(name.text) ||
        module.classes.containsKey(name.text)) {
      throw _error('${name.text} is defined twice.', name);
    }
    final governor = _peek(after - 1).text;
    final governorModule = qualified ? _peek().text : null;
    _pos += after + 1;
    final kept = _ParameterizedType(name.text, module, parameters, _pos);
    kept.governor = governor;
    kept.governorModule = governorModule;
    kept.isSet = isSet;
    kept.line = name.line;
    kept.column = name.column;
    module._parameterizedObjects[name.text] = kept;
    if (isSet) {
      module._unsupportedNames.add(name.text); // not a type
    }
    _skipBalanced('{', '}');
    return true;
  }

  /// True if after the name comes a type, then "::=" and "{": a value set of a built-in type.
  bool _isValueSetOfType([int skip = 1]) {
    final saved = _pos;
    final depth = _nesting;
    final wasMuted = _muted;
    _muted = true;
    try {
      _pos += skip;
      _parseType();
      return _peek().isText('::=') && _peek(1).isText('{');
    } catch (ex) {
      if (ex is Asn1SchemaException || ex is _UnsupportedAssignment) {
        return false;
      }
      rethrow;
    } finally {
      _pos = saved;
      _nesting = depth;
      _muted = wasMuted;
    }
  }

  // ---------------------------------------------------------------
  // Information object classes (X.681 9 and 10).
  // ---------------------------------------------------------------

  /// CLASS "{" field "," ... "}" [ WITH SYNTAX "{" ... "}" ]
  Asn1Class _parseClass(_Token name) {
    _expect('CLASS');
    _expect('{');
    final List<Asn1ClassField> fields = [];
    do {
      final field = _parseClassField();
      if (fields.any((f) => f.name == field.name)) {
        throw _error('Field &${field.name} is defined twice.', _peek());
      }
      fields.add(field);
    } while (_accept(','));
    _expect('}');
    List<Asn1SyntaxItem>? syntax;
    if (_accept('WITH')) {
      _expect('SYNTAX');
      _expect('{');
      syntax = _parseSyntaxItems('}');
      for (final item in _allSyntaxFields(syntax)) {
        if (fields.every((f) => f.name != item)) {
          throw _error('WITH SYNTAX names &$item, which is not a field of the class.', name);
        }
      }
    }
    return Asn1Class._(name.text, _module!, fields, syntax, name.line, name.column);
  }

  /// A field: its name says whether it holds one thing (lower case: a value or an object) or a type
  /// or a set (upper case); what follows says of what.
  Asn1ClassField _parseClassField() {
    _expect('&');
    final name = _expectIdentifier('a field name');
    final upper = _isUpper(name.text[0]);
    final field = Asn1ClassField._(name.text,
        upper ? Asn1FieldKind.type : Asn1FieldKind.fixedTypeValue, name.line, name.column);
    final ends = _peek().isText(',') ||
        _peek().isText('}') ||
        _peek().isText('OPTIONAL') ||
        _peek().isText('DEFAULT');
    if (upper && ends) {
      // &Type [OPTIONAL | DEFAULT Type]
      if (_accept('OPTIONAL')) {
        field.isOptional = true;
      } else if (_accept('DEFAULT')) {
        field.hasDefault = true;
        field.defaultType = _parseType();
      }
      return field;
    }
    if (_peek().isText('&')) {
      // The type is the one held by another field: &value &Type, &Values &Type.
      field.kind = upper ? Asn1FieldKind.variableTypeValueSet : Asn1FieldKind.variableTypeValue;
      var path = '';
      do {
        _expect('&');
        path += (path.isNotEmpty ? '.&' : '&') + _expectIdentifier('a field name').text;
      } while (_accept('.'));
      field.typeField = path;
    } else {
      // A type, or the name of a class: which one is known when the modules are resolved.
      field.kind = upper ? Asn1FieldKind.valueSet : Asn1FieldKind.fixedTypeValue;
      field.type = _parseType();
      if (!upper && _accept('UNIQUE')) {
        field.isUnique = true;
      }
    }
    if (_accept('OPTIONAL')) {
      field.isOptional = true;
    } else if (_accept('DEFAULT')) {
      field.hasDefault = true;
      if (upper) {
        // A value set or an object set: kept out of the model.
        _skipBalanced('{', '}');
      } else {
        field.defaultValue = _parseValue();
      }
    }
    return field;
  }

  // "[[" and "]]" are single tokens for the lexer (version brackets); in a WITH SYNTAX they are
  // two brackets each. This is 1 when the first half of such a token was already taken.
  var _syntaxHalf = 0;

  String _syntaxSymbol() {
    final t = _peek();
    if (t.isText('[[') || t.isText(']]')) {
      final half = t.text.substring(0, 1);
      if (_syntaxHalf == 0) {
        _syntaxHalf = 1;
      } else {
        _syntaxHalf = 0;
        _pos++;
      }
      return half;
    }
    _pos++;
    return t.kind == _TokenKind.symbol ? t.text : '';
  }

  /// The items of a WITH SYNTAX, up to the closing "}" or "]": words in capital letters and commas,
  /// &fields, and optional groups in brackets.
  List<Asn1SyntaxItem> _parseSyntaxItems(String close) {
    _enter(_peek());
    try {
      final List<Asn1SyntaxItem> items = [];
      for (;;) {
        final t = _peek();
        if (t.kind == _TokenKind.endOfText) {
          throw _error('WITH SYNTAX not closed.', t);
        }
        if (t.kind == _TokenKind.identifier) {
          if (t.text.split('').any((c) => _isLower(c))) {
            throw _error('A word of a WITH SYNTAX is in capital letters, found $t.', t);
          }
          _pos++;
          items.add(Asn1SyntaxItem._(t.text, null, null));
          continue;
        }
        final symbol = _syntaxSymbol();
        if (symbol == close) {
          if (items.isEmpty) {
            throw _error('An empty WITH SYNTAX or optional group.', t);
          }
          return items;
        }
        switch (symbol) {
          case '&':
            items.add(Asn1SyntaxItem._(null, _expectIdentifier('a field name').text, null));
            break;
          case ',':
            items.add(Asn1SyntaxItem._(',', null, null));
            break;
          case '[':
            items.add(Asn1SyntaxItem._(null, null, _parseSyntaxItems(']')));
            break;
          default:
            throw _error('Unexpected $t in a WITH SYNTAX.', t);
        }
      }
    } finally {
      _nesting--;
    }
  }

  // ---------------------------------------------------------------
  // Information objects and object sets (X.681 11 and 12). Read when the modules are resolved,
  // from the tokens of the module: the class says how an object is written.
  // ---------------------------------------------------------------

  static Asn1Object parseObjectAt(Asn1Module module, int start, String? name, Asn1Class objectClass,
      List<Asn1Diagnostic> diagnostics,
      [Map<String, _Argument>? environment]) {
    return _Parser._at(module, start, environment, diagnostics)
        ._parseObjectDefinition(name, objectClass);
  }

  static Asn1ObjectSet parseObjectSetAt(Asn1Module module, int start, String? name,
      Asn1Class objectClass, List<Asn1Diagnostic> diagnostics,
      [Map<String, _Argument>? environment]) {
    return _Parser._at(module, start, environment, diagnostics)
        ._parseObjectSetDefinition(name, objectClass);
  }

  /// "{" ... "}": the fields in the WITH SYNTAX of the class or, if it has none, as &field setting, ...
  Asn1Object _parseObjectDefinition(String? name, Asn1Class objectClass) {
    final open = _expect('{');
    _enter(open);
    try {
      final result = Asn1Object._(name, objectClass, _module!, open.line, open.column);
      if (objectClass.syntax == null || _peek().isText('&')) {
        if (!_peek().isText('}')) {
          do {
            _expect('&');
            final fieldName = _expectIdentifier('a field name');
            final field = objectClass.getField(fieldName.text);
            if (field == null) {
              throw _error('Class ${objectClass.name} has no field &${fieldName.text}.', fieldName);
            }
            _addSetting(result, field);
          } while (_accept(','));
        }
      } else {
        _parseDefinedSyntax(objectClass.syntax!, result);
      }
      _expect('}');
      final missing = objectClass.fields.find((f) => !f.canBeAbsent && result.get(f.name) == null);
      if (missing != null) {
        throw _error('Field &${missing.name} of class ${objectClass.name} is not given.', open);
      }
      return result;
    } finally {
      _nesting--;
    }
  }

  void _parseDefinedSyntax(List<Asn1SyntaxItem> items, Asn1Object result) {
    for (final item in items) {
      if (item.literal != null) {
        final t = _peek();
        if (!_isLiteral(t, item.literal!)) {
          throw _error('Expected ${item.literal}, found $t.', t);
        }
        _pos++;
      } else if (item.field != null) {
        _addSetting(result, result.objectClass.getField(item.field!)!);
      } else if (_groupStarts(item.group!)) {
        _parseDefinedSyntax(item.group!, result);
      }
    }
  }

  /// True if what comes next is the beginning of the optional group.
  bool _groupStarts(List<Asn1SyntaxItem> group) {
    for (final item in group) {
      if (item.group == null) {
        return item.literal != null ? _isLiteral(_peek(), item.literal!) : !_peek().isText('}');
      }
      if (_groupStarts(item.group!)) {
        return true;
      }
    }
    return false;
  }

  /// What an object gives for a field: a type, a value, a set in braces, an object or an object set.
  void _addSetting(Asn1Object result, Asn1ClassField field) {
    final t = _peek();
    if (result.get(field.name) != null) {
      throw _error('Field &${field.name} is given twice.', t);
    }
    final setting = Asn1FieldSetting._(field, t.line, t.column);
    switch (field.kind) {
      case Asn1FieldKind.type:
        setting.type = _parseType();
        break;
      case Asn1FieldKind.fixedTypeValue:
      case Asn1FieldKind.variableTypeValue:
        setting.value = _parseValue();
        break;
      case Asn1FieldKind.valueSet:
      case Asn1FieldKind.variableTypeValueSet:
        if (!t.isText('{')) {
          throw _error('Expected a value set in braces for &${field.name}, found $t.', t);
        }
        setting.value = _parseBraces();
        break;
      case Asn1FieldKind.object:
        if (t.isText('{')) {
          setting.object = _parseObjectDefinition(null, _classOf(field, t));
        } else {
          setting._reference = _parseObjectReference(true);
        }
        break;
      default:
        if (t.isText('{')) {
          setting.objectSet = _parseObjectSetDefinition(null, _classOf(field, t));
        } else {
          setting._reference = _parseObjectReference(false);
        }
        break;
    }
    result.settings.add(setting);
  }

  Asn1Class _classOf(Asn1ClassField field, _Token at) {
    if (field.objectClass == null) {
      throw _error('Objects of class ${field.className} are not supported.', at);
    }
    return field.objectClass!;
  }

  /// name, Module.name (an object), Name, Module.Name (an object set); with lower null, either.
  String _parseObjectReference(bool? lower, [bool fieldAllowed = false]) {
    final t = _expectIdentifier(lower == false ? 'an object set' : 'an object');
    var text = t.text;
    var last = t;
    if (t.isTypeReference && _peek().isText('.') && _peek(1).kind == _TokenKind.identifier) {
      _next();
      last = _next();
      text += '.' + last.text;
    }
    if (lower != null && last.isValueReference != lower) {
      throw _error(
          lower ? 'Expected an object, found $t.' : 'Expected an object set, found $t.', t);
    }
    if (_peek().isText('.') && !fieldAllowed) {
      throw _error('A field of $text ($text.&...) as an object or object set is not supported.', t);
    }
    return text;
  }

  /// "{" objects and object sets "}" (X.681 12): joined with "|" or UNION, "^" or INTERSECTION,
  /// EXCEPT and parentheses, with "..." for an extensible set.
  Asn1ObjectSet _parseObjectSetDefinition(String? name, Asn1Class objectClass) {
    final open = _expect('{');
    _enter(open);
    try {
      final result = Asn1ObjectSet._(name, objectClass, _module!, open.line, open.column);
      while (!_accept('}')) {
        final t = _peek();
        if (t.kind == _TokenKind.endOfText) {
          throw _error('"{" not closed.', open);
        }
        if (_accept(',')) {
          continue;
        }
        if (_accept('...')) {
          result.isExtensible = true;
          continue;
        }
        result._elements.add(_parseSetUnion(objectClass));
      }
      return result;
    } finally {
      _nesting--;
    }
  }

  _ObjectSetElement _parseSetUnion(Asn1Class objectClass) {
    if (_peek().isText('ALL') && _peek(1).isText('EXCEPT')) {
      // ALL EXCEPT elements (X.680 50.3): every object of the class, without those.
      final all = _peek();
      _pos += 2;
      final element = _ObjectSetElement();
      element.allOfClass = true;
      element.except = _parseSetElement(objectClass);
      element.line = all.line;
      element.column = all.column;
      return element;
    }
    final first = _parseSetIntersection(objectClass);
    if (!_peek().isText('|') && !_peek().isText('UNION')) {
      return first;
    }
    final parts = [first];
    while (_accept('|') || _accept('UNION')) {
      parts.add(_parseSetIntersection(objectClass));
    }
    final union = _ObjectSetElement();
    union.union = parts;
    union.line = first.line;
    union.column = first.column;
    return union;
  }

  _ObjectSetElement _parseSetIntersection(Asn1Class objectClass) {
    final first = _parseSetExclusion(objectClass);
    if (!_peek().isText('^') && !_peek().isText('INTERSECTION')) {
      return first;
    }
    final parts = [first];
    while (_accept('^') || _accept('INTERSECTION')) {
      parts.add(_parseSetExclusion(objectClass));
    }
    final intersection = _ObjectSetElement();
    intersection.intersection = parts;
    intersection.line = first.line;
    intersection.column = first.column;
    return intersection;
  }

  _ObjectSetElement _parseSetExclusion(Asn1Class objectClass) {
    final first = _parseSetElement(objectClass);
    if (!_accept('EXCEPT')) {
      return first;
    }
    final exclusion = _ObjectSetElement();
    exclusion.union = [first];
    exclusion.except = _parseSetElement(objectClass);
    exclusion.line = first.line;
    exclusion.column = first.column;
    return exclusion;
  }

  _ObjectSetElement _parseSetElement(Asn1Class objectClass) {
    final t = _peek();
    if (t.isText('(')) {
      _enter(t);
      try {
        _next();
        final inner = _parseSetUnion(objectClass);
        _expect(')');
        return inner;
      } finally {
        _nesting--;
      }
    }
    final element = _ObjectSetElement();
    element.line = t.line;
    element.column = t.column;
    final given = _environment?[t.text];
    if (t.isText('{')) {
      element.object = _parseObjectDefinition(null, objectClass);
    } else if (given != null &&
        (given.objectSet != null || given.object != null) &&
        !_peek(1).isText('.')) {
      // A parameter: the object set, or the object, given for it.
      _pos++;
      element.objectSet = given.objectSet;
      element.object = given.object;
    } else if (t.kind == _TokenKind.identifier &&
        !t.isText('EXCEPT') &&
        !t.isText('INTERSECTION') &&
        !t.isText('UNION') &&
        !t.isText('ALL')) {
      element._reference = _parseObjectReference(null, true);
      if (_peek().isText('.') && _peek(1).isText('&')) {
        // object.&field: what the object gives for a field that holds objects.
        _pos += 2;
        element.field = _expectIdentifier('a field name').text;
        if (_peek().isText('.')) {
          throw _error(
              'A field of a field (${element._reference}.&${element.field}.&...) in an object set is not supported.',
              t);
        }
      } else if (_peek().isText('{')) {
        // Name{...}: a parameterized object or object set, read when the modules are resolved.
        element._argumentsStart = _pos;
        element._environment = _environment;
        _skipBalanced('{', '}');
      }
    } else {
      throw _error('$t in an object set is not supported.', t);
    }
    return element;
  }

  // ---------------------------------------------------------------
  // Parameterized types (X.683).
  // ---------------------------------------------------------------

  // While a parameterized type is read for one of its uses: what was given for its parameters.
  Map<String, _Argument>? _environment;

  /// "{" Name | Governor ":" name, ... "}". Null if the list is not understood.
  List<_Parameter>? _parseParameters() {
    final tokens = _tokens;
    if (!_accept('{')) {
      return null;
    }
    final List<_Parameter> list = [];
    do {
      final from = _pos;
      var colon = -1;
      var depth = 0;
      for (;;) {
        final t = _peek();
        if (t.kind == _TokenKind.endOfText) {
          return null;
        }
        if (depth == 0 && (t.isText(',') || t.isText('}'))) {
          break;
        }
        if (t.isText('{') || t.isText('(')) {
          depth++;
        } else if (t.isText('}') || t.isText(')')) {
          depth--;
        } else if (depth == 0 && t.isText(':') && colon < 0) {
          colon = _pos;
        }
        _pos++;
      }
      final nameAt = _pos - 1;
      if (nameAt < from ||
          tokens[nameAt].kind != _TokenKind.identifier ||
          list.any((p) => p.name == tokens[nameAt].text)) {
        return null;
      }
      final name = tokens[nameAt].text;
      if (colon < 0) {
        if (nameAt != from) {
          return null;
        }
        list.add(_Parameter(name, false, null, null));
      } else {
        if (colon != nameAt - 1 || colon == from) {
          return null;
        }
        String? governor;
        String? governorModule;
        if (colon - from == 1 && tokens[from].isTypeReference) {
          governor = tokens[from].text;
        } else if (colon - from == 3 &&
            tokens[from].isTypeReference &&
            tokens[from + 1].isText('.') &&
            tokens[from + 2].isTypeReference) {
          governorModule = tokens[from].text;
          governor = tokens[from + 2].text;
        }
        list.add(_Parameter(name, true, governor, governorModule));
      }
    } while (_accept(','));
    return _accept('}') ? list : null;
  }

  /// "{" what is given for each parameter "}", where a parameterized type is used.
  static List<_Argument> parseArgumentsAt(
      Asn1Module module,
      int start,
      List<_Parameter> parameters,
      List<_ParameterKind> kinds,
      List<Asn1Class?> classes,
      Map<String, _Argument>? environment,
      Asn1Class? Function(String name, String? module) classOf,
      List<Asn1Diagnostic> diagnostics) {
    return _Parser._at(module, start, environment, diagnostics)
        ._parseArguments(parameters, kinds, classes, classOf);
  }

  static Asn1Type parseTypeAt(Asn1Module module, int start, Map<String, _Argument> environment,
      List<Asn1Diagnostic> diagnostics) {
    return _Parser._at(module, start, environment, diagnostics)._parseType();
  }

  List<_Argument> _parseArguments(List<_Parameter> parameters, List<_ParameterKind> kinds,
      List<Asn1Class?> classes, Asn1Class? Function(String name, String? module) classOf) {
    final open = _expect('{');
    final List<_Argument> list = [];
    for (var i = 0; i < parameters.length; i++) {
      final parameter = parameters[i];
      if (i > 0) {
        _expect(',');
      }
      final from = _pos;
      final t = _peek();
      final argument = _Argument();
      String? valueSet;
      var kind = kinds[i];
      var objectClass = classes[i];
      // Name{CLASS, CLASS:Set}: the parameter is governed by an earlier one, which stands for
      // a class. The class is the one given for it.
      final governor = parameter.governor != null && parameter.governorModule == null
          ? parameters.indexWhere((p) => p.name == parameter.governor)
          : -1;
      if (governor >= 0 && governor < i && list[governor].objectClass != null) {
        objectClass = list[governor].objectClass;
        kind = _isLower(parameter.name[0]) ? _ParameterKind.object : _ParameterKind.objectSet;
      } else if (kind == _ParameterKind.type && t.isTypeReference) {
        // A name in capital letters alone stands for a type or for a class: here a class is given.
        final qualified = _peek(1).isText('.') && _peek(2).isTypeReference;
        final after = _peek(qualified ? 3 : 1);
        if (after.isText(',') || after.isText('}')) {
          final given = classOf(qualified ? _peek(2).text : t.text, qualified ? t.text : null);
          if (given != null) {
            _pos += qualified ? 3 : 1;
            argument.objectClass = given;
            kind = _ParameterKind.classKind;
          }
        }
      }
      switch (kind) {
        case _ParameterKind.classKind:
          break;
        case _ParameterKind.type:
          argument.type = _parseType();
          break;
        case _ParameterKind.value:
          argument.value = _parseValueOrUse();
          break;
        case _ParameterKind.object:
          {
            final known = _environment?[t.text];
            if (t.isText('{')) {
              argument.object = _parseObjectDefinition(null, objectClass!);
            } else if (known != null && known.object != null) {
              _pos++;
              argument.object = known.object;
            } else {
              argument._reference = _parseObjectReference(true);
            }
            break;
          }
        case _ParameterKind.objectSet:
          if (!t.isText('{')) {
            throw _error('Expected an object set in braces for ${parameter.name}, found $t.', t);
          }
          argument.objectSet = _parseObjectSetDefinition(null, objectClass!);
          break;
        case _ParameterKind.valueSet:
          if (!t.isText('{')) {
            throw _error('Expected a set of values in braces for ${parameter.name}, found $t.', t);
          }
          valueSet = _parseConstraintText('{', '}');
          break;
        default:
          throw _error('The kind of the parameter ${parameter.name} is not supported.', open);
      }
      // An object set, without its braces: where the parameter is written, it is in braces.
      final inner = kind == _ParameterKind.objectSet ? 1 : 0;
      argument.text =
          _tokens.sublist(from + inner, _pos - inner).map((t) => _tokenText(t)).join(' ');
      if (valueSet != null) {
        // A set of values: where the parameter is written, in a constraint, it is the set in
        // parentheses.
        argument.text = '(' + valueSet.substring(1, valueSet.length - 1).trim() + ')';
      }
      list.add(argument);
    }
    if (!_peek().isText('}')) {
      throw _error('Expected ${parameters.length} parameter(s), found more.', _peek());
    }
    return list;
  }

  void _addType(_Token name, Asn1Type type) {
    final module = _module!;
    if (module.types.containsKey(name.text) ||
        module.classes.containsKey(name.text) ||
        module._parameterized.containsKey(name.text) ||
        module._pendingSetNames.contains(name.text)) {
      throw _error('Type ${name.text} is defined twice.', name);
    }
    module.types[name.text] = type;
  }

  void _skipMacro(_Token name) {
    _warn('MACRO ${name.text} is not supported: skipped.', name);
    _module!._unsupportedNames.add(name.text);
    _pos += 2;
    _expect('::=');
    _expect('BEGIN');
    while (!_peek().isText('END')) {
      if (_peek().kind == _TokenKind.endOfText) {
        throw _error('MACRO ${name.text} has no END.', name);
      }
      _next();
    }
    _next();
  }

  /// Moves to the next assignment after the one starting at start: the first token of the line
  /// holding the next "::=" at nesting level 0, or the END of the module.
  void _skipToNextAssignment(int start) {
    final tokens = _tokens;
    var depth = 0;
    var ownAssignment = -1;
    for (var i = start; i < tokens.length; i++) {
      final t = tokens[i];
      if (t.kind == _TokenKind.endOfText) {
        _pos = i;
        return;
      }
      if (t.isText('{') || t.isText('(') || t.isText('[')) {
        depth++;
      } else if (t.isText('}') || t.isText(')') || t.isText(']')) {
        depth = math.max(0, depth - 1);
      } else if (depth == 0 && t.isText('END') && ownAssignment >= 0) {
        _pos = i;
        return;
      } else if (depth == 0 && t.isText('::=')) {
        if (ownAssignment < 0) {
          ownAssignment = i;
          continue;
        }
        // Back to the start of the left side: over a parameter list, then to the line start,
        // never before the end of the assignment being skipped.
        var k = i - 1;
        if (tokens[k].isText('}')) {
          var braces = 0;
          for (; k > ownAssignment; k--) {
            if (tokens[k].isText('}')) {
              braces++;
            } else if (tokens[k].isText('{') && --braces == 0) {
              break;
            }
          }
          k--;
        }
        var lineStart = k;
        while (lineStart > ownAssignment + 1 && !tokens[lineStart].firstOnLine) {
          lineStart--;
        }
        if (tokens[lineStart].firstOnLine && lineStart > ownAssignment) {
          _pos = lineStart;
        } else {
          // Same line as the skipped assignment: "name Type ::=" or "Name ::=".
          _pos = k > ownAssignment + 1 &&
                  tokens[k].isTypeReference &&
                  tokens[k - 1].kind == _TokenKind.identifier
              ? k - 1
              : k;
        }
        // Never back into the skipped assignment, or it would be read again without end:
        // a "}" before "::=" with no "{" of its own takes k there.
        if (_pos <= ownAssignment) _pos = math.max(i - 1, ownAssignment + 1);
        return;
      }
    }
  }

  // ---------------------------------------------------------------
  // Types.
  // ---------------------------------------------------------------

  Asn1Type _newType(Asn1TypeKind kind, _Token at, [UniversalTypes? universal]) {
    final type = Asn1Type._(kind, _module!, at.line, at.column);
    type.universalType = universal;
    type._environment = _environment;
    return type;
  }

  /// Maximum nesting of types and of values: the parser is recursive, and deeper text would exhaust
  /// the stack. Real modules nest a few levels.
  static final _maxNesting = 100;

  var _nesting = 0;

  void _enter(_Token at) {
    if (++_nesting > _Parser._maxNesting) {
      throw _error('Types or values nested more than ${_Parser._maxNesting} levels.', at);
    }
  }

  Asn1Type _parseType() {
    _enter(_peek());
    try {
      return _parseTypeCore();
    } finally {
      _nesting--;
    }
  }

  Asn1Type _parseTypeCore() {
    final start = _peek();
    if (start.isText('[')) {
      final tag = _parseTag();
      Asn1TagMode? mode;
      if (_accept('IMPLICIT')) {
        mode = Asn1TagMode.implicit;
      } else if (_accept('EXPLICIT')) {
        mode = Asn1TagMode.explicit;
      }
      var inner = _parseType();
      if (inner.tag != null) {
        // [1] [2] T: our model keeps one tag per type, so wrap the inner type in a reference.
        final wrapper = _newType(Asn1TypeKind.reference, start);
        wrapper.referenceName = inner.toString();
        wrapper.target = inner;
        inner = wrapper;
      }
      inner.tag = tag;
      inner._writtenTagMode = mode;
      return inner;
    }
    final type = _parseUntaggedType();
    while (_peek().isText('(')) {
      _noteConstraint(type);
      final constraint = _parseConstraintText();
      type.constraint = type.constraint == null ? constraint : '${type.constraint} $constraint';
    }
    return type;
  }

  /// Before a constraint is taken as text: what the decoder uses of it. A table constraint,
  /// ({ObjectSet}) or ({ObjectSet}{@component}), and a contents constraint, (CONTAINING Type).
  void _noteConstraint(Asn1Type type) {
    final saved = _pos;
    final depth = _nesting;
    try {
      if (_peek(1).isText('{')) {
        _pos++;
        final start = _pos;
        _skipBalanced('{', '}');
        List<_AtReference>? components;
        if (_accept('{')) {
          // {@component, ...}: the components that identify the object (X.682 10.7).
          components = [];
          do {
            _expect('@');
            var levels = 0;
            while (_peek().kind == _TokenKind.symbol && _onlyDots(_peek().text)) {
              levels += _next().text.length;
            }
            final path = [_expectIdentifier('a component name').text];
            while (_accept('.')) {
              path.add(_expectIdentifier('a component name').text);
            }
            components.add(_AtReference(levels, path));
          } while (_accept(','));
          _expect('}');
        }
        if (_peek().isText(')')) {
          type._tableStart = start;
          type._atComponents = components;
          // The component, when it is one alone and of the same SEQUENCE or SET.
          final only = components != null && components.length == 1 ? components[0] : null;
          type.definedBy =
              only != null && only.levels <= 1 && only.path.length == 1 ? only.path[0] : null;
        }
      } else if (_peek(1).isText('CONTAINING')) {
        _pos += 2;
        final contained = _parseType();
        if (_peek().isText(')')) {
          type.contained = contained; // not with ENCODED BY: another encoding
        }
      }
    } catch (ex) {
      if (ex is! Asn1SchemaException) rethrow;
      // Kept as text only.
      _nesting = depth;
    } finally {
      _pos = saved;
    }
  }

  Tag _parseTag() {
    _expect('[');
    var tagClass = Classes.contextSpecific;
    if (_accept('UNIVERSAL')) {
      tagClass = Classes.universal;
    } else if (_accept('APPLICATION')) {
      tagClass = Classes.application;
    } else if (_accept('PRIVATE')) {
      tagClass = Classes.private;
    }
    final number = _peek();
    int value;
    if (number.kind == _TokenKind.number && _isInt32(number.text)) {
      _next();
      value = int.parse(number.text);
    } else if (number.isValueReference) {
      _next();
      final assignment = _module!.values[number.text];
      final n = assignment != null && assignment.value.kind == Asn1ValueKind.integer
          ? assignment.value.number
          : null;
      if (n == null || n < BigInt.zero || n > BigInt.from(int32Max)) {
        throw _error(
            'Tag number ${number.text} must be an INTEGER value defined before it.', number);
      }
      value = n.toInt();
    } else {
      throw _error('Expected a tag number, found $number.', number);
    }
    _expect(']');
    return Tag(tagClass, value);
  }

  Asn1Type _parseUntaggedType() {
    final t = _peek();
    if (t.kind != _TokenKind.identifier) {
      throw _error('Expected a type, found $t.', t);
    }
    switch (t.text) {
      case 'BOOLEAN':
        _next();
        return _newType(Asn1TypeKind.boolean, t, UniversalTypes.boolean);
      case 'NULL':
        _next();
        return _newType(Asn1TypeKind.asn1Null, t, UniversalTypes.asn1Null);
      case 'REAL':
        _next();
        return _newType(Asn1TypeKind.real, t, UniversalTypes.real);
      case 'EXTERNAL':
        _next();
        return _newType(Asn1TypeKind.other, t, UniversalTypes.external);
      case 'RELATIVE-OID':
        _next();
        return _newType(Asn1TypeKind.relativeOid, t, UniversalTypes.relativeOid);
      case 'OID-IRI':
        _next();
        return _newType(Asn1TypeKind.other, t, UniversalTypes.oidIri);
      case 'RELATIVE-OID-IRI':
        _next();
        return _newType(Asn1TypeKind.other, t, UniversalTypes.relativeOidIri);
      case 'INTEGER':
        {
          _next();
          final type = _newType(Asn1TypeKind.integer, t, UniversalTypes.integer);
          if (_peek().isText('{')) type.namedNumbers = _parseNamedNumbers(false, type);
          return type;
        }
      case 'ENUMERATED':
        {
          _next();
          final type = _newType(Asn1TypeKind.enumerated, t, UniversalTypes.enumerated);
          type.namedNumbers = _parseNamedNumbers(true, type);
          return type;
        }
      case 'BIT':
        {
          _next();
          _expect('STRING');
          final type = _newType(Asn1TypeKind.bitString, t, UniversalTypes.bitString);
          if (_peek().isText('{')) type.namedNumbers = _parseNamedNumbers(false, type);
          return type;
        }
      case 'OCTET':
        _next();
        _expect('STRING');
        return _newType(Asn1TypeKind.octetString, t, UniversalTypes.octetString);
      case 'OBJECT':
        _next();
        _expect('IDENTIFIER');
        return _newType(Asn1TypeKind.objectIdentifier, t, UniversalTypes.objectIdentifier);
      case 'EMBEDDED':
        _next();
        _expect('PDV');
        return _newType(Asn1TypeKind.other, t, UniversalTypes.embeddedPdv);
      case 'CHARACTER':
        _next();
        _expect('STRING');
        return _newType(Asn1TypeKind.other, t, UniversalTypes.characterString);
      case 'SEQUENCE':
      case 'SET':
        {
          _next();
          final sequence = t.text == 'SEQUENCE';
          if (_peek().isText('{')) {
            final type = _newType(sequence ? Asn1TypeKind.sequence : Asn1TypeKind.set, t,
                sequence ? UniversalTypes.sequence : UniversalTypes.set);
            _parseComponents(type, false);
            return type;
          }
          // SEQUENCE OF, SEQUENCE SIZE (...) OF, SEQUENCE (SIZE (...)) OF.
          String? constraint;
          if (_accept('SIZE')) {
            constraint = 'SIZE ' + _parseConstraintText();
          } else if (_peek().isText('(')) {
            constraint = _parseConstraintText();
          }
          _expect('OF');
          final of = _newType(sequence ? Asn1TypeKind.sequenceOf : Asn1TypeKind.setOf, t,
              sequence ? UniversalTypes.sequence : UniversalTypes.set);
          of.constraint = constraint;
          if (_peek().isValueReference) {
            of.elementName = _next().text;
          }
          of.elementType = _parseType();
          return of;
        }
      case 'CHOICE':
        {
          _next();
          final type = _newType(Asn1TypeKind.choice, t);
          _parseComponents(type, true);
          return type;
        }
      case 'ANY':
        {
          _next();
          final type = _newType(Asn1TypeKind.any, t);
          if (_accept('DEFINED')) {
            _expect('BY');
            type.definedBy = _expectIdentifier('a component name').text;
          }
          return type;
        }
      case 'INSTANCE':
        {
          _next();
          _expect('OF');
          // The class, written as a type would be. INSTANCE OF INSTANCE OF ... is a level each time.
          _enter(t);
          final Asn1Type named;
          try {
            named = _parseUntaggedType();
          } finally {
            _nesting--;
          }
          if (named.kind != Asn1TypeKind.reference ||
              named.target != null ||
              named._classReference != null) {
            // INSTANCE OF INTEGER, INSTANCE OF SEQUENCE { ... }: X.681 annex C wants a class.
            throw _error('INSTANCE OF needs an information object class: $named is a type.', t);
          }
          // X.681 annex C: INSTANCE OF CLASS is
          // [UNIVERSAL 8] IMPLICIT SEQUENCE { type-id CLASS.&id, value [0] EXPLICIT CLASS.&Type },
          // and a table constraint on it is on both components, the value identified by type-id.
          final field = (String path) {
            final type = _newType(Asn1TypeKind.openType, t);
            type._classReference = named.referenceName;
            type._classModule = named.referenceModule;
            type._classFieldPath = path;
            type._classArgumentsStart = named._argumentsStart; // INSTANCE OF CLASS{...}
            type._instanceOf = named.toString();
            return type;
          };
          final id = field('&id');
          final value = field('&Type');
          value.tag = Tag.context(0);
          value._writtenTagMode = Asn1TagMode.explicit;
          if (_peek().isText('(') && _peek(1).isText('{')) {
            id._tableStart = value._tableStart = _pos + 1;
            value.definedBy = 'type-id';
            value._atComponents = [
              _AtReference(1, ['type-id'])
            ];
          }
          final instance = _newType(Asn1TypeKind.sequence, t, UniversalTypes.sequence);
          instance._parsedComponents
              .add(Asn1Component._('type-id', id, false, null, false, t.line, t.column));
          instance._parsedComponents
              .add(Asn1Component._('value', value, false, null, false, t.line, t.column));
          instance.tag = Tag.universal(UniversalTypes.external);
          instance._writtenTagMode = Asn1TagMode.implicit;
          return instance;
        }
      case 'CLASS':
        throw _UnsupportedAssignment('Information object classes are not supported: skipped.',
            _module?.name, t.line, t.column);
      default:
        break;
    }
    if (t.isValueReference && _peek(1).isText('<')) {
      // Selection type: identifier < Type (X.680 30). The type of that alternative of the
      // CHOICE, known when the modules are resolved.
      _next();
      _next();
      final choice = _parseType();
      final selected = _newType(Asn1TypeKind.reference, t);
      selected.referenceName = '${t.text} < $choice';
      selected._selection = t.text;
      selected._selectionOf = choice;
      return selected;
    }
    if (!t.isTypeReference) {
      throw _error('Expected a type, found $t.', t);
    }
    _next();
    // CLASS.&field, CLASS.&field.&field...
    if (_peek().isText('.') && _peek(1).isText('&')) {
      var path = '';
      while (_peek().isText('.') && _peek(1).isText('&')) {
        _pos += 2;
        path += (path.isNotEmpty ? '.&' : '&') + _expectIdentifier('a field name').text;
      }
      // What it is, is known when the modules are resolved: the type of the field, or an open type.
      final fieldType = _newType(Asn1TypeKind.openType, t);
      fieldType._classReference = t.text;
      fieldType._classFieldPath = path;
      return fieldType;
    }
    final reference = _newType(Asn1TypeKind.reference, t);
    reference.referenceName = t.text;
    final given = _environment?[t.text];
    if (given != null && given.type != null && !_peek().isText('.')) {
      // A parameter: the type given for it.
      reference.referenceName = given.text;
      reference.target = given.type;
      return reference;
    }
    if (_peek().isText('.') && _peek(1).isTypeReference) {
      // Module.Type
      _next();
      reference.referenceModule = t.text;
      reference.referenceName = _next().text;
    }
    if (_peek().isText('{')) {
      // Name{...}: read when the modules are resolved, and the parameterized type is known.
      reference._argumentsStart = _pos;
      _skipBalanced('{', '}');
      if (_peek().isText('.') && _peek(1).isText('&')) {
        // CLASS{...}.&field: a field of a parameterized class, with what is given for its
        // parameters.
        var path = '';
        while (_peek().isText('.') && _peek(1).isText('&')) {
          _pos += 2;
          path += (path.isNotEmpty ? '.&' : '&') + _expectIdentifier('a field name').text;
        }
        final ofInstance = _newType(Asn1TypeKind.openType, t);
        ofInstance._classReference = reference.referenceName;
        ofInstance._classModule = reference.referenceModule;
        ofInstance._classFieldPath = path;
        ofInstance._classArgumentsStart = reference._argumentsStart;
        return ofInstance;
      }
    }
    return reference;
  }

  void _parseComponents(Asn1Type type, bool choice) {
    _expect('{');
    if (_accept('}')) {
      return;
    }
    var markers = 0;
    for (;;) {
      final t = _peek();
      if (t.isText('...')) {
        _next();
        markers++;
        type.isExtensible = true;
        if (_accept('!')) _skipExceptionSpec();
      } else if (t.isText('[[')) {
        _next();
        if (_peek().kind == _TokenKind.number && _peek(1).isText(':')) _pos += 2; // version
        do {
          type._parsedComponents.add(_parseComponent(choice, true));
        } while (_accept(','));
        _expect(']]');
      } else {
        type._parsedComponents.add(_parseComponent(choice, markers == 1));
      }
      if (_accept(',')) continue;
      _expect('}');
      _nameUnnamed(type._parsedComponents);
      return;
    }
  }

  Asn1Component _parseComponent(bool choice, bool isExtension) {
    final t = _peek();
    if (!choice && t.isText('COMPONENTS')) {
      _next();
      _expect('OF');
      final of = _parseType();
      final included = Asn1Component._('', of, false, null, isExtension, t.line, t.column);
      included._componentsOf = of;
      return included;
    }
    // 1988 syntax allowed components without a name: SEQUENCE { INTEGER, BOOLEAN }.
    var name = '';
    if (t.isValueReference && !_peek(1).isText('<')) {
      name = _next().text;
    }
    final type = _parseType();
    var optional = false;
    Asn1Value? defaultValue;
    if (!choice) {
      if (_accept('OPTIONAL')) {
        optional = true;
      } else if (_accept('DEFAULT')) {
        defaultValue = _parseValueOrUse();
      }
    }
    return Asn1Component._(name, type, optional, defaultValue, isExtension, t.line, t.column);
  }

  List<Asn1NamedNumber> _parseNamedNumbers(bool enumerated, Asn1Type type) {
    final List<Asn1NamedNumber> list = [];
    _expect('{');
    var markers = 0;
    for (;;) {
      final t = _peek();
      if (enumerated && t.isText('...')) {
        _next();
        markers++;
        type.isExtensible = true;
        if (_accept('!')) _skipExceptionSpec();
      } else {
        final name = _expectIdentifier('a name');
        Asn1Value? value;
        if (_accept('(')) {
          value = _parseSignedNumberOrReference();
          _expect(')');
        } else if (!enumerated) {
          throw _error('Expected "(" and a number after $name.', _peek());
        }
        list.add(Asn1NamedNumber._(name.text, value, markers == 1));
      }
      if (_accept(',')) continue;
      _expect('}');
      return list;
    }
  }

  /// X.680 12.9: after a number, a fraction and an exponent written right after it (3.14, 1.5E3,
  /// 2E-3) make a real number. A "." or a name that is apart from the number is something else.
  Asn1Value _parseRealNumber(Asn1Value integer) {
    var text = integer.text;
    var column = integer.column + text.length;
    final follows = (_Token token) => token.line == integer.line && token.column == column;
    final dot = _peek();
    final digits = _peek(1);
    if (dot.kind == _TokenKind.symbol &&
        dot.text == '.' &&
        follows(dot) &&
        digits.kind == _TokenKind.number &&
        digits.line == integer.line &&
        digits.column == column + 1) {
      _next();
      _next();
      text += '.' + digits.text;
      column += 1 + digits.text.length;
    }
    final exponent = _peek();
    if (exponent.kind == _TokenKind.identifier &&
        follows(exponent) &&
        _exponentPattern.hasMatch(exponent.text)) {
      text += _next().text;
    }
    return text.length == integer.text.length
        ? integer
        : Asn1Value._(Asn1ValueKind.real, text, integer.line, integer.column);
  }

  Asn1Value _parseSignedNumberOrReference() {
    final t = _peek();
    if (t.isText('-') && _peek(1).kind == _TokenKind.number) {
      _next();
      final n = _next();
      final negative = Asn1Value._(Asn1ValueKind.integer, '-' + n.text, t.line, t.column);
      negative.number = -BigInt.parse(n.text);
      return negative;
    }
    if (t.kind == _TokenKind.number) {
      _next();
      final number = Asn1Value._(Asn1ValueKind.integer, t.text, t.line, t.column);
      number.number = BigInt.parse(t.text);
      return number;
    }
    if (t.isValueReference) {
      _next();
      return Asn1Value._(Asn1ValueKind.identifier, t.text, t.line, t.column);
    }
    throw _error('Expected a number, found $t.', t);
  }

  /// Type "::=" "{" values "}" (X.680 16.6): the type whose values are those of the set, which is
  /// the type with the set as a constraint.
  Asn1Type _parseValueSetType() {
    var type = _parseType();
    _expect('::=');
    final set = _parseConstraintText('{', '}');
    final constraint = '(' + set.substring(1, set.length - 1).trim() + ')';
    if (type.name != null ||
        type.constraint != null ||
        type.kind == Asn1TypeKind.reference && type.target != null) {
      // Already a type with a name, or with a constraint of its own: the set is on a reference to it.
      final wrapper = _newType(Asn1TypeKind.reference, _peek());
      wrapper.referenceName = type.toString();
      wrapper.target = type;
      type = wrapper;
    }
    type.constraint = constraint;
    return type;
  }

  static Asn1Type parseValueSetTypeAt(
      Asn1Module module, int start, List<Asn1Diagnostic> diagnostics,
      [Map<String, _Argument>? environment]) {
    return _Parser._at(module, start, environment, diagnostics)._parseValueSetType();
  }

  /// "(" ... ")" with nested parentheses, returned as text (tokens separated by spaces).
  String _parseConstraintText([String opening = '(', String closing = ')']) {
    final open = _expect(opening);
    var sb = opening;
    var depth = 1;
    var previous = open;
    while (depth > 0) {
      final t = _next();
      if (t.kind == _TokenKind.endOfText) {
        throw _error('Constraint not closed.', open);
      }
      if (t.isText(opening)) {
        depth++;
      } else if (t.isText(closing)) {
        depth--;
      }
      // Spaces between tokens, except: after "(", before ")" and ",", around "..", after a
      // unary minus.
      final before = sb.length >= 2 ? sb[sb.length - 2] : '';
      final unaryMinus = previous.isText('-') && (before == '(' || before == '.' || before == ' ');
      final space = !previous.isText('(') &&
          !t.isText(')') &&
          !t.isText(',') &&
          !t.isText('..') &&
          !previous.isText('..') &&
          !unaryMinus;
      if (space) sb += ' ';
      sb += _tokenText(t);
      previous = t;
    }
    return sb;
  }

  /// A token as it is written; for a parameter, what was given for it.
  String _tokenText(_Token t) {
    switch (t.kind) {
      case _TokenKind.cString:
        return '"${t.text}"';
      case _TokenKind.bString:
        return '\'${t.text}\'B';
      case _TokenKind.hString:
        return '\'${t.text}\'H';
      case _TokenKind.identifier:
        return _environment?[t.text]?.text ?? t.text;
      default:
        return t.text;
    }
  }

  void _skipBalanced(String open, String close) {
    final start = _expect(open);
    var depth = 1;
    while (depth > 0) {
      final t = _next();
      if (t.kind == _TokenKind.endOfText) throw _error('"$open" not closed.', start);
      if (t.isText(open)) {
        depth++;
      } else if (t.isText(close)) {
        depth--;
      }
    }
  }

  /// Exception specification after "!": skipped up to the next "," or "}" at the same level.
  void _skipExceptionSpec() {
    var depth = 0;
    for (;;) {
      final t = _peek();
      if (t.kind == _TokenKind.endOfText) return;
      if (depth == 0 && (t.isText(',') || t.isText('}'))) return;
      if (t.isText('{') || t.isText('(')) {
        depth++;
      } else if (t.isText('}') || t.isText(')')) {
        depth--;
      }
      _next();
    }
  }

  // ---------------------------------------------------------------
  // Values.
  // ---------------------------------------------------------------

  Asn1Value _parseValue() {
    _enter(_peek());
    try {
      return _parseValueCore();
    } finally {
      _nesting--;
    }
  }

  Asn1Value _parseValueCore() {
    final t = _peek();
    switch (t.kind) {
      case _TokenKind.number:
        return _parseRealNumber(_parseSignedNumberOrReference());
      case _TokenKind.cString:
        _next();
        return Asn1Value._(Asn1ValueKind.string, t.text, t.line, t.column);
      case _TokenKind.bString:
        _next();
        return Asn1Value._(Asn1ValueKind.binaryString, t.text, t.line, t.column);
      case _TokenKind.hString:
        _next();
        return Asn1Value._(Asn1ValueKind.hexString, t.text, t.line, t.column);
      case _TokenKind.symbol:
        if (t.isText('-') && _peek(1).kind == _TokenKind.number) {
          return _parseRealNumber(_parseSignedNumberOrReference());
        }
        if (t.isText('{')) {
          return _parseBraces();
        }
        break;
      case _TokenKind.identifier:
        {
          _next();
          final given = _environment?[t.text];
          if (given != null && given.value != null) {
            return given.value!; // a parameter: the value given for it
          }
          switch (t.text) {
            case 'TRUE':
            case 'FALSE':
              return Asn1Value._(Asn1ValueKind.boolean, t.text, t.line, t.column);
            case 'NULL':
              return Asn1Value._(Asn1ValueKind.asn1Null, t.text, t.line, t.column);
            case 'MIN':
            case 'MAX':
            case 'PLUS-INFINITY':
            case 'MINUS-INFINITY':
              return Asn1Value._(Asn1ValueKind.special, t.text, t.line, t.column);
            default:
              break;
          }
          if (_peek().isText(':')) {
            _next();
            final chosen = _parseValue();
            final choice = Asn1Value._(Asn1ValueKind.choice, t.text, t.line, t.column);
            choice.elements = [chosen];
            return choice;
          }
          if (t.isTypeReference && _peek().isText('.') && _peek(1).isValueReference) {
            _next();
            final name = _next();
            return Asn1Value._(
                Asn1ValueKind.identifier, '${t.text}.${name.text}', t.line, t.column);
          }
          return Asn1Value._(Asn1ValueKind.identifier, t.text, t.line, t.column);
        }
      default:
        break;
    }
    throw _error('Expected a value, found $t.', t);
  }

  /// { ... }: OBJECT IDENTIFIER components (numbers, name(number), references), named values, bit
  /// names, nested braces. Unknown symbols (object sets) are kept as Special values.
  Asn1Value _parseBraces() {
    final at = _pos;
    final open = _expect('{');
    final List<Asn1Value> elements = [];
    while (!_accept('}')) {
      final t = _peek();
      if (t.kind == _TokenKind.endOfText) {
        throw _error('"{" not closed.', open);
      }
      if (_accept(',')) continue;
      if (t.kind == _TokenKind.identifier &&
          _peek(1).isText('(') &&
          (_peek(2).kind == _TokenKind.number || _peek(2).isValueReference) &&
          _peek(3).isText(')')) {
        // name(number) in an OBJECT IDENTIFIER.
        _next();
        _next();
        final n = _next();
        _next();
        final value = Asn1Value._(Asn1ValueKind.identifier, t.text, t.line, t.column);
        if (n.kind == _TokenKind.number) {
          value._writtenNumber = BigInt.parse(n.text);
          value.number = value._writtenNumber;
        } else {
          value.elements = [Asn1Value._(Asn1ValueKind.identifier, n.text, n.line, n.column)];
        }
        elements.add(value);
        continue;
      }
      if (t.kind == _TokenKind.symbol &&
          !t.isText('{') &&
          !(t.isText('-') && _peek(1).kind == _TokenKind.number)) {
        _next();
        elements.add(Asn1Value._(Asn1ValueKind.special, t.text, t.line, t.column));
        continue;
      }
      elements.add(_parseValue());
    }
    final braces = Asn1Value._(Asn1ValueKind.braces, '', open.line, open.column);
    braces.elements = elements;
    braces._bracesStart = at;
    braces._environment = _environment;
    return braces;
  }
}

List<String> _allSyntaxFields(List<Asn1SyntaxItem> items) {
  final List<String> names = [];
  for (final item in items) {
    if (item.field != null) names.add(item.field!);
    if (item.group != null) names.addAll(_allSyntaxFields(item.group!));
  }
  return names;
}

bool _isLiteral(_Token t, String literal) {
  return (t.kind == _TokenKind.identifier || t.kind == _TokenKind.symbol) && t.text == literal;
}

bool _onlyDots(String text) => text.isNotEmpty && text.codeUnits.every((c) => c == 0x2e);

/// True for digits alone that make a number up to 2^31 - 1.
bool _isInt32(String text) =>
    text.isNotEmpty &&
    text.codeUnits.every((c) => c >= 0x30 && c <= 0x39) &&
    BigInt.parse(text) <= BigInt.from(int32Max);

/// A type can have one component without a name, which is told apart by having none. The others take the
/// name of their type with a small initial (Time: time; INTEGER: integer), and a number if another
/// component has that name: so every component can be given, and found.
void _nameUnnamed(List<Asn1Component> components) {
  var first = true;
  // The names taken, and for each name given here the next number to try: found once, not
  // looked for again among all the components for each one.
  Set<String>? names;
  Map<String, int>? next;
  for (final c in components) {
    if (c.name.isNotEmpty || c._componentsOf != null) continue;
    if (first) {
      first = false;
      continue;
    }
    names ??= {for (final x in components) x.name};
    next ??= {};
    var typeName = c.type.referenceName ?? c.type.kind.label;
    typeName = typeName.substring(typeName.lastIndexOf('.') + 1);
    final baseName = typeName[0].toLowerCase() + typeName.substring(1);
    var name = baseName;
    var n = next[baseName] ?? 2;
    for (; names.contains(name); n++) {
      name = '$baseName$n';
    }
    next[baseName] = n;
    c._name = name;
    names.add(name);
  }
}
