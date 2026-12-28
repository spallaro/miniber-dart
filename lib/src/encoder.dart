// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

part of 'tree.dart';

/// How deep nodes can be one inside the other for [encode] to write them.
const int maxEncodingDepth = 1024;

const int _cerSegmentSize = 1000;

/// Encodes nodes one after the other, with DER when no rules are given.
///
/// With [EncodingRules.ber] decoded nodes are written as they were read; with DER and CER they
/// are written in the canonical form of those rules. For one node there is [Node.encode].
Uint8List encode(Iterable<Node> nodes, [EncodingRules rules = EncodingRules.der]) =>
    _encodeAll(nodes, rules);

Uint8List _encodeAll(Iterable<Node> nodes, EncodingRules rules) {
  final output = ByteWriter(256);
  for (final node in nodes) {
    _write(node, rules, output, 1);
  }
  return output.toBytes();
}

// One writer for all the headers: a header is written when the inner nodes are done.
final ByteWriter _headerWriter = ByteWriter(16);

void _write(Node node, EncodingRules rules, ByteWriter output, int depth) {
  if (depth > maxEncodingDepth) {
    throw StateError('Maximum encoding depth ($maxEncodingDepth) exceeded: '
        'the tree is too deep, or contains a cycle.');
  }
  if (node._noData) {
    // DecodeOptions.noData: only tag and length were in the data, so write only those.
    _writeIdentifier(node, rules, node.isConstructed, output);
    if (node._indefiniteLength) {
      output.push(0x80);
    } else {
      _writeHeaderLength(node, rules, node._length, output);
    }
    return;
  }
  if (rules != EncodingRules.ber && _isUniversalString(node)) {
    _writeCanonicalString(node, rules, output);
    return;
  }
  if (!node.isConstructed) {
    final contents = node._view;
    _writeHeader(node, rules, false, contents.length, output);
    output.pushBytes(contents);
    return;
  }
  final indefinite =
      rules == EncodingRules.cer || (rules == EncodingRules.ber && node._indefiniteLength);
  if (indefinite) {
    _writeIdentifier(node, rules, true, output);
    output.push(0x80);
    _writeConstructedContents(node, rules, output, depth, indefinite: true);
    output.push(0x00);
    output.push(0x00);
  } else {
    // The contents go straight into the output; the header, whose length octets depend on
    // them, is put in front afterwards. No buffer per node: the cost of a level is one move of
    // its contents, not a chain of copies.
    final start = output.length;
    _writeConstructedContents(node, rules, output, depth);
    _headerWriter.truncate(0);
    _writeHeader(node, rules, true, output.length - start, _headerWriter);
    output.insertWriter(start, _headerWriter);
  }
}

Uint8List _constructedContents(Node node, EncodingRules rules, int depth) {
  if (node.nodes == null) {
    return node.contents ?? noBytes();
  }
  final output = ByteWriter(256);
  _writeConstructedContents(node, rules, output, depth);
  return output.toBytes();
}

/// Inside an indefinite length, a node written as 00 00 would be read as the end of the contents
/// (8.1.5): it is refused.
void _refuseEndOfContents(ByteWriter output, int start) {
  if (output.length - start >= 2 && output.at(start) == 0x00 && output.at(start + 1) == 0x00) {
    throw Asn1ParseException(
        "A [UNIVERSAL 0] node without contents can't be written inside an indefinite length: "
        'its octets are the end-of-contents octets (8.1.5).');
  }
}

void _writeConstructedContents(Node node, EncodingRules rules, ByteWriter output, int depth,
    {bool indefinite = false}) {
  final children = node.nodes;
  if (children == null) {
    output.pushBytes(node._view);
    return;
  }
  final sort =
      rules != EncodingRules.ber && node._effectiveUniversalType == UniversalTypes.set.number;
  if (!sort) {
    for (final child in children._items) {
      final childStart = output.length;
      _write(child, rules, output, depth + 1);
      if (indefinite) _refuseEndOfContents(output, childStart);
    }
    return;
  }
  // A SET: the encodings of its components are needed one by one, to put them in order.
  final start = output.length;
  final encodings = <Uint8List>[];
  for (final child in children._items) {
    final childStart = output.length;
    _write(child, rules, output, depth + 1);
    if (indefinite) _refuseEndOfContents(output, childStart);
    encodings.add(output.copyFrom(childStart));
  }
  output.truncate(start);
  for (final encoding in _sortSet(node, children._items, encodings)) {
    output.pushBytes(encoding);
  }
}

void _writeCanonicalString(Node node, EncodingRules rules, ByteWriter output) {
  final type = node._effectiveUniversalType!;
  final bitString = type == UniversalTypes.bitString.number;
  Uint8List data;
  var unusedBits = 0;
  if (bitString) {
    final bits = node.readBitString();
    data = bits.bytes;
    unusedBits = bits.unusedBits;
  } else {
    data = node.isConstructed ? node.readOctetString() : node._view;
  }
  // Contents octets as a primitive string: BIT STRING has the unused bits octet first.
  final primitiveLength = data.length + (bitString ? 1 : 0);
  if (rules == EncodingRules.der || primitiveLength <= _cerSegmentSize) {
    _writeHeader(node, rules, false, primitiveLength, output);
    if (bitString) {
      output.push(unusedBits);
    }
    output.pushBytes(data);
    return;
  }
  _writeCerSegments(node, rules, data, bitString, unusedBits, output);
}

