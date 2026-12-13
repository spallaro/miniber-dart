// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

import 'types.dart';

/// A tag: a class and a number.
final class Tag {
  /// A tag of a class with a number, which can't be negative.
  factory Tag(Classes tagClass, int number) {
    if (number < 0) {
      throw RangeError.value(number, 'number', "Tag number can't be negative.");
    }
    return Tag._(tagClass, number);
  }

  const Tag._(this.tagClass, this.number);

  /// The tag of a universal type.
  factory Tag.universal(UniversalTypes type) => Tag._(Classes.universal, type.number);

  /// `[APPLICATION number]`.
  factory Tag.application(int number) => Tag(Classes.application, number);

  /// `[number]`.
  factory Tag.context(int number) => Tag(Classes.contextSpecific, number);

  /// `[PRIVATE number]`.
  factory Tag.private(int number) => Tag(Classes.private, number);

  final Classes tagClass;
  final int number;

  static const Tag boolean = Tag._(Classes.universal, 1);
  static const Tag integer = Tag._(Classes.universal, 2);
  static const Tag bitString = Tag._(Classes.universal, 3);
  static const Tag octetString = Tag._(Classes.universal, 4);
  static const Tag asn1Null = Tag._(Classes.universal, 5);
  static const Tag objectIdentifier = Tag._(Classes.universal, 6);
  static const Tag enumerated = Tag._(Classes.universal, 10);
  static const Tag utf8String = Tag._(Classes.universal, 12);
  static const Tag sequence = Tag._(Classes.universal, 16);
  static const Tag set = Tag._(Classes.universal, 17);
  static const Tag printableString = Tag._(Classes.universal, 19);
  static const Tag ia5String = Tag._(Classes.universal, 22);
  static const Tag utcTime = Tag._(Classes.universal, 23);
  static const Tag generalizedTime = Tag._(Classes.universal, 24);
  static const Tag bmpString = Tag._(Classes.universal, 30);

  @override
  bool operator ==(Object other) =>
      other is Tag && other.tagClass == tagClass && other.number == number;

  @override
  int get hashCode => Object.hash(tagClass, number);

  /// The tag as ASN.1 writes it: `[UNIVERSAL 16]`, `[APPLICATION 1]`, `[3]`, `[PRIVATE 2]`.
  @override
  String toString() {
    switch (tagClass) {
      case Classes.universal:
        return '[UNIVERSAL $number]';
      case Classes.application:
        return '[APPLICATION $number]';
      case Classes.contextSpecific:
        return '[$number]';
      case Classes.private:
        return '[PRIVATE $number]';
    }
  }
}
