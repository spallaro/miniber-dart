// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

part of '../schema.dart';

// Splits ASN.1 text into tokens (X.680 12), skipping comments and white space.

enum _TokenKind {
  /// Type reference, value reference, keyword ("SEQUENCE", "id-pkix", "UTF8String").
  identifier,

  /// Non-negative integer.
  number,

  /// Character string: "...".
  cString,

  /// Binary string: '0101'B (the text has the digits only).
  bString,

  /// Hexadecimal string: '0AFF'H (the text has the digits only).
  hString,

  /// Symbols: ::= ... .. [[ ]] and single characters.
  symbol,
  endOfText,
}

// Characters are taken one UTF-16 unit at a time, as the .NET library takes them.
final RegExp _letterPattern = RegExp(r'^\p{L}$', unicode: true);
final RegExp _upperPattern = RegExp(r'^\p{Lu}$', unicode: true);
final RegExp _lowerPattern = RegExp(r'^\p{Ll}$', unicode: true);

/// The digits a number can have in a module.
const _maxNumberDigits = 4096;

/// The character at a position, or null past the end.
String? _charAt(String text, int index) => index >= 0 && index < text.length ? text[index] : null;

bool _matches(RegExp pattern, String? ch) {
  if (ch == null || ch.isEmpty) {
    return false;
  }
  final c = ch.codeUnitAt(0);
  // Half of a pair is no letter and no digit.
  if (c >= 0xd800 && c <= 0xdfff) {
    return false;
  }
  return pattern.hasMatch(ch);
}

bool _isLetter(String? ch) => _matches(_letterPattern, ch);

bool _isUpper(String? ch) => _matches(_upperPattern, ch);

bool _isLower(String? ch) => _matches(_lowerPattern, ch);

// The digits of ASN.1 are 0 to 9 (X.680 12.8): not the digits of other scripts.
bool _isDigit(String? ch) =>
    ch != null && ch.length == 1 && ch.codeUnitAt(0) >= 0x30 && ch.codeUnitAt(0) <= 0x39;

bool _isLetterOrDigit(String? ch) => _isLetter(ch) || _isDigit(ch);

/// What .NET takes for white space.
bool _isWhiteSpace(String? ch) {
  if (ch == null || ch.isEmpty) {
    return false;
  }
  final c = ch.codeUnitAt(0);
  return (c >= 0x09 && c <= 0x0d) ||
      c == 0x20 ||
      c == 0x85 ||
      c == 0xa0 ||
      c == 0x1680 ||
      (c >= 0x2000 && c <= 0x200a) ||
      c == 0x2028 ||
      c == 0x2029 ||
      c == 0x202f ||
      c == 0x205f ||
      c == 0x3000;
}

bool _isHexDigit(int c) =>
    (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x46) || (c >= 0x61 && c <= 0x66);

final class _Token {
  _Token(this.kind, this.text, this.line, this.column, this.firstOnLine);

  final _TokenKind kind;
  final String text;
  final int line;
  final int column;

  /// True if no other token precedes it on its line.
  final bool firstOnLine;

  bool isText(String symbolOrWord) =>
      (kind == _TokenKind.symbol || kind == _TokenKind.identifier) && text == symbolOrWord;

  /// Type references start with an upper-case letter (X.680 12.2).
  bool get isTypeReference => kind == _TokenKind.identifier && _isUpper(_charAt(text, 0));

  /// Identifiers and value references start with a lower-case letter (X.680 12.3, 12.4).
  bool get isValueReference => kind == _TokenKind.identifier && _isLower(_charAt(text, 0));

  @override
  String toString() => switch (kind) {
        _TokenKind.endOfText => 'end of text',
        _TokenKind.bString => "'$text'B",
        _TokenKind.hString => "'$text'H",
        _ => '"$text"',
      };
}

const List<String> _multiCharSymbols = ['::=', '...', '..', '[[', ']]'];

List<_Token> _tokenize(String text) => _ModuleLexer(text).run();

/// Reads the tokens of a text, keeping the position and the line it is at.
final class _ModuleLexer {
  _ModuleLexer(this._text);

  final String _text;
  final _tokens = <_Token>[];
  var _pos = 0, _line = 1, _lineStart = 0, _lastTokenLine = 0;

  // Where the token being read starts, and whether it is the first of its line.
  var _tokenLine = 0, _tokenColumn = 0;
  var _tokenFirst = false;

  /// All the tokens of the text, with the end of the text as the last one.
  List<_Token> run() {
    final text = _text;
    while (_pos < text.length) {
      final c = text[_pos];
      if (_skipBlank(c)) {
        continue;
      }
      _tokenLine = _line;
      _tokenColumn = _pos - _lineStart + 1;
      _tokenFirst = _tokenLine != _lastTokenLine;
      _lastTokenLine = _tokenLine;
      _readToken(c);
    }
    _tokens.add(_Token(_TokenKind.endOfText, '', _line, _pos - _lineStart + 1, true));
    return _tokens;
  }

  /// Notes that a line ends at the given position.
  void _newLine(int at) {
    _line++;
    _lineStart = at + 1;
  }

  /// An error at the given place of the text.
  Asn1SchemaException _error(String message, int errorLine, int errorColumn) =>
      Asn1SchemaException(message, null, errorLine, errorColumn);

  /// An error at the start of the token being read.
  Asn1SchemaException _tokenError(String message) => _error(message, _tokenLine, _tokenColumn);

  /// Adds the token being read.
  void _add(_TokenKind kind, String value) {
    _tokens.add(_Token(kind, value, _tokenLine, _tokenColumn, _tokenFirst));
  }

