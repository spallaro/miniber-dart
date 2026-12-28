// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

part of 'tree.dart';

// Checks of the DER (X.690 10 and 11) and CER (X.690 9 and 11) restrictions, used by
// DecodeOptions.requireDer and DecodeOptions.requireCer.
//
// The BER rules that the lenient decoder doesn't enforce (short form for small tag numbers,
// form of the universal types, BOOLEAN/INTEGER/NULL lengths) are checked here as well, since
// DER and CER data must first of all be valid BER.

EncodingRules? _rulesFromOptions(DecodeOptions options) {
  final der = options.has(DecodeOptions.requireDer);
  final cer = options.has(DecodeOptions.requireCer);
  if (der && cer) {
    throw ArgumentError.value(
        options, 'options', "requireDer and requireCer can't be used together.");
  }
  return der
      ? EncodingRules.der
      : cer
          ? EncodingRules.cer
          : null;
}

void _checkHeader(Node node, EncodingRules rules) {
  if (node._identifierOctetCount > 1) {
    if (node._tagNumber < 0x1f) {
      _fail(node, rules, 'tag numbers below 31 must use a single identifier octet (8.1.2.2)');
    }
    if (node._identifierOctetAt(1) == 0x80) {
      _fail(node, rules, 'the tag number has a leading 0x80 octet (8.1.2.4.2 c)');
    }
  }
  if (node._indefiniteLength) {
    if (rules == EncodingRules.der) {
      _fail(node, rules, 'lengths must use the definite form (10.1)');
    }
    return;
  }
  if (rules == EncodingRules.cer && node.isConstructed) {
    _fail(node, rules, 'constructed encodings must use the indefinite length form (9.1)');
  }
  if (node._lengthOctetCount > 1 && (node._length < 0x80 || node._lengthOctetAt(1) == 0)) {
    _fail(node, rules,
        'the length must use the minimum number of octets (${rules == EncodingRules.der ? '10.1' : '9.1'})');
  }
}

void _checkContents(Node node, EncodingRules rules, Uint8List data, int baseOffset) {
  if (node._tagClass != Classes.universal) {
    // Without the schema, the type of a tagged node is unknown.
    return;
  }
  final type = node._tagNumber;
  switch (type) {
    case 1: // BOOLEAN
      _primitiveForm(node, rules, '8.2.1');
      if (node._length != 1) {
        _fail(node, rules, 'BOOLEAN must have one contents octet (8.2.1)');
      }
      final b = node._view[0];
      if (b != 0x00 && b != 0xff) {
        _fail(node, rules, 'BOOLEAN TRUE must be 0xFF, found 0x${hex2(b)} (11.1)');
      }
    case 2: // INTEGER
    case 10: // ENUMERATED
      _primitiveForm(node, rules, '8.3.1');
      _checkInteger(node, rules);
    case 5: // NULL
      _primitiveForm(node, rules, '8.8.1');
      if (node._length != 0) {
        _fail(node, rules, 'NULL must have no contents (8.8.2)');
      }
    case 6: // OBJECT IDENTIFIER
      _primitiveForm(node, rules, '8.19.1');
      // No empty, truncated or 0x80-padded subidentifiers (8.19.2).
      node.readObjectIdentifier();
    case 13: // RELATIVE-OID
      _primitiveForm(node, rules, '8.20.1');
      node.readRelativeObjectIdentifier();
    case 9: // REAL
      _primitiveForm(node, rules, '8.5.1');
      _checkReal(node, rules);
    case 0: // end-of-contents
      // The reader consumes the end-of-contents of indefinite lengths: any other is out of
      // place.
      _fail(node, rules, 'end-of-contents octets out of an indefinite-length encoding (8.1.5)');
    case 16: // SEQUENCE
      _constructedForm(node, rules, '8.9.1');
    case 17: // SET
      _constructedForm(node, rules, '8.11.1');
      _checkSetOrder(node, rules, data, baseOffset);
    case 23: // UTCTime
      _checkString(node, rules, type);
      _checkUtcTime(node, rules);
    case 24: // GeneralizedTime
      _checkString(node, rules, type);
      _checkGeneralizedTime(node, rules);
    case 8: // EXTERNAL
      _constructedForm(node, rules, '8.18.1');
    case 11: // EMBEDDED PDV
      _constructedForm(node, rules, '8.17.1');
    case 29: // CHARACTER STRING
      _constructedForm(node, rules, '8.24.1');
    case 14: // TIME
    case 31: // DATE
    case 32: // TIME-OF-DAY
    case 33: // DATE-TIME
    case 34: // DURATION
      _primitiveForm(node, rules, '8.26');
      _checkTimeText(node, rules, node._view);
    case 35: // OID-IRI
    case 36: // RELATIVE-OID-IRI
      _primitiveForm(node, rules, type == 35 ? '8.21.1' : '8.22.1');
      _checkIri(node, rules);
    default:
      if (isStringType(type)) {
        _checkString(node, rules, type);
        _checkCharacters(node, rules, type);
      } else {
        _fail(node, rules, 'universal tag number $type is not assigned (X.680, table 1)');
      }
  }
}

