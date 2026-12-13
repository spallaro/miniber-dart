// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

/// Data that is not what it should be: not valid BER, not the DER or CER that was asked for,
/// or a value that is not of the type it is read as.
class Asn1ParseException implements FormatException {
  Asn1ParseException(this.message, {this.cause});

  @override
  final String message;

  /// The error this one comes from, when there is one.
  final Object? cause;

  @override
  Object? get source => null;

  @override
  int? get offset => null;

  @override
  String toString() => 'Asn1ParseException: $message';
}

/// The data ends before the node it was holding does.
class UnexpectedEndOfStreamException extends Asn1ParseException {
  UnexpectedEndOfStreamException() : super('Unexpected end of stream.');

  @override
  String toString() => 'UnexpectedEndOfStreamException: $message';
}