  /// Skips white space or a comment starting here; false if a token starts here.
  bool _skipBlank(String c) {
    if (c == '\n') {
      _newLine(_pos);
      _pos++;
      return true;
    }
    if (_isWhiteSpace(c)) {
      _pos++;
      return true;
    }
    // Comments: "--" up to the next "--" or the end of the line (12.6.3), "/* */" nested (12.6.4).
    if (c == '-' && _charAt(_text, _pos + 1) == '-') {
      _skipLineComment();
      return true;
    }
    if (c == '/' && _charAt(_text, _pos + 1) == '*') {
      _skipBlockComment();
      return true;
    }
    return false;
  }

  /// Skips a "--" comment, up to the next "--" or the end of the line.
  void _skipLineComment() {
    final text = _text;
    _pos += 2;
    while (_pos < text.length && text[_pos] != '\n') {
      if (text[_pos] == '-' && _charAt(text, _pos + 1) == '-') {
        _pos += 2;
        break;
      }
      _pos++;
    }
  }

  /// Skips a "/* */" comment, with the comments nested in it.
  void _skipBlockComment() {
    final text = _text;
    var depth = 0;
    final startLine = _line, startColumn = _pos - _lineStart + 1;
    do {
      if (_pos + 1 >= text.length) {
        throw _error('Comment not closed.', startLine, startColumn);
      }
      if (text[_pos] == '/' && text[_pos + 1] == '*') {
        depth++;
        _pos += 2;
      } else if (text[_pos] == '*' && text[_pos + 1] == '/') {
        depth--;
        _pos += 2;
      } else {
        if (text[_pos] == '\n') {
          _newLine(_pos);
        }
        _pos++;
      }
    } while (depth > 0);
  }

  /// Reads the token that starts with the given character.
  void _readToken(String c) {
    if (_isLetter(c)) {
      _readIdentifier();
    } else if (_isDigit(c)) {
      _readNumber();
    } else if (c == '"') {
      _readCharacterString();
    } else if (c == "'") {
      _readBitsOrHex();
    } else {
      _readSymbol(c);
    }
  }

  /// Identifiers and references: letter, then letters, digits and single hyphens, not ending
  /// with a hyphen.
  void _readIdentifier() {
    final text = _text;
    final start = _pos++;
    while (_pos < text.length) {
      final d = text[_pos];
      if (_isLetterOrDigit(d)) {
        _pos++;
      } else if (d == '-' &&
          _pos + 1 < text.length &&
          text[_pos + 1] != '-' &&
          _isLetterOrDigit(text[_pos + 1])) {
        _pos++;
      } else {
        break;
      }
    }
    _add(_TokenKind.identifier, text.substring(start, _pos));
  }

  /// A number: digits alone.
  void _readNumber() {
    final text = _text;
    final start = _pos;
    while (_pos < text.length && _isDigit(text[_pos])) {
      _pos++;
    }
    if (_pos - start > _maxNumberDigits) {
      // Reading a number takes a time that grows with the square of its digits.
      throw _tokenError('A number of more than $_maxNumberDigits digits is not supported.');
    }
    _add(_TokenKind.number, text.substring(start, _pos));
  }

  /// "...", with "" for a quote; may span lines (12.14).
  void _readCharacterString() {
    final text = _text;
    _pos++;
    final value = StringBuffer();
    for (;;) {
      if (_pos >= text.length) {
        throw _tokenError('String not closed.');
      }
      if (text[_pos] == '"') {
        if (_charAt(text, _pos + 1) == '"') {
          value.write('"');
          _pos += 2;
          continue;
        }
        _pos++;
        break;
      }
      if (text[_pos] == '\n') {
        _newLine(_pos);
      }
      value.write(text[_pos++]);
    }
    _add(_TokenKind.cString, value.toString());
  }

  /// 'bits'B and 'hex'H (12.10, 12.12), white space allowed inside.
  void _readBitsOrHex() {
    final text = _text;
    _pos++;
    final buffer = StringBuffer();
    while (_pos < text.length && text[_pos] != "'") {
      if (text[_pos] == '\n') {
        _newLine(_pos);
      }
      if (!_isWhiteSpace(text[_pos])) {
        buffer.write(text[_pos]);
      }
      _pos++;
    }
    if (_pos + 1 >= text.length) {
      throw _tokenError('Binary or hexadecimal string not closed.');
    }
    _pos++;
    final suffix = text[_pos++];
    final digits = buffer.toString();
    if (suffix == 'B' && digits.codeUnits.every(_isBinaryDigit)) {
      _add(_TokenKind.bString, digits);
    } else if (suffix == 'H' && digits.codeUnits.every(_isHexDigit)) {
      _add(_TokenKind.hString, digits.toUpperCase());
    } else {
      throw _tokenError('Invalid binary or hexadecimal string.');
    }
  }

  /// A symbol: one of those of more characters, or a single character.
  void _readSymbol(String c) {
    String? symbol;
    for (final s in _multiCharSymbols) {
      if (_text.startsWith(s, _pos)) {
        symbol = s;
        break;
      }
    }
    if (symbol == null) {
      if (!'{}()[],;.|^<>@!:-*&=/'.contains(c)) {
        throw _tokenError("Unexpected character '$c'.");
      }
      symbol = c;
    }
    _pos += symbol.length;
    _add(_TokenKind.symbol, symbol);
  }

  /// True for the code of "0" or "1".
  static bool _isBinaryDigit(int c) => c == 0x30 || c == 0x31;
}
