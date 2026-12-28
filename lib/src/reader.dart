// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

part of 'tree.dart';

// Reads TLV nodes from a byte buffer (X.690 8.1).
//
// The buffer is copied once: nested nodes are read on that copy, and the contents of a node are
// copied out of it only when Node.contents is requested.

/// How deep nodes can be one inside the other, when [decode] is not told otherwise.
const int defaultMaxDepth = 64;

/// The number of nodes [decode] reads when it is not given a limit: as many as there are.
const int noNodeLimit = int32Max;

/// Decodes BER data into nodes.
///
/// [options] are given together with `|`. [maxDepth] and [maxNodes] are limits for data that is
/// not trusted: beyond them an [Asn1ParseException] is thrown.
///
/// Data that is not valid throws [Asn1ParseException]; data that ends too early throws
/// [UnexpectedEndOfStreamException], which is one.
Nodes decode(
  Uint8List data, {
  DecodeOptions options = DecodeOptions.none,
  int maxDepth = defaultMaxDepth,
  int maxNodes = noNodeLimit,
}) =>
    _readNodes(data, 0, data.length, 0, options, maxDepth, maxNodes);

/// The data is beyond a limit of the call (nesting depth, number of nodes): not something to take
/// as contents that are not nodes.
final class _LimitExceeded extends Asn1ParseException {
  _LimitExceeded(super.message, {super.cause});
}

/// The nodes in a range of the data. For the contents of a node already read, whose limits are
/// those of the whole: [depth] is the nesting level of the nodes read, one more than the node
/// they are in, and [counter] holds the number of nodes read so far, and then with those read
/// here.
Nodes _readNodes(Uint8List data, int start, int count, int baseOffset, DecodeOptions options,
    int maxDepth, int maxNodes,
    [int depth = 1, List<int>? counter]) {
  if (maxDepth < 1) {
    throw RangeError.value(maxDepth, 'maxDepth', 'Maximum depth must be at least 1.');
  }
  if (maxNodes < 1) {
    throw RangeError.value(maxNodes, 'maxNodes', 'Maximum number of nodes must be at least 1.');
  }
  final strict = _rulesFromOptions(options); // conflicting options throw, also on empty data
  final nodes = Nodes._(<Node>[]);
  if (count == 0) {
    return nodes;
  }
  var source = data;
  var from = start;
  if (!options.has(DecodeOptions.noCopy)) {
    // One copy of the data, so nodes don't depend on the caller's array; nested nodes then
    // share it, and Node.contents copies only its own range on request.
    source = data.sublist(start, start + count);
    from = 0;
  }
  if (depth > maxDepth) {
    throw _LimitExceeded('Maximum nesting depth ($maxDepth) exceeded (offset $baseOffset).');
  }
  // Positions are indexes of the array; offsets are counted from the start of the range.
  final reader = _Reader(
    source,
    baseOffset - from,
    options.has(DecodeOptions.noData),
    options.has(DecodeOptions.lazy),
    strict,
    maxDepth,
    maxNodes,
  );
  reader.pos = from;
  if (counter != null) {
    reader.nodeCount = counter[0];
  }
  reader.readAll(from + count, depth, nodes._items);
  if (counter != null) {
    counter[0] = reader.nodeCount;
  }
  return nodes;
}

// What a node decoded with DecodeOptions.lazy keeps to have its inner nodes read later: one for
// all the nodes of a decode that are at the same depth.
final class _LazyLevel {
  _LazyLevel(this._reader, this._level);

  final _Reader _reader;
  final int _level;

  Nodes readInner(int from, int length) {
    // The first time the inner nodes are asked for. The reader may be in the middle of other
    // nodes (a check of the strict rules that needs the inner nodes): it goes on from where it
    // was.
    final reader = _reader;
    final pos = reader.pos;
    final nodeCount = reader.nodeCount;
    try {
      final children = Nodes._(<Node>[]);
      reader.pos = from;
      reader.readAll(from + length, _level + 1, children._items);
      return children;
    } catch (_) {
      reader.nodeCount = nodeCount;
      rethrow;
    } finally {
      reader.pos = pos;
    }
  }
}

final class _Reader {
  _Reader(this.data, this.baseOffset, this.noData, this.lazy, this.strict, this.maxDepth,
      this.maxNodes);

  final Uint8List data;
  final int baseOffset;
  final bool noData;
  final bool lazy;
  final EncodingRules? strict;
  final int maxDepth;
  final int maxNodes;
  // With DecodeOptions.lazy: what a node at each depth keeps to have its inner nodes read later.
  final List<_LazyLevel> levels = [];
  int nodeCount = 0;
  int pos = 0;

  // With DecodeOptions.noData: the indefinite lengths met, whose end-of-contents octets are to
  // come.
  int openIndefinite = 0;

  _LazyLevel levelAt(int depth) {
    while (levels.length < depth) {
      levels.add(_LazyLevel(this, levels.length + 1));
    }
    return levels[depth - 1];
  }

  void readAll(int end, int depth, List<Node> nodes) {
    while (pos < end) {
      nodes.add(readNode(end, depth));
    }
  }