/// With DecodeOptions.noData the data holds identifier and length octets alone: what they say
/// by themselves is checked as when the contents are there (the form of the universal types,
/// the lengths that are fixed or can't be zero, end-of-contents octets out of place).
void _checkWithoutContents(Node node, EncodingRules rules, _Reader reader) {
  if (node._indefiniteLength && node.isConstructed) {
    reader.openIndefinite++;
  }
  if (node._tagClass != Classes.universal) {
    return;
  }
  final type = node._tagNumber;
  switch (type) {
    case 1: // BOOLEAN
    case 2: // INTEGER
    case 10: // ENUMERATED
    case 5: // NULL
    case 6: // OBJECT IDENTIFIER
    case 13: // RELATIVE-OID
    case 9: // REAL
      _checkSimpleWithoutContents(node, rules, type);
    case 0: // end-of-contents
      _checkEndOfContents(node, rules, reader);
    case 16: // SEQUENCE
      _constructedForm(node, rules, '8.9.1');
    case 17: // SET
      _constructedForm(node, rules, '8.11.1');
    case 8: // EXTERNAL
      _constructedForm(node, rules, '8.18.1');
    case 11: // EMBEDDED PDV
      _constructedForm(node, rules, '8.17.1');
    case 29: // CHARACTER STRING
      _constructedForm(node, rules, '8.24.1');
    case 14: // TIME
    case 31: // DATE
    case 32: // TIME-OF-DAY
    case 33: // DATE-TIME
    case 34: // DURATION
      _primitiveForm(node, rules, '8.26');
      if (node._length == 0) {
        _checkTimeText(node, rules, noBytes());
      }
    case 35: // OID-IRI
    case 36: // RELATIVE-OID-IRI
      _primitiveForm(node, rules, type == 35 ? '8.21.1' : '8.22.1');
    default:
      _checkStringWithoutContents(node, rules, type);
  }
}

/// The form and the length of a simple type whose contents are not in the data.
void _checkSimpleWithoutContents(Node node, EncodingRules rules, int type) {
  switch (type) {
    case 1: // BOOLEAN
      _primitiveForm(node, rules, '8.2.1');
      if (node._length != 1) {
        _fail(node, rules, 'BOOLEAN must have one contents octet (8.2.1)');
      }
    case 2: // INTEGER
    case 10: // ENUMERATED
      _primitiveForm(node, rules, '8.3.1');
      if (node._length == 0) {
        _fail(node, rules, 'INTEGER must have at least one contents octet (8.3.1)');
      }
    case 5: // NULL
      _primitiveForm(node, rules, '8.8.1');
      if (node._length != 0) {
        _fail(node, rules, 'NULL must have no contents (8.8.2)');
      }
    case 6: // OBJECT IDENTIFIER
      _primitiveForm(node, rules, '8.19.1');
      if (node._length == 0) {
        node.readObjectIdentifier(); // the error of a value without contents
      }
    case 13: // RELATIVE-OID
      _primitiveForm(node, rules, '8.20.1');
      if (node._length == 0) {
        node.readRelativeObjectIdentifier();
      }
    case 9: // REAL
      _primitiveForm(node, rules, '8.5.1');
  }
}

/// The two octets 00 00 that end an indefinite length; anything else is out of place.
void _checkEndOfContents(Node node, EncodingRules rules, _Reader reader) {
  if (node.isConstructed ||
      node._indefiniteLength ||
      node._length != 0 ||
      node._lengthOctetCount != 1 ||
      node._identifierOctetCount != 1 ||
      reader.openIndefinite == 0) {
    _fail(node, rules, 'end-of-contents octets out of an indefinite-length encoding (8.1.5)');
  }
  reader.openIndefinite--;
}

