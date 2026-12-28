// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

part of 'tree.dart';

/// A node of ASN.1 data: a tag, a length and contents, which are a value or other nodes.
///
/// Nodes come from [decode], or are built with the constructors of this class, and are written
/// with [encode]. A node doesn't change: [withContents], [withNodes], [implicit] and [explicit]
/// give another node.
final class Node {
  Node._();

  int _tagNumber = 0;
  Classes _tagClass = Classes.universal;
  ContentTypes _contentType = ContentTypes.primitive;
  int _offset = 0;
  int _length = 0;
  bool _indefiniteLength = false;
  // Decoded with DecodeOptions.noData: the data had only tags and lengths.
  bool _noData = false;
  // Built as a SET OF: its components are put in the order of their encodings.
  bool _isSetOf = false;
  // The universal type of a node that had an implicit tag put on it.
  int? _implicitBaseType;

  // The inner nodes; or, for a node decoded with DecodeOptions.lazy whose inner nodes have not
  // been read yet, what reads them (the same object for all the nodes of a decode that are at
  // the same depth: a node is no larger for it).
  Object? _inner;

  // Identifier and length octets of a decoded node stay in the decoded buffer: the arrays are
  // made only when asked for. So are the contents.
  Uint8List? _identifier;
  Uint8List? _lengthBytes;
  Uint8List? _headerSource;
  int _headerStart = 0;
  int _identifierCount = 0;
  int _lengthCount = 0;
  Uint8List? _contentBytes;
  Uint8List? _source;
  int _contentsStart = 0;
  int _contentsLength = 0;

  /// The number of the tag.
  int get tagNumber => _tagNumber;

  /// The class of the tag.
  Classes get tagClass => _tagClass;

  /// The tag: class and number.
  Tag get tag => Tag(_tagClass, _tagNumber);

  /// Whether the contents are a value or other nodes.
  ContentTypes get contentType => _contentType;

  /// Whether the contents are other nodes.
  bool get isConstructed => _contentType == ContentTypes.constructed;

  /// The inner nodes, or null when there are none.
  ///
  /// For a node decoded with [DecodeOptions.lazy] they are read the first time they are asked
  /// for: data that is not valid throws then what decoding without the option throws at once.
  Nodes? get nodes {
    final inner = _inner;
    if (inner is _LazyLevel) {
      // Nothing is kept of contents that are not valid: asking again throws again.
      final read = inner.readInner(_contentsStart, _contentsLength);
      _inner = read;
      return read;
    }
    return inner as Nodes?;
  }

  /// Where the node begins in the decoded data.
  int get offset => _offset;

  /// The number of content octets.
  int get length => _length;

  /// Whether the length was written in the indefinite form.
  bool get indefiniteLength => _indefiniteLength;

  /// The octets of the tag, as they were read or as DER writes them.
  Uint8List? get identifierOctets {
    final source = _headerSource;
    if (_identifier == null && source != null) {
      _identifier = source.sublist(_headerStart, _headerStart + _identifierCount);
    }
    return _identifier;
  }

  /// The octets of the length, as they were read or as DER writes them.
  Uint8List? get lengthOctets {
    final source = _headerSource;
    if (_lengthBytes == null && source != null) {
      final start = _headerStart + _identifierCount;
      _lengthBytes = source.sublist(start, start + _lengthCount);
    }
    return _lengthBytes;
  }

  /// The content octets.
  Uint8List? get contents {
    final source = _source;
    if (_contentBytes == null && source != null) {
      _contentBytes = source.sublist(_contentsStart, _contentsStart + _contentsLength);
    }
    return _contentBytes;
  }

  // ---------------------------------------------------------------
  // What the other parts of the library set and ask.
  // ---------------------------------------------------------------

  // The content octets where they are, without a copy: only to read them.
  Uint8List get _view {
    final bytes = _contentBytes;
    if (bytes != null) {
      return bytes;
    }
    final source = _source;
    return source == null
        ? noBytes()
        : Uint8List.sublistView(source, _contentsStart, _contentsStart + _contentsLength);
  }

  void _setHeader(Uint8List data, int start, int identifierOctetCount, int lengthOctetCount) {
    _headerSource = data;
    _headerStart = start;
    _identifierCount = identifierOctetCount;
    _lengthCount = lengthOctetCount;
    _identifier = null;
    _lengthBytes = null;
  }

