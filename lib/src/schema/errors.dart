// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

part of '../schema.dart';

String _position(String message, String? moduleName, int line, int column) => moduleName == null
    ? '$message (line $line, column $column)'
    : '$message (module $moduleName, line $line, column $column)';

/// An error in ASN.1 module text: syntax errors, unknown references, invalid values.
class Asn1SchemaException implements Exception {
  Asn1SchemaException(String message, this.moduleName, this.line, this.column)
      : message = _position(message, moduleName, line, column);

  /// What is wrong, and where.
  final String message;

  /// The module where the error is, if known.
  final String? moduleName;

  /// Line of the error (1 = first line of the text).
  final int line;

  /// Column of the error (1 = first character of the line).
  final int column;

  @override
  String toString() => 'Asn1SchemaException: $message';
}

/// A warning about a module: a construct MiniBer doesn't support, an import from a module that
/// was not given. Parsing goes on: unsupported types become [Asn1TypeKind.openType].
final class Asn1Diagnostic {
  Asn1Diagnostic._(this.message, this.moduleName, this.line, this.column);

  final String message;
  final String? moduleName;
  final int line;
  final int column;

  @override
  String toString() => _position(message, moduleName, line, column);
}
