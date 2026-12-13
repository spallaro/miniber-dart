// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

/// The class of a tag (X.690 8.1.2.2).
enum Classes {
  universal(0, 'Universal'),
  application(1, 'Application'),
  contextSpecific(2, 'ContextSpecific'),
  private(3, 'Private');

  const Classes(this.value, this.label);

  /// The two bits of the identifier octet.
  final int value;

  /// The name the other MiniBer libraries give it, as messages write it.
  final String label;

  /// The class two bits stand for.
  static Classes fromValue(int value) => values[value & 3];
}

/// Whether the contents of a node are a value or other nodes (X.690 8.1.2.5).
enum ContentTypes {
  primitive(0, 'Primitive'),
  constructed(1, 'Constructed');

  const ContentTypes(this.value, this.label);

  final int value;
  final String label;
}

/// The tag numbers of the universal class (X.680 8.6).
enum UniversalTypes {
  endOfContents(0, 'EndOfContents'),
  boolean(1, 'Boolean'),
  integer(2, 'Integer'),
  bitString(3, 'BitString'),
  octetString(4, 'OctetString'),
  asn1Null(5, 'Null'),
  objectIdentifier(6, 'ObjectIdentifier'),
  objectDescriptor(7, 'ObjectDescriptor'),
  external(8, 'External'),
  real(9, 'Real'),
  enumerated(10, 'Enumerated'),
  embeddedPdv(11, 'EmbeddedPdv'),
  utf8String(12, 'Utf8String'),
  relativeOid(13, 'RelativeOid'),
  time(14, 'Time'),
  sequence(16, 'Sequence'),
  set(17, 'Set'),
  numericString(18, 'NumericString'),
  printableString(19, 'PrintableString'),
  t61String(20, 'T61String'),
  videotexString(21, 'VideotexString'),
  ia5String(22, 'IA5String'),
  utcTime(23, 'UtcTime'),
  generalizedTime(24, 'GeneralizedTime'),
  graphicString(25, 'GraphicString'),
  visibleString(26, 'VisibleString'),
  generalString(27, 'GeneralString'),
  universalString(28, 'UniversalString'),
  characterString(29, 'CharacterString'),
  bmpString(30, 'BmpString'),
  date(31, 'Date'),
  timeOfDay(32, 'TimeOfDay'),
  dateTime(33, 'DateTime'),
  duration(34, 'Duration'),
  oidIri(35, 'OidIri'),
  relativeOidIri(36, 'RelativeOidIri');

  const UniversalTypes(this.number, this.label);

  /// The tag number.
  final int number;

  /// The name the other MiniBer libraries give it, as messages write it.
  final String label;

  static final Map<int, UniversalTypes> _byNumber = {
    for (final type in values) type.number: type,
  };

  /// The universal type with a tag number, or null when there is none.
  static UniversalTypes? fromNumber(int number) => _byNumber[number];
}

/// The name of a universal type, or its number when it has no name.
String universalName(int number) => UniversalTypes.fromNumber(number)?.label ?? number.toString();

/// Whether a universal type is a string that can be written in segments (X.690 8.6, 8.7, 8.23).
bool isStringType(int number) {
  switch (number) {
    case 3: // BIT STRING
    case 4: // OCTET STRING
    case 7: // ObjectDescriptor
    case 12: // UTF8String
    case 18:
    case 19:
    case 20:
    case 21:
    case 22:
    case 23:
    case 24:
    case 25:
    case 26:
    case 27:
    case 28:
    case 30:
      return true;
    default:
      return false;
  }
}

/// The encoding rules of X.690.
enum EncodingRules {
  ber('Ber'),
  der('Der'),
  cer('Cer');

  const EncodingRules(this.label);

  final String label;
}

/// How data is decoded. They are flags: several are given together with `|`, as in
/// `DecodeOptions.requireDer | DecodeOptions.lazy`. Only [requireDer] and [requireCer] can't
/// be given together.
final class DecodeOptions {
  const DecodeOptions._(this.value);

  /// The flags as bits.
  final int value;

  /// Nothing asked: BER, everything read and copied.
  static const DecodeOptions none = DecodeOptions._(0);

  /// The data holds only tags and lengths, without contents.
  static const DecodeOptions noData = DecodeOptions._(1);

  /// The data must be DER (X.690 10 and 11).
  static const DecodeOptions requireDer = DecodeOptions._(2);

  /// The data must be CER (X.690 9 and 11).
  static const DecodeOptions requireCer = DecodeOptions._(4);

  /// With a schema: the constraints of the types are checked.
  static const DecodeOptions checkConstraints = DecodeOptions._(8);

  /// The nodes read the data where it is, without a copy of it: it must not change afterwards.
  static const DecodeOptions noCopy = DecodeOptions._(16);

  /// The inner nodes are read when they are asked for.
  static const DecodeOptions lazy = DecodeOptions._(32);

  /// These options and the others together.
  DecodeOptions operator |(DecodeOptions other) => DecodeOptions._(value | other.value);

  /// These options without the others.
  DecodeOptions without(DecodeOptions other) => DecodeOptions._(value & ~other.value);

  /// Whether all the flags of [flag] are among these.
  bool has(DecodeOptions flag) => (value & flag.value) == flag.value;

  @override
  bool operator ==(Object other) => other is DecodeOptions && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() {
    if (value == 0) {
      return 'none';
    }
    const names = [
      'noData',
      'requireDer',
      'requireCer',
      'checkConstraints',
      'noCopy',
      'lazy',
    ];
    final parts = <String>[];
    for (var i = 0; i < names.length; i++) {
      if ((value & (1 << i)) != 0) {
        parts.add(names[i]);
      }
    }
    return parts.join(' | ');
  }
}