  void _setOctets(Uint8List identifier, Uint8List? length) {
    _identifier = identifier;
    _lengthBytes = length;
  }

  void _setContentsRange(Uint8List data, int start, int length) {
    _contentBytes = null;
    _source = data;
    _contentsStart = start;
    _contentsLength = length;
  }

  void _setContents(Uint8List? contents) {
    _contentBytes = contents;
    _source = null;
  }

  bool get _isDecoded => _headerSource != null;

  int get _identifierOctetCount =>
      _identifier?.length ?? (_headerSource != null ? _identifierCount : 0);

  int get _lengthOctetCount => _lengthBytes?.length ?? (_headerSource != null ? _lengthCount : 0);

  int _identifierOctetAt(int index) =>
      _identifier != null ? _identifier![index] : _headerSource![_headerStart + index];

  int _lengthOctetAt(int index) => _lengthBytes != null
      ? _lengthBytes![index]
      : _headerSource![_headerStart + _identifierCount + index];

  int get _headerLength => _identifierOctetCount + _lengthOctetCount;

  int? get _effectiveUniversalType =>
      _tagClass == Classes.universal ? _tagNumber : _implicitBaseType;

  Asn1ParseException _error(String message) =>
      Asn1ParseException('${message[0].toUpperCase()}${message.substring(1)} (offset $_offset).');

  /// The node in a line: tag number, identifier octets, class, content type and length.
  @override
  String toString() {
    final octets = identifierOctets;
    return '0x${hex2(_tagNumber)} (${octets == null ? '' : hexOf(octets)}): '
        'Class=${_tagClass.label}, ContentType=${_contentType.label}, Length=$_length';
  }

  /// The contents read as nodes, or null when they are not nodes: some values hold a whole
  /// encoding (the contents of an OCTET STRING, of a BIT STRING), and this reads it.
  ///
  /// [maxDepth] and [maxNodes] are the limits of [decode], for the nodes read here: those the
  /// contents are made of are level 1. The limits of the decode the node came from are not
  /// known here: give them again. Contents beyond the limits are not nodes: null.
  Nodes? tryParseSubNodes(
      [DecodeOptions options = DecodeOptions.none,
      int maxDepth = defaultMaxDepth,
      int maxNodes = noNodeLimit]) {
    try {
      // A decoded node: its contents are read where they are, in the buffer the node already
      // refers to, without copying them again.
      final source = _source;
      if (source != null) {
        return _readNodes(source, _contentsStart, _contentsLength, _offset + _headerLength,
            options | DecodeOptions.noCopy, maxDepth, maxNodes);
      }
      final bytes = contents ?? noBytes();
      return _readNodes(
          bytes, 0, bytes.length, _offset + _headerLength, options, maxDepth, maxNodes);
    } on Asn1ParseException {
      // The contents are not TLVs: that is the answer. Errors of the caller (invalid options)
      // are not caught.
      return null;
    }
  }

  /// The node encoded, with DER when no rules are given.
  Uint8List encode([EncodingRules rules = EncodingRules.der]) {
    final output = ByteWriter(256);
    _write(this, rules, output, 1);
    return output.toBytes();
  }

  // ---------------------------------------------------------------
  // Readers of the contents of universal types (X.690 8.2 to 8.26).
  // ---------------------------------------------------------------

  /// The value of a BOOLEAN.
  bool readBoolean() {
    final c = _primitiveContents('BOOLEAN');
    if (c.length != 1) {
      throw _error('BOOLEAN must have 1 content octet, found ${c.length}');
    }
    return c[0] != 0;
  }

  /// The value of an INTEGER, of any size.
  BigInt readInteger() {
    final c = _primitiveContents('INTEGER');
    if (c.isEmpty) {
      throw _error('INTEGER must have at least 1 content octet');
    }
    return _twosComplement(c, 0);
  }

  /// The value of an INTEGER of 32 bits.
  int readInt32() {
    final value = _readInt64();
    if (value < _int32Min || value > _int32Max) {
      throw _error("INTEGER $value doesn't fit an Int32");
    }
    return value.toInt();
  }