/// The form and the length of a string whose contents are not in the data.
void _checkStringWithoutContents(Node node, EncodingRules rules, int type) {
  if (!isStringType(type)) {
    _fail(node, rules, 'universal tag number $type is not assigned (X.680, table 1)');
  }
  if (node.isConstructed) {
    if (rules == EncodingRules.der) {
      _fail(node, rules, 'strings must use the primitive form (10.2)');
    }
    return; // CER: the segments are not there to be counted
  }
  if (rules == EncodingRules.cer && node._length > _cerSegmentSize) {
    _fail(node, rules, 'strings longer than 1000 octets must be constructed (9.2)');
  }
  if (type == 3 && node._length == 0) {
    _fail(node, rules, 'BIT STRING must have the unused bits octet (8.6.2)');
  }
}

/// X.690 8.26: TIME, DATE, TIME-OF-DAY, DATE-TIME and DURATION are the characters of their value
/// notation, which are visible ones and never none. The value itself is not read.
void _checkTimeText(Node node, EncodingRules rules, Uint8List contents) {
  var valid = contents.isNotEmpty;
  for (final b in contents) {
    valid = valid && b >= 0x21 && b <= 0x7e;
  }
  if (!valid) {
    _fail(
        node, rules, 'the contents are not a valid ${universalName(node._tagNumber)} (X.690 8.26)');
  }
}

/// X.690 8.21 and 8.22: OID-IRI and RELATIVE-OID-IRI are UTF-8 text. The value itself is not
/// read.
void _checkIri(Node node, EncodingRules rules) {
  try {
    const Utf8Decoder().convert(node._view);
  } on FormatException {
    _fail(
        node,
        rules,
        'the contents are not a valid ${universalName(node._tagNumber)} '
        '(X.690 ${node._tagNumber == 35 ? '8.21' : '8.22'})');
  }
}

/// X.690 11.3.2: after the first octet, [-] digits ".E" exponent. The mantissa has no leading
/// zeros and doesn't end with 0 (zero is a REAL without contents); the exponent is "+0", or
/// [-] digits without leading zeros.
bool _isCanonicalDecimal(Uint8List c) {
  bool digit(int at) => at < c.length && c[at] >= 0x30 && c[at] <= 0x39;
  var pos = 1;
  if (pos < c.length && c[pos] == 0x2d) {
    pos++;
  }
  final mantissa = pos;
  while (digit(pos)) {
    pos++;
  }
  if (pos == mantissa || c[mantissa] == 0x30 || c[pos - 1] == 0x30) {
    return false;
  }
  if (pos + 1 >= c.length || c[pos] != 0x2e || c[pos + 1] != 0x45) {
    return false;
  }
  pos += 2;
  if (c.length - pos == 2 && c[pos] == 0x2b && c[pos + 1] == 0x30) {
    return true;
  }
  if (pos < c.length && c[pos] == 0x2d) {
    pos++;
  }
  final exponent = pos;
  while (digit(pos)) {
    pos++;
  }
  return pos == c.length && pos > exponent && c[exponent] != 0x30;
}

void _checkReal(Node node, EncodingRules rules) {
  final c = node._view;
  if (c.isEmpty) {
    return; // zero
  }
  final first = c[0];
  if ((first & 0x80) == 0) {
    _checkDecimalReal(node, rules, c);
    return;
  }
  if ((first & 0x30) != 0) {
    _fail(node, rules, 'a binary REAL must use base 2 (11.3.1)');
  }
  if ((first & 0x0c) != 0) {
    _fail(node, rules, 'a binary REAL must not use a scaling factor (11.3.1)');
  }
  node.readReal(); // the octets are all there
  _checkBinaryRealOctets(node, rules, c);
}

/// A REAL that is not binary: a special value, or a decimal one in its canonical form.
void _checkDecimalReal(Node node, EncodingRules rules, Uint8List c) {
  final first = c[0];
  if ((first & 0x40) != 0) {
    // Special values: one octet, checked when the value is read.
    node.readReal();
    return;
  }
  if (first != 0x03) {
    _fail(node, rules, 'a decimal REAL must use the NR3 form (11.3.2)');
  }
  if (!_isCanonicalDecimal(c)) {
    _fail(
        node,
        rules,
        'a decimal REAL must be written as mantissa, ".E" and exponent, with no digit, sign '
        'or space that can be left out (11.3.2)');
  }
  node.readReal();
}