/// Writes a string in the segments of CER (9.2): constructed, with an indefinite length.
void _writeCerSegments(Node node, EncodingRules rules, Uint8List data, bool bitString,
    int unusedBits, ByteWriter output) {
  // CER 9.2: constructed, indefinite length, segments of 1000 contents octets (for BIT STRING,
  // 999 data octets plus the unused bits octet). Segments are BIT STRINGs for a BIT STRING and
  // OCTET STRINGs for everything else, also under an implicit tag: character strings are
  // encoded as OCTET STRINGs (X.690 8.6.4, 8.7.3, 8.23.6).
  final segmentIdentifier = tlv.identifierOctets(Classes.universal,
      bitString ? UniversalTypes.bitString.number : UniversalTypes.octetString.number, false);
  final chunk = bitString ? _cerSegmentSize - 1 : _cerSegmentSize;
  _writeIdentifier(node, rules, true, output);
  output.push(0x80);
  for (var offset = 0; offset < data.length; offset += chunk) {
    final size = math.min(chunk, data.length - offset);
    final last = offset + size >= data.length;
    output.pushBytes(segmentIdentifier);
    output.pushBytes(tlv.lengthOctets(size + (bitString ? 1 : 0)));
    if (bitString) {
      output.push(last ? unusedBits : 0);
    }
    output.pushBytes(Uint8List.sublistView(data, offset, offset + size));
  }
  output.push(0x00);
  output.push(0x00);
}

void _writeHeader(
    Node node, EncodingRules rules, bool constructed, int contentsLength, ByteWriter output) {
  _writeIdentifier(node, rules, constructed, output);
  _writeHeaderLength(node, rules, contentsLength, output);
}

void _writeHeaderLength(Node node, EncodingRules rules, int contentsLength, ByteWriter output) {
  // BER keeps the original length octets when they still give the right length (e.g.
  // non-minimal ones).
  if (rules == EncodingRules.ber && !node._indefiniteLength) {
    final original = node.lengthOctets;
    if (original != null && tlv.definiteLengthValue(original) == contentsLength) {
      output.pushBytes(original);
      return;
    }
  }
  if (contentsLength >= 0 && contentsLength < 0x80) {
    // The short form, which most lengths have: one octet, without an array made for it.
    output.push(contentsLength);
    return;
  }
  output.pushBytes(tlv.lengthOctets(contentsLength));
}

void _writeIdentifier(Node node, EncodingRules rules, bool constructed, ByteWriter output) {
  // BER keeps the original identifier octets when they still match (e.g. non-minimal tag
  // numbers).
  if (rules == EncodingRules.ber) {
    final original = node.identifierOctets;
    if (original != null &&
        tlv.identifierMatches(original, node._tagClass, node._tagNumber, constructed)) {
      output.pushBytes(original);
      return;
    }
  }
  if (node._tagNumber < 0x1f) {
    // The short form, which most tags have: one octet, without an array made for it.
    output.push((node._tagClass.value << 6) | (constructed ? 0x20 : 0) | node._tagNumber);
    return;
  }
  output.pushBytes(tlv.identifierOctets(node._tagClass, node._tagNumber, constructed));
}

List<Uint8List> _sortSet(Node set, List<Node> children, List<Uint8List> encodings) {
  // A decoded node doesn't say whether it is a SET or a SET OF. If its components already are
  // in the order of their encodings, it is a valid SET OF (11.6): sorting it by tag would
  // change data that was right, e.g. a SET OF CHOICE, and break a signature over it.
  if (set._isDecoded && !set._isSetOf) {
    var inEncodingOrder = true;
    for (var i = 1; i < encodings.length && inEncodingOrder; i++) {
      inEncodingOrder = _compareEncodings(encodings[i - 1], encodings[i]) <= 0;
    }
    if (inEncodingOrder) {
      return encodings;
    }
  }
  final indexes = List<int>.generate(encodings.length, (i) => i);
  // Equal elements keep their order: the index is the original position.
  indexes.sort((a, b) {
    var c = set._isSetOf ? 0 : _compareTags(children[a], children[b]);
    if (c == 0) {
      c = _compareEncodings(encodings[a], encodings[b]);
    }
    return c != 0 ? c : a - b;
  });
  return [for (final i in indexes) encodings[i]];
}

int _compareTags(Node a, Node b) => a._tagClass != b._tagClass
    ? a._tagClass.value - b._tagClass.value
    : a._tagNumber - b._tagNumber;

int _compareEncodings(Uint8List a, Uint8List b) {
  final common = math.min(a.length, b.length);
  for (var i = 0; i < common; i++) {
    if (a[i] != b[i]) {
      return a[i] - b[i];
    }
  }
  final longer = a.length > b.length ? a : b;
  for (var i = common; i < longer.length; i++) {
    if (longer[i] != 0) {
      return a.length > b.length ? 1 : -1;
    }
  }
  return 0;
}

bool _isUniversalString(Node node) {
  final type = node._effectiveUniversalType;
  return type != null && isStringType(type);
}