  // The value of an INTEGER of 64 bits. Not an int: on the web an int holds 53 bits.
  BigInt _readInt64() {
    final c = _primitiveContents('INTEGER');
    final start = _significantStart(c);
    // Checked before building the value: a huge INTEGER is never converted nor formatted.
    if (c.length - start > 8) {
      throw _error("INTEGER of ${c.length - start} octets doesn't fit an Int64");
    }
    return _twosComplement(c, start);
  }

  /// The value of an INTEGER that an int holds exactly on every platform, the web included:
  /// from -(2^53 - 1) to 2^53 - 1. For larger ones there is [readInteger].
  int readInt() {
    final c = _primitiveContents('INTEGER');
    final start = _significantStart(c);
    if (c.length - start > 7) {
      throw _error("INTEGER of ${c.length - start} octets doesn't fit an int");
    }
    final value = _twosComplement(c, start);
    if (value < _safeMin || value > _safeMax) {
      throw _error("INTEGER $value doesn't fit an int");
    }
    return value.toInt();
  }

  // Where the contents of an INTEGER begin, without the redundant sign octets BER allows.
  int _significantStart(Uint8List c) {
    if (c.isEmpty) {
      throw _error('INTEGER must have at least 1 content octet');
    }
    var start = 0;
    while (start < c.length - 1 &&
        ((c[start] == 0x00 && (c[start + 1] & 0x80) == 0) ||
            (c[start] == 0xff && (c[start + 1] & 0x80) != 0))) {
      start++;
    }
    return start;
  }

  /// The value of an ENUMERATED.
  int readEnumerated() => readInt32();

  /// Checks that the node is a NULL: it has no value to give.
  void readNull() {
    final c = _primitiveContents('NULL');
    if (c.isNotEmpty) {
      throw _error('NULL must have no contents, found ${c.length} octets');
    }
  }

  /// The value of a BIT STRING, also when it is written in segments.
  BitString readBitString() {
    if (!isConstructed) {
      return _bitStringSegment(_primitiveContents('BIT STRING'), this);
    }
    // 8.6.4: constructed form, segments of primitive BIT STRINGs; only the last one may have
    // unused bits.
    final segments = _primitiveSegments(UniversalTypes.bitString.number, null);
    final bytes = ByteWriter();
    var unusedBits = 0;
    for (var i = 0; i < segments.length; i++) {
      final segment = _bitStringSegment(segments[i]._view, segments[i]);
      if (segment.unusedBits != 0 && i != segments.length - 1) {
        throw segments[i]
            ._error('only the last segment of a constructed BIT STRING can have unused bits');
      }
      bytes.pushBytes(segment.bytes);
      unusedBits = segment.unusedBits;
    }
    return BitString(bytes.toBytes(), unusedBits);
  }

  /// The value of an OCTET STRING, also when it is written in segments.
  Uint8List readOctetString() => _segmentedContents(_effectiveUniversalType);

  /// The value of an OBJECT IDENTIFIER, as `1.2.840.113549`.
  String readObjectIdentifier() => _readOid(false);

  /// The value of a RELATIVE-OID, as `8571.3.2`.
  String readRelativeObjectIdentifier() => _readOid(true);

  /// How many octets an arc of an OBJECT IDENTIFIER can take.
  static const int maxOidSubidentifierOctets = 64;

  String _readOid(bool relative) {
    final typeName = relative ? 'RELATIVE-OID' : 'OBJECT IDENTIFIER';
    final c = _primitiveContents(typeName);
    if (c.isEmpty) {
      throw _error('$typeName must have at least 1 content octet');
    }
    final text = StringBuffer();
    var i = 0;
    var first = true;
    while (i < c.length) {
      // Find the end of the subidentifier first, so its size is checked before decoding it.
      final start = i;
      i = _subidentifierEnd(c, start, typeName);
      if (!first) {
        text.write('.');
      }
      _writeSubidentifier(text, c, start, i, first && !relative);
      first = false;
    }
    return text.toString();
  }