/// The exponent and the mantissa of a binary REAL, which have one way to be written (11.3.1).
void _checkBinaryRealOctets(Node node, EncodingRules rules, Uint8List c) {
  final format = c[0] & 0x03;
  final exponentStart = format == 3 ? 2 : 1;
  final exponentLength = format == 3 ? c[1] : format + 1;
  // 8.5.7.4: one, two or three exponent octets have their own formats; the fourth only for
  // more.
  final minimalFormat = format == 3 ? exponentLength > 3 : true;
  final minimalExponent = exponentLength == 1 ||
      !((c[exponentStart] == 0x00 && (c[exponentStart + 1] & 0x80) == 0) ||
          (c[exponentStart] == 0xff && (c[exponentStart + 1] & 0x80) != 0));
  if (!minimalFormat || !minimalExponent) {
    _fail(node, rules, 'the exponent of a REAL must use the minimum number of octets (11.3.1)');
  }
  final mantissaStart = exponentStart + exponentLength;
  if (c[mantissaStart] == 0x00 || (c[c.length - 1] & 0x01) == 0) {
    _fail(node, rules, 'the mantissa of a REAL must be odd, without leading zero octets (11.3.1)');
  }
}

void _checkInteger(Node node, EncodingRules rules) {
  final c = node._view;
  if (c.isEmpty) {
    _fail(node, rules, 'INTEGER must have at least one contents octet (8.3.1)');
  }
  if (c.length > 1 &&
      ((c[0] == 0x00 && (c[1] & 0x80) == 0) || (c[0] == 0xff && (c[1] & 0x80) != 0))) {
    _fail(node, rules, 'INTEGER must use the minimum number of octets (8.3.2)');
  }
}

void _checkString(Node node, EncodingRules rules, int type) {
  final bitString = type == UniversalTypes.bitString.number;
  if (!node.isConstructed) {
    _checkPrimitiveString(node, rules, bitString);
    return;
  }
  if (rules == EncodingRules.der) {
    _fail(node, rules, 'strings must use the primitive form (10.2)');
  }
  // CER 9.2: primitive segments, 1000 octets each but the last. They are BIT STRINGs for a
  // BIT STRING and OCTET STRINGs for the other types (8.6.4, 8.7.3, 8.23.6).
  final segmentType =
      bitString ? UniversalTypes.bitString.number : UniversalTypes.octetString.number;
  final segments = node.nodes?._items ?? const <Node>[];
  var total = bitString ? 1 : 0;
  for (var i = 0; i < segments.length; i++) {
    total += _checkSegment(segments[i], rules, type, segmentType, i == segments.length - 1);
  }
  if (total <= _cerSegmentSize) {
    _fail(node, rules, 'strings of up to 1000 octets must be primitive (9.2)');
  }
  final last = segments[segments.length - 1];
  if (last._length == (bitString ? 1 : 0)) {
    // The same value without this segment is the one way to write it.
    _fail(last, rules, 'the last segment must not be empty (9.2)');
  }
}

/// A string in the primitive form: short enough for CER, and with valid unused bits.
void _checkPrimitiveString(Node node, EncodingRules rules, bool bitString) {
  if (rules == EncodingRules.cer && node._length > _cerSegmentSize) {
    _fail(node, rules, 'strings longer than 1000 octets must be constructed (9.2)');
  }
  if (bitString) {
    _checkUnusedBits(node, rules, node._view);
  }
}

/// A segment of a constructed string (9.2); gives the octets of the string that it holds.
int _checkSegment(Node segment, EncodingRules rules, int type, int segmentType, bool isLast) {
  if (segment.isConstructed ||
      segment._tagClass != Classes.universal ||
      segment._tagNumber != segmentType) {
    _fail(
        segment,
        rules,
        'segments of a constructed ${universalName(type)} must be primitive '
        '${universalName(segmentType)} (9.2)');
  }
  if (!isLast && segment._length != _cerSegmentSize) {
    _fail(segment, rules,
        'every segment but the last must have 1000 contents octets, found ${segment._length} (9.2)');
  }
  if (type != UniversalTypes.bitString.number) {
    return segment._length;
  }
  final c = segment._view;
  if (c.isEmpty || (!isLast && c[0] != 0)) {
    _fail(segment, rules, 'only the last BIT STRING segment can have unused bits (8.6.4)');
  }
  if (isLast) {
    _checkUnusedBits(segment, rules, c);
  }
  return c.length - 1;
}

