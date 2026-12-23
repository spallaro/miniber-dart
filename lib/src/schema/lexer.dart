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

List<_Token> _tokenize(String text) {
  final tokens = <_Token>[];
  var pos = 0, line = 1, lineStart = 0, lastTokenLine = 0;
  void newLine(int at) {
    line++;
    lineStart = at + 1;
  }

  Asn1SchemaException error(String message, int errorLine, int errorColumn) =>
      Asn1SchemaException(message, null, errorLine, errorColumn);

  while (pos < text.length) {
    final c = text[pos];
    // White space.
    if (c == '\n') {
      newLine(pos);
      pos++;
      continue;
    }
    if (_isWhiteSpace(c)) {
      pos++;
      continue;
    }
    // Comments: "--" up to the next "--" or the end of the line (12.6.3), "/* */" nested (12.6.4).
    if (c == '-' && _charAt(text, pos + 1) == '-') {
      pos += 2;
      while (pos < text.length && text[pos] != '\n') {
        if (text[pos] == '-' && _charAt(text, pos + 1) == '-') {
          pos += 2;
          break;
        }
        pos++;
      }
      continue;
    }
    if (c == '/' && _charAt(text, pos + 1) == '*') {
      var depth = 0;
      final startLine = line, startColumn = pos - lineStart + 1;
      do {
        if (pos + 1 >= text.length) {
          throw error('Comment not closed.', startLine, startColumn);
        }
        if (text[pos] == '/' && text[pos + 1] == '*') {
          depth++;
          pos += 2;
        } else if (text[pos] == '*' && text[pos + 1] == '/') {
          depth--;
          pos += 2;
        } else {
          if (text[pos] == '\n') {
            newLine(pos);
          }
          pos++;
        }
      } while (depth > 0);
      continue;
    }
    final tokenLine = line, tokenColumn = pos - lineStart + 1;
    final first = tokenLine != lastTokenLine;
    lastTokenLine = tokenLine;
    void add(_TokenKind kind, String value) {
      tokens.add(_Token(kind, value, tokenLine, tokenColumn, first));
    }

    // Identifiers and references: letter, then letters, digits and single hyphens, not ending
    // with a hyphen.
    if (_isLetter(c)) {
      final start = pos++;
      while (pos < text.length) {
        final d = text[pos];
        if (_isLetterOrDigit(d)) {
          pos++;
        } else if (d == '-' &&
            pos + 1 < text.length &&
            text[pos + 1] != '-' &&
            _isLetterOrDigit(text[pos + 1])) {
          pos++;
        } else {
          break;
        }
      }
      add(_TokenKind.identifier, text.substring(start, pos));
      continue;
    }
    if (_isDigit(c)) {
      final start = pos;
      while (pos < text.length && _isDigit(text[pos])) {
        pos++;
      }
      if (pos - start > _maxNumberDigits) {
        // Reading a number takes a time that grows with the square of its digits.
        throw error('A number of more than $_maxNumberDigits digits is not supported.', tokenLine,
            tokenColumn);
      }
      add(_TokenKind.number, text.substring(start, pos));
      continue;
    }
    // "...", with "" for a quote; may span lines (12.14).
    if (c == '"') {
      pos++;
      final value = StringBuffer();
      for (;;) {
        if (pos >= text.length) {
          throw error('String not closed.', tokenLine, tokenColumn);
        }
        if (text[pos] == '"') {
          if (_charAt(text, pos + 1) == '"') {
            value.write('"');
            pos += 2;
            continue;
          }
          pos++;
          break;
        }
        if (text[pos] == '\n') {
          newLine(pos);
        }
        value.write(text[pos++]);
      }
      add(_TokenKind.cString, value.toString());
      continue;
    }
    // 'bits'B and 'hex'H (12.10, 12.12), white space allowed inside.
    if (c == "'") {
      pos++;
      final buffer = StringBuffer();
      while (pos < text.length && text[pos] != "'") {
        if (text[pos] == '\n') {
          newLine(pos);
        }
        if (!_isWhiteSpace(text[pos])) {
          buffer.write(text[pos]);
        }
        pos++;
      }
      if (pos + 1 >= text.length) {
        throw error('Binary or hexadecimal string not closed.', tokenLine, tokenColumn);
      }
      pos++;
      final suffix = text[pos++];
      final digits = buffer.toString();
      if (suffix == 'B' && digits.codeUnits.every((d) => d == 0x30 || d == 0x31)) {
        add(_TokenKind.bString, digits);
      } else if (suffix == 'H' && digits.codeUnits.every(_isHexDigit)) {
        add(_TokenKind.hString, digits.toUpperCase());
      } else {
        throw error('Invalid binary or hexadecimal string.', tokenLine, tokenColumn);
      }
      continue;
    }
    String? symbol;
    for (final s in _multiCharSymbols) {
      if (text.startsWith(s, pos)) {
        symbol = s;
        break;
      }
    }
    if (symbol == null) {
      if (!'{}()[],;.|^<>@!:-*&=/'.contains(c)) {
        throw error("Unexpected character '$c'.", tokenLine, tokenColumn);
      }
      symbol = c;
    }
    pos += symbol.length;
    add(_TokenKind.symbol, symbol);
  }
  tokens.add(_Token(_TokenKind.endOfText, '', line, pos - lineStart + 1, true));
  return tokens;
}