  /// The index after the subidentifier that starts at [start], whose form and size are checked.
  int _subidentifierEnd(Uint8List c, int start, String typeName) {
    // 8.19.2: subidentifier, base 128, bit 8 set on all but the last octet, no leading 0x80.
    if (c[start] == 0x80) {
      throw _error('$typeName subidentifier with a leading 0x80 octet');
    }
    var i = start;
    while (i < c.length && (c[i] & 0x80) != 0) {
      i++;
    }
    if (i >= c.length) {
      throw _error('$typeName ends inside a subidentifier');
    }
    i++;
    final octets = i - start;
    if (octets > maxOidSubidentifierOctets) {
      throw _error('$typeName subidentifier of $octets octets is too long '
          '(maximum $maxOidSubidentifierOctets)');
    }
    return i;
  }

  /// Writes the arc of a subidentifier, or the two arcs of the first one of an OBJECT IDENTIFIER.
  static void _writeSubidentifier(
      StringBuffer text, Uint8List c, int start, int end, bool firstTwoArcs) {
    if (end - start > 7) {
      _writeLongSubidentifier(text, c, start, end, firstTwoArcs);
      return;
    }
    // Up to 7 octets (49 bits) fit an int exactly, also on the web.
    var value = 0;
    for (var j = start; j < end; j++) {
      value = value * 128 + (c[j] & 0x7f);
    }
    if (!firstTwoArcs) {
      text.write(value);
    } else if (value < 40) {
      // 8.19.4: the first subidentifier encodes the first two arcs.
      text.write('0.$value');
    } else if (value < 80) {
      text.write('1.${value - 40}');
    } else {
      text.write('2.${value - 80}');
    }
  }

  /// Writes a subidentifier of more than 7 octets (e.g. 128-bit UUID arcs).
  static void _writeLongSubidentifier(
      StringBuffer text, Uint8List c, int start, int end, bool firstTwoArcs) {
    var value = BigInt.zero;
    for (var j = start; j < end; j++) {
      value = (value << 7) | BigInt.from(c[j] & 0x7f);
    }
    if (firstTwoArcs) {
      text.write('2.${value - BigInt.from(80)}');
    } else {
      text.write(value);
    }
  }

  /// The value of a character string. The type is that of the tag; a node whose tag is not of
  /// the universal class (an implicit tag) must be told which one it is.
  String readString([UniversalTypes? stringType]) {
    if (stringType == null) {
      if (_tagClass != Classes.universal) {
        throw _error('$tag is not a universal string type: use readString(UniversalTypes)');
      }
      return _readStringOf(_tagNumber);
    }
    return _readStringOf(stringType.number);
  }

  String _readStringOf(int stringType) {
    final c = _segmentedContents(stringType);
    switch (stringType) {
      case 12: // UTF8String
        try {
          return _utf8(c);
        } on FormatException catch (error) {
          throw _invalidString(stringType, error);
        }
      case 30: // BMPString
        if (c.length % 2 != 0) {
          throw _error('BMPString length must be a multiple of 2');
        }
        return _utf16(c, stringType);
      case 28: // UniversalString
        if (c.length % 4 != 0) {
          throw _error('UniversalString length must be a multiple of 4');
        }
        return _utf32(c, stringType);
      case 18: // NumericString
      case 19: // PrintableString
      case 22: // IA5String
      case 26: // VisibleString
      case 20: // T61String
      case 21: // VideotexString
      case 25: // GraphicString
      case 27: // GeneralString
      case 7: // ObjectDescriptor
      case 23: // UTCTime
      case 24: // GeneralizedTime
        return String.fromCharCodes(c);
      default:
        throw _error('${universalName(stringType)} is not a character string type');
    }
  }

  Asn1ParseException _invalidString(int stringType, [Object? cause]) =>
      Asn1ParseException('Invalid ${universalName(stringType)} contents (offset $_offset).',
          cause: cause);

  // UTF-16, big-endian: a surrogate without its pair is not text.
  String _utf16(Uint8List c, int stringType) {
    final units = Uint16List(c.length ~/ 2);
    for (var i = 0; i < units.length; i++) {
      units[i] = (c[i * 2] << 8) | c[i * 2 + 1];
    }
    for (var i = 0; i < units.length; i++) {
      final unit = units[i];
      if (unit >= 0xd800 && unit <= 0xdbff) {
        if (i + 1 >= units.length || units[i + 1] < 0xdc00 || units[i + 1] > 0xdfff) {
          throw _invalidString(stringType);
        }
        i++;
      } else if (unit >= 0xdc00 && unit <= 0xdfff) {
        throw _invalidString(stringType);
      }
    }
    return String.fromCharCodes(units);
  }