void _checkCharacters(Node node, EncodingRules rules, int type) {
  bool Function(int ch)? allowed;
  switch (type) {
    case 12: // UTF8String
    case 28: // UniversalString
      allowed = null; // the reader rejects invalid encodings
    case 30: // BMPString
      allowed = (ch) => ch < 0xd800 || ch > 0xdfff;
    case 18: // NumericString
      allowed = (ch) => (ch >= 0x30 && ch <= 0x39) || ch == 0x20;
    case 19: // PrintableString
      allowed = _isPrintable;
    case 22: // IA5String
      allowed = (ch) => ch <= 0x7f;
    case 26: // VisibleString
      allowed = (ch) => ch >= 0x20 && ch <= 0x7e;
    default:
      return;
  }
  String text;
  try {
    text = node._readStringOf(type);
  } on Asn1ParseException {
    _fail(node, rules, 'the contents are not a valid ${universalName(type)} (X.690 8.23)');
  }
  if (allowed == null) {
    return;
  }
  for (var i = 0; i < text.length; i++) {
    final ch = text.codeUnitAt(i);
    if (!allowed(ch)) {
      _fail(node, rules,
          'character 0x${hex2(ch)} is not allowed in ${universalName(type)} (X.680 41)');
    }
  }
}

void _checkUnusedBits(Node node, EncodingRules rules, Uint8List contents) {
  if (contents.isEmpty) {
    _fail(node, rules, 'BIT STRING must have the unused bits octet (8.6.2)');
  }
  final unused = contents[0];
  if (unused > 7 || (contents.length == 1 && unused != 0)) {
    _fail(node, rules, 'invalid number of unused bits: $unused (8.6.2)');
  }
  if (unused > 0 && (contents[contents.length - 1] & ((1 << unused) - 1)) != 0) {
    _fail(node, rules, 'the unused bits of a BIT STRING must be zero (11.2.1)');
  }
}

void _checkUtcTime(Node node, EncodingRules rules) {
  final text = node._readStringOf(UniversalTypes.utcTime.number);
  if (text.length != 13 || text[12] != 'Z' || !_allDigits(text, 0, 12)) {
    _fail(node, rules, 'UTCTime must be YYMMDDHHMMSSZ, found ${forMessage(text)} (11.8)');
  }
  node.readUtcTime(); // the date itself must be valid
}

void _checkGeneralizedTime(Node node, EncodingRules rules) {
  final text = node._readStringOf(UniversalTypes.generalizedTime.number);
  var valid = text.length >= 15 && text[text.length - 1] == 'Z' && _allDigits(text, 0, 14);
  if (valid && text.length > 15) {
    // ".digits" before the Z, at least one digit, the last one not zero.
    valid = text[14] == '.' &&
        text.length > 16 &&
        _allDigits(text, 15, text.length - 1) &&
        text[text.length - 2] != '0';
  }
  if (!valid) {
    _fail(
        node,
        rules,
        'GeneralizedTime must be YYYYMMDDHHMMSS[.f]Z without trailing zeros, '
        'found ${forMessage(text)} (11.7)');
  }
  node.readGeneralizedTime(); // the date itself must be valid
}

void _checkSetOrder(Node node, EncodingRules rules, Uint8List data, int baseOffset) {
  final children = node.nodes?._items;
  if (children == null || children.length < 2) {
    return;
  }
  final encodings = [for (final c in children) _rawEncoding(c, data, baseOffset)];
  var byTag = true;
  var byEncoding = true;
  for (var i = 1; i < children.length && (byTag || byEncoding); i++) {
    final tagOrder = _compareTags(children[i - 1], children[i]);
    final encodingOrder = _compareEncodings(encodings[i - 1], encodings[i]);
    if (tagOrder > 0 || (tagOrder == 0 && encodingOrder > 0)) {
      byTag = false;
    }
    if (encodingOrder > 0) {
      byEncoding = false;
    }
  }
  if (!byTag && !byEncoding) {
    _fail(node, rules,
        'SET components must be in tag order, SET OF components in encoding order (10.3, 11.6)');
  }
}

Uint8List _rawEncoding(Node node, Uint8List data, int baseOffset) {
  final start = node._offset - baseOffset;
  final length = node._headerLength + node._length + (node._indefiniteLength ? 2 : 0);
  return Uint8List.sublistView(data, start, start + length);
}

void _primitiveForm(Node node, EncodingRules rules, String clause) {
  if (node.isConstructed) {
    _fail(node, rules, '${universalName(node._tagNumber)} must use the primitive form ($clause)');
  }
}

void _constructedForm(Node node, EncodingRules rules, String clause) {
  if (!node.isConstructed) {
    _fail(node, rules, '${universalName(node._tagNumber)} must use the constructed form ($clause)');
  }
}

bool _allDigits(String text, int start, int end) {
  for (var i = start; i < end; i++) {
    final c = text.codeUnitAt(i);
    if (c < 0x30 || c > 0x39) {
      return false;
    }
  }
  return true;
}

Never _fail(Node node, EncodingRules rules, String message) => throw Asn1ParseException(
    'Not valid ${rules.label.toUpperCase()}: $message (offset ${node._offset}).');
