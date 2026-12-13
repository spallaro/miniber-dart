// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

// DecodeOptions.lazy: the inner nodes of a node are read when they are asked for, and data that
// is not valid is refused then, with the errors of decoding without the option.

import 'dart:io';
import 'dart:typed_data';

import 'package:miniber/miniber.dart';

import 'support/check.dart';

Uint8List bytes(String text) => Uint8List.fromList([
      for (final h in text.split(' '))
        if (h.isNotEmpty) int.parse(h, radix: 16)
    ]);

Nodes lazy(String text, {int maxDepth = defaultMaxDepth, int maxNodes = noNodeLimit}) =>
    decode(bytes(text), options: DecodeOptions.lazy, maxDepth: maxDepth, maxNodes: maxNodes);

Object thrown(void Function() action) {
  try {
    action();
  } catch (error) {
    return error;
  }
  fail('Nothing was thrown.');
}

/// The same kind of error, with the same message.
void same(Object actual, Object expected) {
  expect(actual.runtimeType, expected.runtimeType);
  expect(actual.toString(), expected.toString());
}

// A SEQUENCE with an INTEGER and a SEQUENCE, whose INTEGER says it is longer than the data.
const String brokenInside = '30 08 02 01 05 30 03 02 05 01';

void run() {
  test('lazy: the nodes are those of decoding without the option', () {
    final data = File.fromUri(Platform.script.resolve('data/SelfSigned.cer')).readAsBytesSync();
    String line(Node n) => '${n.offset} ${n.tag} ${n.length} ${n.nodes?.length}';
    final whole = decode(data);
    final later = decode(data, options: DecodeOptions.lazy);
    final expected = whole.descendants().map(line).toList();
    expect(later.descendants().map(line).toList(), expected);
    check(expected.length > 50);
    // A node gives the same inner nodes every time.
    check(identical(later[0].nodes, later[0].nodes));
    check(identical(later[0].nodes![0].nodes![0], later[0].nodes![0].nodes![0]));
    // The nodes are encoded and searched as the others.
    expect(encode(decode(data, options: DecodeOptions.lazy)), data);
    expect(encode(decode(data, options: DecodeOptions.lazy), EncodingRules.ber),
        encode(whole, EncodingRules.ber));
    final oid = Tag.universal(UniversalTypes.objectIdentifier);
    expect(decode(data, options: DecodeOptions.lazy).search(oid, recursive: true).length,
        whole.search(oid, recursive: true).length);
    expect(decode(data, options: DecodeOptions.lazy).searchPath([0, 0, 1])!.readInteger(),
        whole.searchPath([0, 0, 1])!.readInteger());
    // A node with another tag has the inner nodes of the node it is made from.
    expect(decode(data, options: DecodeOptions.lazy)[0].implicit(Tag.context(3)).nodes!.length, 3);
  });

  test('lazy: data that is not valid is refused when it is read, with the same error', () {
    final expected = thrown(() => decode(bytes(brokenInside)));
    check(expected is UnexpectedEndOfStreamException);
    // decode reads the first level, which is valid; so is the second.
    final nodes = lazy(brokenInside);
    expect(nodes.length, 1);
    final inner = nodes[0].nodes!;
    expect(inner.length, 2);
    expect(inner[0].readInt(), 5);
    expect(inner[1].contents, bytes('02 05 01'));
    // The third is not: asking for it throws what decode throws, every time.
    for (var i = 0; i < 2; i++) {
      same(thrown(() => inner[1].nodes), expected);
    }
    // So does what reads the nodes: a search, encode with rules that write the nodes again.
    check(thrown(() => nodes.searchNumber(4, recursive: true)) is UnexpectedEndOfStreamException);
    check(thrown(() => encode(nodes)) is UnexpectedEndOfStreamException);
    // The messages have the offsets of the data, wherever the node is.
    const wrong = '30 0A 04 01 00 30 05 02 01 05 02 FF';
    final parse = thrown(() => decode(bytes(wrong)));
    check(parse is Asn1ParseException && parse.message.contains('(offset 10)'));
    same(thrown(() => lazy(wrong)[0].nodes![1].nodes), parse);
    // With a part of a larger array, and without a copy of it.
    final padded = Uint8List.sublistView(bytes('FF $wrong FF'), 1, 13);
    same(
        thrown(() =>
            decode(padded, options: DecodeOptions.lazy | DecodeOptions.noCopy)[0].nodes![1].nodes),
        parse);
  });

  test('lazy: the first level is read by decode', () {
    // The second value is cut short: that is in the first level.
    check(thrown(() => lazy('30 03 02 01 05 30 05 02')) is UnexpectedEndOfStreamException);
    expect(decode(Uint8List(0), options: DecodeOptions.lazy).length, 0);
    // Primitive nodes, and constructed nodes without contents, have no inner nodes.
    final nodes = lazy('02 01 05 30 00');
    expect(nodes[0].nodes, null);
    expect(nodes[1].nodes, null);
    // The options that are in conflict are refused as always; headers alone have nothing to
    // read later.
    expectThrows<ArgumentError>(() => decode(bytes('30 00'),
        options: DecodeOptions.lazy | DecodeOptions.requireDer | DecodeOptions.requireCer));
    expect(
        decode(bytes('30 03 02 01'), options: DecodeOptions.lazy | DecodeOptions.noData)[0].nodes,
        null);
  });

  test('lazy: an indefinite length is read to find where it ends', () {
    final nodes = lazy('30 80 30 03 02 05 01 00 00');
    expect(nodes[0].length, 5);
    expect(nodes[0].nodes!.length, 1);
    check(thrown(() => nodes[0].nodes![0].nodes) is UnexpectedEndOfStreamException);
    check(thrown(() => lazy('30 80 02 01 05')) is UnexpectedEndOfStreamException);
    // Inside a node that is read later, it is read with that node.
    expect(lazy('30 09 30 80 30 03 02 01 05 00 00')[0].nodes![0].nodes![0].nodes![0].readInt(), 5);
  });

  test('lazy: the limits count what is read', () {
    const deep = '30 07 30 05 30 03 02 01 05';
    final tooDeep = thrown(() => decode(bytes(deep), maxDepth: 2));
    same(thrown(() => lazy(deep, maxDepth: 2)[0].nodes), tooDeep);
    expect(lazy(deep, maxDepth: 4)[0].nodes![0].nodes![0].nodes![0].readInt(), 5);
    // Number of nodes: those that are read. A list of four values, three nodes allowed.
    const list = '30 0C 02 01 01 02 01 02 02 01 03 02 01 04';
    final tooMany = thrown(() => decode(bytes(list), maxNodes: 3));
    final later = lazy(list, maxNodes: 3);
    for (var i = 0; i < 2; i++) {
      same(thrown(() => later[0].nodes), tooMany);
    }
    expect(lazy(list, maxNodes: 5)[0].nodes!.length, 4);
    // Nodes that are not read are not counted: two lists of three, five nodes allowed.
    final two =
        lazy('30 09 02 01 01 02 01 02 02 01 03 30 09 02 01 01 02 01 02 02 01 03', maxNodes: 5);
    expect(two[0].nodes!.length, 3);
    check(thrown(() => two[1].nodes).toString().contains('Maximum number of nodes (5) exceeded'));
  });

  test('lazy: the strict rules are checked on what is read', () {
    const der = DecodeOptions.requireDer;
    // BOOLEAN TRUE as 0x01, in a SEQUENCE in a SEQUENCE: not DER, found when that level is read.
    final data = bytes('30 05 30 03 01 01 01');
    final nodes = decode(data, options: der | DecodeOptions.lazy);
    expect(nodes[0].nodes!.length, 1);
    same(thrown(() => nodes[0].nodes![0].nodes), thrown(() => decode(data, options: der)));
    // What is wrong in the header of a node is found with the node: a length in the long form.
    final longForm = bytes('30 81 03 02 01 05');
    same(thrown(() => decode(longForm, options: der | DecodeOptions.lazy)),
        thrown(() => decode(longForm, options: der)));
    // The order of a SET needs its inner nodes: they are read with it, and the reader goes on
    // after it.
    final set = bytes('31 06 02 01 05 01 01 FF 02 01 07');
    same(thrown(() => decode(set, options: der | DecodeOptions.lazy)),
        thrown(() => decode(set, options: der)));
    final ordered =
        decode(bytes('31 06 01 01 FF 02 01 05 02 01 07'), options: der | DecodeOptions.lazy);
    expect(ordered.length, 2);
    expect(ordered[0].nodes!.length, 2);
    expect(ordered[1].readInt(), 7);
  });
}

void main() {
  run();
  finish();
}