  // UTF-32, big-endian: only the characters of Unicode, and no surrogates.
  String _utf32(Uint8List c, int stringType) {
    final points = <int>[];
    for (var i = 0; i < c.length; i += 4) {
      final point = c[i] * 0x1000000 + ((c[i + 1] << 16) | (c[i + 2] << 8) | c[i + 3]);
      if (point > 0x10ffff || (point >= 0xd800 && point <= 0xdfff)) {
        throw _invalidString(stringType);
      }
      points.add(point);
    }
    return String.fromCharCodes(points);
  }

  /// The value of a UTCTime.
  Asn1Time readUtcTime() {
    final p = _TimeParser(_readStringOf(UniversalTypes.utcTime.number), this);
    final yy = p.digits(2);
    final year = yy < 50 ? 2000 + yy : 1900 + yy;
    final month = p.digits(2);
    final day = p.digits(2);
    final hour = p.digits(2);
    final minute = p.digits(2);
    final second = p.hasDigit ? p.digits(2) : 0;
    final offset = p.zone(true);
    p.end();
    return p.build(year, month, day, hour, minute, second, BigInt.zero, offset);
  }

  /// The value of a GeneralizedTime.
  Asn1Time readGeneralizedTime() {
    final p = _TimeParser(_readStringOf(UniversalTypes.generalizedTime.number), this);
    final year = p.digits(4);
    final month = p.digits(2);
    final day = p.digits(2);
    final hour = p.digits(2);
    var minute = 0;
    var second = 0;
    var unit = _ticksPerHour;
    if (p.hasDigit) {
      minute = p.digits(2);
      unit = _ticksPerMinute;
      if (p.hasDigit) {
        second = p.digits(2);
        unit = _ticksPerSecond;
      }
    }
    final fraction = p.fraction(unit);
    final offset = p.zone(false);
    p.end();
    return p.build(year, month, day, hour, minute, second, fraction, offset);
  }

  Uint8List _primitiveContents(String typeName) {
    if (isConstructed) {
      throw _error('$typeName must use the primitive encoding');
    }
    return _view;
  }

  Uint8List _segmentedContents(int? stringType) {
    if (!isConstructed) {
      return contents ?? noBytes();
    }
    final bytes = ByteWriter();
    for (final segment in _primitiveSegments(UniversalTypes.octetString.number, stringType)) {
      bytes.pushBytes(segment._view);
    }
    return bytes.toBytes();
  }

  List<Node> _primitiveSegments(int segmentType, int? stringType) {
    final own = stringType != null &&
            stringType != UniversalTypes.bitString.number &&
            isStringType(stringType)
        ? stringType
        : segmentType;
    final ret = <Node>[];
    final inner = nodes;
    if (inner == null) {
      return ret;
    }
    for (final node in inner.descendants()) {
      if (node._tagClass != Classes.universal ||
          (node._tagNumber != segmentType && node._tagNumber != own)) {
        throw node._error("${node.tag} can't be a segment of a constructed "
            '${universalName(stringType ?? segmentType)}');
      }
      if (!node.isConstructed) {
        ret.add(node);
      }
    }
    return ret;
  }

  // ---------------------------------------------------------------
  // REAL values (X.690 8.5).
  // ---------------------------------------------------------------

  /// The value of a REAL.
  double readReal() {
    final c = _primitiveContents('REAL');
    if (c.isEmpty) {
      return 0.0; // 8.5.2: plus zero
    }
    final first = c[0];
    if ((first & 0x80) != 0) {
      return _binaryReal(c);
    }
    if ((first & 0x40) != 0) {
      // 8.5.9: special values, in one octet.
      if (c.length != 1) {
        throw _error('a special REAL value must have 1 content octet');
      }
      switch (first) {
        case 0x40:
          return double.infinity;
        case 0x41:
          return double.negativeInfinity;
        case 0x42:
          return double.nan;
        case 0x43:
          return -0.0;
        default:
          throw _error('invalid special REAL value 0x${hex2(first)}');
      }
    }
    // 8.5.8: decimal, a character string after the first octet (1, 2 or 3: the ISO 6093 form).
    if (first < 1 || first > 3) {
      throw _error('invalid decimal REAL form 0x${hex2(first)}');
    }
    // ISO 6093 allows a comma as the decimal mark, and leading spaces.
    var start = 1;
    while (start < c.length && c[start] == 0x20) {
      start++;
    }
    final text = String.fromCharCodes(c, start).replaceAll(',', '.');
    final value = text.length > 400 ? null : _parseDecimal(text);
    if (value == null) {
      throw _error('invalid decimal REAL value');
    }
    return value;
  }