  Node readNode(int end, int depth) {
    if (nodeCount >= maxNodes) {
      throw _LimitExceeded(
          'Maximum number of nodes ($maxNodes) exceeded (offset ${baseOffset + pos}).');
    }
    nodeCount++;
    final node = Node._();
    node._offset = baseOffset + pos;
    final headerStart = pos;
    readIdentifier(end, node);
    final identifierCount = pos - headerStart;
    readLength(end, node);
    node._setHeader(data, headerStart, identifierCount, pos - headerStart - identifierCount);
    final rules = strict;
    if (rules != null) {
      _checkHeader(node, rules);
    }
    if (noData) {
      return _withoutData(node, rules);
    }
    if (node.isConstructed && depth >= maxDepth && (node._indefiniteLength || node._length > 0)) {
      throw _LimitExceeded('Maximum nesting depth ($maxDepth) exceeded (offset ${node._offset}).');
    }
    if (node._indefiniteLength) {
      return _readIndefinite(node, end, depth, rules);
    }
    return _readDefinite(node, end, depth, rules);
  }

  /// Ends a node read with DecodeOptions.noData, whose contents are not in the data.
  Node _withoutData(Node node, EncodingRules? rules) {
    // Source data contains only tags and lengths: nothing to skip.
    node._setContents(noBytes());
    node._noData = true;
    if (rules != null) {
      // What identifier and length octets say by themselves.
      if (node._indefiniteLength && !node.isConstructed) {
        throw Asn1ParseException(
            'Indefinite length is not allowed for a primitive encoding (offset ${node._offset}).');
      }
      _checkWithoutContents(node, rules, this);
    }
    return node;
  }

  /// Reads the contents of a node of indefinite length, up to its end-of-contents octets.
  Node _readIndefinite(Node node, int end, int depth, EncodingRules? rules) {
    // 8.1.3.2 a): indefinite form only for constructed encodings.
    if (!node.isConstructed) {
      throw Asn1ParseException(
          'Indefinite length is not allowed for a primitive encoding (offset ${node._offset}).');
    }
    // 8.1.5: contents are a sequence of TLVs, terminated by the end-of-contents octets (00 00).
    final contentsStart = pos;
    final children = <Node>[];
    for (;;) {
      if (pos >= end) {
        throw UnexpectedEndOfStreamException();
      }
      if (data[pos] == 0x00 && pos + 1 < end && data[pos + 1] == 0x00) {
        break;
      }
      children.add(readNode(end, depth + 1));
    }
    node._length = pos - contentsStart;
    node._setContentsRange(data, contentsStart, node._length);
    if (children.isNotEmpty) {
      node._inner = Nodes._(children);
    }
    // Skip end-of-contents octets.
    pos += 2;
    if (rules != null) {
      _checkContents(node, rules, data, baseOffset);
    }
    return node;
  }

  /// Reads the contents of a node of definite length, with its inner nodes.
  Node _readDefinite(Node node, int end, int depth, EncodingRules? rules) {
    if (node._length > end - pos) {
      throw UnexpectedEndOfStreamException();
    }
    node._setContentsRange(data, pos, node._length);
    final contentsEnd = pos + node._length;
    if (node.isConstructed && node._length > 0) {
      if (lazy) {
        // Read when Node.nodes is asked for: by the caller, or by a check of the strict rules
        // that needs them (the order of a SET, the segments of a string).
        node._inner = levelAt(depth);
      } else {
        final children = <Node>[];
        readAll(contentsEnd, depth + 1, children);
        node._inner = Nodes._(children);
      }
    }
    pos = contentsEnd;
    if (rules != null) {
      _checkContents(node, rules, data, baseOffset);
    }
    return node;
  }

  void readIdentifier(int end, Node node) {
    // The first byte contains:
    // - Bit 1 to 5: tag number (0x1F = the tag number spans multiple bytes).
    // - Bit 6: encoding (primitive or constructed).
    // - Bit 7 to 8: class.
    final first = readByte(end);
    node._contentType = (first & 0x20) != 0 ? ContentTypes.constructed : ContentTypes.primitive;
    node._tagClass = Classes.fromValue(first >> 6);
    node._tagNumber = first & 0x1f;
    if (node._tagNumber != 0x1f) {
      return;
    }
    // 8.1.2.4.2: subsequent octets, base 128, bit 8 set on all but the last one.
    var tagNumber = 0;
    for (;;) {
      final b = readByte(end);
      if (tagNumber > (int32Max >> 7)) {
        throw Asn1ParseException('Tag number too large (offset ${node._offset}).');
      }
      tagNumber = tagNumber * 128 + (b & 0x7f);
      if ((b & 0x80) == 0) {
        break;
      }
    }
    node._tagNumber = tagNumber;
  }

  void readLength(int end, Node node) {
    final first = readByte(end);
    if (first < 0x80) {
      // 8.1.3.4: short form.
      node._length = first;
      return;
    }
    if (first == 0x80) {
      // 8.1.3.6: indefinite form. Length is computed once the end-of-contents octets are found.
      node._indefiniteLength = true;
      node._length = 0;
      return;
    }
    if (first == 0xff) {
      // 8.1.3.5 c): reserved value.
      throw Asn1ParseException('Invalid length octet 0xFF (offset ${node._offset}).');
    }
    // 8.1.3.5: long form.
    final numBytes = first & 0x7f;
    var length = 0;
    for (var i = 0; i < numBytes; i++) {
      final b = readByte(end);
      length = length * 256 + b;
      // Leading zero octets are allowed in BER, so check the value, not the octet count.
      if (length > int32Max) {
        throw Asn1ParseException('Length too large (offset ${node._offset}).');
      }
    }
    node._length = length;
  }

  int readByte(int end) {
    if (pos >= end) {
      throw UnexpectedEndOfStreamException();
    }
    return data[pos++];
  }
}