  double _binaryReal(Uint8List c) {
    final first = c[0];
    final negative = (first & 0x40) != 0;
    final baseBits = _realBaseBits(first);
    final scale = (first >> 2) & 0x03;
    final exponentLength = _realExponentLength(c);
    var pos = (first & 0x03) == 3 ? 2 : 1;
    if (c.length < pos + exponentLength + 1) {
      throw _error('REAL ends before its mantissa');
    }
    final exponent = _realExponent(c, pos, exponentLength);
    pos += exponentLength;
    // The mantissa, big-endian; only its 64 most significant bits matter for a double.
    var start = pos;
    while (start < c.length - 1 && c[start] == 0) {
      start++;
    }
    var mantissa = BigInt.zero;
    var dropped = 0;
    for (var i = start; i < c.length; i++) {
      if (mantissa >> 56 == BigInt.zero) {
        mantissa = (mantissa << 8) | BigInt.from(c[i]);
      } else {
        dropped += 8;
      }
    }
    if (mantissa == BigInt.zero) {
      return negative ? -0.0 : 0.0;
    }
    final power = exponent * baseBits + scale + dropped;
    final value = _scaleByPowerOfTwo(mantissa.toDouble(), power);
    return negative ? -value : value;
  }

  /// The bits of a digit in the base of a binary REAL, from its first octet.
  int _realBaseBits(int first) {
    switch ((first >> 4) & 0x03) {
      case 0:
        return 1; // base 2
      case 1:
        return 3; // base 8
      case 2:
        return 4; // base 16
      default:
        throw _error('reserved REAL base');
    }
  }

  /// The number of octets of the exponent of a binary REAL, which must be there.
  int _realExponentLength(Uint8List c) {
    final exponentLength = (c[0] & 0x03) + 1;
    if (exponentLength != 4) {
      return exponentLength;
    }
    if (c.length < 2) {
      throw _error('REAL ends before its exponent');
    }
    if (c[1] == 0) {
      throw _error('REAL exponent of no octets');
    }
    return c[1];
  }

  /// The exponent of a binary REAL, in two's complement, kept within bounds.
  static int _realExponent(Uint8List c, int pos, int exponentLength) {
    // An exponent beyond these bounds gives zero or infinity whatever the mantissa (which is
    // limited by the size of the data): no need for more than this.
    const limit = 1099511627776; // 2^40
    var exponent = (c[pos] & 0x80) != 0 ? -1 : 0;
    for (var i = 0; i < exponentLength; i++) {
      exponent = exponent * 256 + c[pos + i];
      if (exponent > limit) {
        exponent = limit;
      }
      if (exponent < -limit) {
        exponent = -limit;
      }
    }
    return exponent;
  }

  // ---------------------------------------------------------------
  // Constructors: nodes with canonical (DER) contents, ready for the encoder.
  //
  // A built node looks like a node decoded from DER: identifierOctets, lengthOctets, length and
  // contents are set (for constructed nodes, contents is the DER encoding of the inner nodes,
  // computed when the node is created).
  // ---------------------------------------------------------------

  /// A node with a tag and a value as its contents.
  factory Node.primitive(Tag tag, Uint8List contents) => _primitive(tag, contents, true);

  /// A node with a tag and other nodes as its contents.
  factory Node.constructed(Tag tag, Iterable<Node> nodes) => _constructed(tag, nodes, false);

  static Node _primitive(Tag tag, Uint8List contents, bool copy) {
    final node = Node._();
    node._tagClass = tag.tagClass;
    node._tagNumber = tag.number;
    node._contentType = ContentTypes.primitive;
    // A copy: the node must not change when the caller's array does.
    node._contentBytes = copy ? Uint8List.fromList(contents) : contents;
    node._length = contents.length;
    node._setOctets(
        tlv.identifierOctets(tag.tagClass, tag.number, false), tlv.lengthOctets(contents.length));
    return node;
  }

  static Node _constructed(Tag tag, Iterable<Node> nodes, bool isSetOf) {
    final node = Node._();
    node._tagClass = tag.tagClass;
    node._tagNumber = tag.number;
    node._contentType = ContentTypes.constructed;
    node._inner = Nodes._(List<Node>.of(nodes));
    node._isSetOf = isSetOf;
    // Snapshot of the DER contents (SET components already sorted).
    final contents = _constructedContents(node, EncodingRules.der, 1);
    node._contentBytes = contents;
    node._length = contents.length;
    node._setOctets(
        tlv.identifierOctets(tag.tagClass, tag.number, true), tlv.lengthOctets(contents.length));
    return node;
  }

  /// A SEQUENCE, or a SEQUENCE OF, of these nodes.
  factory Node.sequence(Iterable<Node> nodes) => _constructed(Tag.sequence, nodes, false);

  /// A SET of these nodes: DER and CER write them in the order of their tags.
  factory Node.set(Iterable<Node> nodes) => _constructed(Tag.set, nodes, false);

  /// A SET OF these nodes: DER and CER write them in the order of their encodings.
  factory Node.setOf(Iterable<Node> nodes) => _constructed(Tag.set, nodes, true);

  /// This node with another tag in place of its own (an IMPLICIT tag).
  Node implicit(Tag tag) {
    final node = Node._();
    node._tagClass = tag.tagClass;
    node._tagNumber = tag.number;
    node._contentType = _contentType;
    node._inner = nodes;
    node._contentBytes = contents;
    node._length = _length;
    final length = lengthOctets;
    node._setOctets(tlv.identifierOctets(tag.tagClass, tag.number, isConstructed),
        length == null ? null : Uint8List.fromList(length));
    node._indefiniteLength = _indefiniteLength;
    node._isSetOf = _isSetOf;
    node._implicitBaseType = _effectiveUniversalType;
    return node;
  }

  /// A node with a tag that holds this one (an EXPLICIT tag).
  Node explicit(Tag tag) => _constructed(tag, [this], false);

  /// A node with the tag of this one and other contents.
  Node withContents(Uint8List contents) {
    final node = _primitive(tag, contents, true);
    node._implicitBaseType = _implicitBaseType;
    return node;
  }

  /// A node with the tag of this one and other inner nodes.
  Node withNodes(Iterable<Node> nodes) {
    final node = _constructed(tag, nodes, _isSetOf);
    node._implicitBaseType = _implicitBaseType;
    return node;
  }

  /// A BOOLEAN.
  factory Node.boolean(bool value) =>
      _primitive(Tag.boolean, Uint8List(1)..[0] = value ? 0xff : 0x00, false);

  /// An INTEGER.
  factory Node.integer(int value) =>
      _primitive(Tag.integer, _integerContents(BigInt.from(value)), false);

  /// An INTEGER of any size.
  factory Node.bigInteger(BigInt value) => _primitive(Tag.integer, _integerContents(value), false);

  /// An ENUMERATED: a whole number of 32 bits.
  factory Node.enumerated(int value) {
    if (value < -2147483648 || value > 2147483647) {
      throw RangeError.value(
          value, 'value', 'An ENUMERATED value must be a whole number of 32 bits.');
    }
    return _primitive(Tag.enumerated, _integerContents(BigInt.from(value)), false);
  }

  /// A NULL.
  factory Node.asn1Null() => _primitive(Tag.asn1Null, noBytes(), false);

  /// A BIT STRING. The unused bits of the last byte are written as zeros.
  factory Node.bitString(BitString value) {
    final contents = Uint8List(value.bytes.length + 1);
    contents[0] = value.unusedBits;
    contents.setRange(1, contents.length, value.bytes);
    if (value.unusedBits > 0) {
      contents[contents.length - 1] &= (0xff << value.unusedBits) & 0xff;
    }
    return _primitive(Tag.bitString, contents, false);
  }

  /// An OCTET STRING.
  factory Node.octetString(Uint8List value) => _primitive(Tag.octetString, value, true);

  /// An OBJECT IDENTIFIER, from a text such as `1.2.840.113549`.
  factory Node.objectIdentifier(String value) =>
      _primitive(Tag.objectIdentifier, _oidContents(value, false), false);

  /// A RELATIVE-OID, from a text such as `8571.3.2`.
  factory Node.relativeObjectIdentifier(String value) =>
      _primitive(Tag.universal(UniversalTypes.relativeOid), _oidContents(value, true), false);

  /// A UTF8String.
  factory Node.utf8String(String value) => Node.string(UniversalTypes.utf8String, value);

  /// A PrintableString.
  factory Node.printableString(String value) => Node.string(UniversalTypes.printableString, value);

  /// An IA5String.
  factory Node.ia5String(String value) => Node.string(UniversalTypes.ia5String, value);

  /// A character string of a type. Characters the type doesn't have are refused.
  factory Node.string(UniversalTypes stringType, String value) =>
      _primitive(Tag.universal(stringType), _stringContents(stringType, value), false);

  /// A UTCTime, which covers the years 1950 to 2049 and has no fractions of a second.
  factory Node.utcTime(DateTime value) => Node.utcTimeAt(Asn1Time.fromDateTime(value));

  /// A UTCTime, from an [Asn1Time].
  factory Node.utcTimeAt(Asn1Time value) {
    final utc = value.wholeSeconds;
    if (utc.year < 1950 || utc.year > 2049) {
      throw RangeError('UTCTime covers years 1950 to 2049: use GeneralizedTime.');
    }
    return Node.string(UniversalTypes.utcTime, '${pad(utc.year % 100, 2)}${_monthToSecond(utc)}Z');
  }

  /// A GeneralizedTime, in UTC.
  factory Node.generalizedTime(DateTime value) =>
      Node.generalizedTimeAt(Asn1Time.fromDateTime(value));

  /// A GeneralizedTime, from an [Asn1Time]: in UTC, with the fraction of a second it has.
  factory Node.generalizedTimeAt(Asn1Time value) {
    final utc = value.wholeSeconds;
    final text = StringBuffer('${pad(utc.year, 4)}${_monthToSecond(utc)}');
    final fraction = value.fractionTicks;
    if (fraction != 0) {
      text.write('.${fractionDigits(fraction)}');
    }
    text.write('Z');
    return Node.string(UniversalTypes.generalizedTime, text.toString());
  }

  /// A REAL, in the binary form DER asks for.
  factory Node.real(double value) {
    final tag = Tag.universal(UniversalTypes.real);
    if (value.isNaN) {
      return _primitive(tag, Uint8List(1)..[0] = 0x42, false);
    }
    if (value == double.infinity) {
      return _primitive(tag, Uint8List(1)..[0] = 0x40, false);
    }
    if (value == double.negativeInfinity) {
      return _primitive(tag, Uint8List(1)..[0] = 0x41, false);
    }
    // The bits in two halves: on the web an int holds 53 of them.
    final view = ByteData(8)..setFloat64(0, value);
    final high = view.getUint32(0);
    final low = view.getUint32(4);
    final negative = (high >> 31) != 0;
    if (value == 0) {
      return _primitive(tag, negative ? (Uint8List(1)..[0] = 0x43) : noBytes(), false);
    }
    // IEEE 754: 1 sign bit, 11 exponent bits, 52 fraction bits.
    final biased = (high >> 20) & 0x7ff;
    var mantissa = (BigInt.from(high & 0xfffff) << 32) | BigInt.from(low);
    int exponent;
    if (biased == 0) {
      exponent = -1074; // subnormal
    } else {
      mantissa |= BigInt.one << 52;
      exponent = biased - 1075;
    }
    // 11.3.1: the mantissa is odd.
    while (mantissa.isEven) {
      mantissa >>= 1;
      exponent++;
    }
    // Two's complement, minimal: 1 or 2 octets.
    final exponentOctets = _integerContents(BigInt.from(exponent));
    final contents = ByteWriter(16);
    contents.push(0x80 | (negative ? 0x40 : 0) | (exponentOctets.length - 1));
    contents.pushBytes(exponentOctets);
    final mantissaOctets = (mantissa.bitLength + 7) ~/ 8;
    for (var i = mantissaOctets - 1; i >= 0; i--) {
      contents.push(((mantissa >> (8 * i)) & _byteMask).toInt());
    }
    return _primitive(tag, contents.toBytes(), false);
  }
}
