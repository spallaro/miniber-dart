// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

import 'dart:convert';
import 'dart:typed_data';

import 'package:miniber/miniber.dart';

import 'support/check.dart';

Uint8List bytes(List<int> values) => Uint8List.fromList(values);

bool _isA<T>(Object value) => value is T;

void run() {
  test('decode: nothing to decode gives no nodes', () {
    expect(decode(Uint8List(0)).length, 0);
    expect(decode(Uint8List(0), options: DecodeOptions.requireDer).length, 0);
  });

  test('decode: a node says what it is', () {
    final node = decode(bytes([0x30, 0x06, 0x02, 0x01, 0x05, 0x0c, 0x01, 0x61]))[0];
    expect(node.tagClass, Classes.universal);
    expect(node.tagNumber, UniversalTypes.sequence.number);
    expect(node.contentType, ContentTypes.constructed);
    check(node.isConstructed);
    expect(node.tag, Tag.sequence);
    expect(node.offset, 0);
    expect(node.length, 6);
    expect(node.indefiniteLength, false);
    expect(node.identifierOctets, bytes([0x30]));
    expect(node.lengthOctets, bytes([0x06]));
    expect(node.contents, bytes([0x02, 0x01, 0x05, 0x0c, 0x01, 0x61]));
    expect(node.nodes!.length, 2);
    expect(node.nodes![0].readInteger(), BigInt.from(5));
    expect(node.nodes![0].readInt(), 5);
    expect(node.nodes![1].readString(), 'a');
    expect(node.nodes![1].offset, 5);
    expect(node.nodes![0].nodes, null);
    expect(node.toString(), '0x10 (30): Class=Universal, ContentType=Constructed, Length=6');
  });

  test('decode: the data is copied, unless noCopy says not to', () {
    final data = bytes([0x04, 0x02, 0xaa, 0xbb]);
    final copied = decode(data)[0];
    final shared = decode(data, options: DecodeOptions.noCopy)[0];
    data[2] = 0x11;
    expect(copied.contents, bytes([0xaa, 0xbb]));
    expect(shared.contents, bytes([0x11, 0xbb]));
  });

  test('decode: a part of a larger array is read as it is seen', () {
    final whole = bytes([0xff, 0xff, 0x02, 0x01, 0x07, 0xff]);
    final part = Uint8List.sublistView(whole, 2, 5);
    final nodes = decode(part);
    expect(nodes.length, 1);
    expect(nodes[0].readInt32(), 7);
    expect(nodes[0].offset, 0);
    expect(decode(part, options: DecodeOptions.noCopy)[0].readInt32(), 7);
  });

  test('decode: limits on depth and on the number of nodes', () {
    final nested = bytes([0x30, 0x04, 0x30, 0x02, 0x05, 0x00]);
    expect(defaultMaxDepth, 64);
    expect(noNodeLimit, 2147483647);
    expect(decode(nested, maxDepth: 3).length, 1);
    expectThrows<Asn1ParseException>(
        () => decode(nested, maxDepth: 1), 'Maximum nesting depth (1) exceeded (offset 0).');
    expect(decode(nested, maxNodes: 3).length, 1);
    expectThrows<Asn1ParseException>(
        () => decode(nested, maxNodes: 2), 'Maximum number of nodes (2) exceeded (offset 4).');
    expectThrows<RangeError>(() => decode(nested, maxDepth: 0));
    expectThrows<RangeError>(() => decode(nested, maxNodes: 0));
    expectThrows<ArgumentError>(
        () => decode(nested, options: DecodeOptions.requireDer | DecodeOptions.requireCer));
    expect(decode(nested, options: DecodeOptions.requireDer, maxDepth: 3, maxNodes: 3).length, 1);
  });

  test('decode: errors are of their own kinds', () {
    final Object end = expectThrows<UnexpectedEndOfStreamException>(
        () => decode(bytes([0x30, 0x03, 0x02])), 'Unexpected end of stream.');
    check(_isA<Asn1ParseException>(end) && _isA<FormatException>(end) && _isA<Exception>(end));
    final parse = expectThrows<Asn1ParseException>(() => decode(bytes([0x04, 0xff])));
    check(parse is! UnexpectedEndOfStreamException);
    final text =
        expectThrows<Asn1ParseException>(() => decode(bytes([0x0c, 0x01, 0xff]))[0].readString());
    check(text.cause != null);
    expect(text.toString(), 'Asn1ParseException: Invalid Utf8String contents (offset 0).');
  });

  test('DecodeOptions are flags', () {
    final both = DecodeOptions.requireDer | DecodeOptions.lazy;
    check(both.has(DecodeOptions.lazy) && both.has(DecodeOptions.requireDer));
    check(!both.has(DecodeOptions.noCopy));
    expect(both, DecodeOptions.lazy | DecodeOptions.requireDer);
    expect(both.toString(), 'requireDer | lazy');
    expect(DecodeOptions.none.toString(), 'none');
  });

  test('INTEGER: of any size, or an int when it is one an int holds everywhere', () {
    final safe = BigInt.parse('9007199254740991');
    expect(Node.bigInteger(safe).readInt(), 9007199254740991);
    expect(Node.bigInteger(-safe).readInt(), -9007199254740991);
    expect(Node.integer(-1).readInt(), -1);
    expect(Node.integer(0).readInt(), 0);
    expectThrows<Asn1ParseException>(() => Node.bigInteger(safe + BigInt.one).readInt(),
        "INTEGER 9007199254740992 doesn't fit an int (offset 0).");
    expectThrows<Asn1ParseException>(() => Node.bigInteger(-safe - BigInt.one).readInt());
    expectThrows<Asn1ParseException>(() => Node.bigInteger(BigInt.two.pow(64)).readInt(),
        "INTEGER of 9 octets doesn't fit an int (offset 0).");
    expectThrows<Asn1ParseException>(() => Node.bigInteger(BigInt.two.pow(4000)).readInt());
    expect(Node.integer(2147483647).readInt32(), 2147483647);
    expect(Node.integer(-2147483648).readInt32(), -2147483648);
    expectThrows<Asn1ParseException>(() => Node.integer(2147483648).readInt32(),
        "INTEGER 2147483648 doesn't fit an Int32 (offset 0).");
    expect(Node.bigInteger(BigInt.two.pow(4000)).readInteger(), BigInt.two.pow(4000));
    expect(Node.bigInteger(-BigInt.two.pow(4000) - BigInt.one).readInteger(),
        -BigInt.two.pow(4000) - BigInt.one);
    expect(Node.integer(127).contents, bytes([0x7f]));
    expect(Node.integer(128).contents, bytes([0x00, 0x80]));
    expect(Node.integer(-128).contents, bytes([0x80]));
    expect(Node.integer(-129).contents, bytes([0xff, 0x7f]));
    // Redundant sign octets, as BER allows them, don't count.
    expect(decode(bytes([0x02, 0x0a, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x05]))[0].readInt(), 5);
    expectThrows<RangeError>(() => Node.enumerated(2147483648));
  });

  test('values are read back as they were given', () {
    expect(Node.boolean(true).readBoolean(), true);
    expect(Node.enumerated(-7).readEnumerated(), -7);
    Node.asn1Null().readNull();
    expect(Node.objectIdentifier('1.2.840.113549.1.1.11').readObjectIdentifier(),
        '1.2.840.113549.1.1.11');
    expect(
        Node.objectIdentifier('2.25.329800735698586629295641978511506172918')
            .readObjectIdentifier(),
        '2.25.329800735698586629295641978511506172918');
    expect(Node.relativeObjectIdentifier('8571.3.2').readRelativeObjectIdentifier(), '8571.3.2');
    expectThrows<ArgumentError>(() => Node.objectIdentifier('3.1'));
    expectThrows<ArgumentError>(() => Node.objectIdentifier('1.02'));
    expect(Node.octetString(bytes([1, 2, 3])).readOctetString(), bytes([1, 2, 3]));
    expect(Node.utf8String('perché 😀').readString(), 'perché 😀');
    expect(Node.printableString('Test').readString(), 'Test');
    expect(Node.ia5String('a@b').readString(), 'a@b');
    expect(Node.string(UniversalTypes.bmpString, 'a€').readString(), 'a€');
    expect(Node.string(UniversalTypes.universalString, 'a😀').readString(), 'a😀');
    expectThrows<ArgumentError>(() => Node.printableString('a@b'));
    expectThrows<ArgumentError>(() => Node.string(UniversalTypes.bmpString, '😀'));
    expectThrows<ArgumentError>(() => Node.string(UniversalTypes.integer, '1'));
    final tagged = Node.utf8String('x').implicit(Tag.context(0));
    expect(tagged.readString(UniversalTypes.utf8String), 'x');
    expectThrows<Asn1ParseException>(tagged.readString);
    // A byte order mark is a character as the others.
    expect(decode(bytes([0x0c, 0x04, 0xef, 0xbb, 0xbf, 0x61]))[0].readString(), '﻿a');
    final values = [
      0.0,
      1.0,
      -1.0,
      0.1,
      3.141592653589793,
      -1e300,
      5e-324,
      1.7976931348623157e308,
      double.infinity,
      double.negativeInfinity,
    ];
    for (final value in values) {
      expect(Node.real(value).readReal(), value);
    }
    check(Node.real(double.nan).readReal().isNaN);
    check(Node.real(-0.0).readReal().isNegative);
    check(!Node.real(0.0).readReal().isNegative);
    // In the decimal form.
    expect(
        Node.primitive(Tag.universal(UniversalTypes.real), bytes([0x03, ...ascii.encode('15.E-1')]))
            .readReal(),
        1.5);
    expect(
        Node.primitive(Tag.universal(UniversalTypes.real), bytes([0x02, ...ascii.encode(' ,5')]))
            .readReal(),
        0.5);
  });

  test('BitString', () {
    final bits = BitString(bytes([0xa0]), 4);
    expect(bits.length, 4);
    expect(bits[0], true);
    expect(bits[1], false);
    expect(bits.toString(), '1010');
    expectThrows<RangeError>(() => bits[4]);
    expectThrows<RangeError>(() => BitString(bytes([1]), 8));
    expectThrows<RangeError>(() => BitString(bytes([]), 1));
    final read = Node.bitString(BitString(bytes([0xff]), 3)).readBitString();
    expect(read.bytes, bytes([0xf8]));
    expect(read.unusedBits, 3);
    expect(read, BitString(bytes([0xf8]), 3));
    expect(Node.bitString(bits).readBitString().toString(), '1010');
  });

  test('Tag', () {
    expect(Tag.context(3).toString(), '[3]');
    expect(Tag.application(1).toString(), '[APPLICATION 1]');
    expect(Tag.private(2).toString(), '[PRIVATE 2]');
    expect(Tag.sequence.toString(), '[UNIVERSAL 16]');
    expect(Tag.universal(UniversalTypes.integer), Tag.integer);
    check(Tag.context(2) != Tag.integer);
    expect(Tag(Classes.private, 40).tagClass, Classes.private);
    expect({Tag.integer, Tag(Classes.universal, 2)}.length, 1);
    expectThrows<RangeError>(() => Tag(Classes.universal, -1));
  });

  test('Asn1Time', () {
    final time = decode(bytes([0x18, 0x0f, ...ascii.encode('20261210083000Z')]))[0];
    final read = Node.string(UniversalTypes.generalizedTime, '20261210083000.1234567+0100')
        .readGeneralizedTime();
    expect(read.offsetMinutes, 60);
    expect(read.dateTime.toIso8601String(), '2026-12-10T07:30:00.123456Z');
    expect(read.fractionTicks, 1234567);
    expect(read.toString(), '2026-12-10T07:30:00.1234567Z');
    expect(time.readGeneralizedTime().dateTime, DateTime.utc(2026, 12, 10, 8, 30));
    final date = DateTime.utc(2026, 12, 10, 8, 30, 0, 250);
    final fromDate = Asn1Time.fromDateTime(date);
    expect(fromDate.unixTicks, BigInt.from(date.millisecondsSinceEpoch) * BigInt.from(10000));
    expect(fromDate.toString(), '2026-12-10T08:30:00.25Z');
    expect(fromDate, Asn1Time(fromDate.unixTicks, 120));
    check(fromDate != Asn1Time(fromDate.unixTicks + BigInt.one));
    expect(Node.generalizedTime(date).readString(), '20261210083000.25Z');
    expect(Node.utcTime(date).readString(), '261210083000Z');
    expect(Node.utcTime(date).readUtcTime().dateTime, DateTime.utc(2026, 12, 10, 8, 30));
    expect(Node.generalizedTimeAt(fromDate).readGeneralizedTime().unixTicks, fromDate.unixTicks);
    // A time that is not UTC is the same moment.
    final local = DateTime.fromMillisecondsSinceEpoch(date.millisecondsSinceEpoch);
    expect(Node.generalizedTime(local).readString(), '20261210083000.25Z');
    expect(Asn1Time(-BigInt.one).toString(), '1969-12-31T23:59:59.9999999Z');
    expect(Asn1Time(BigInt.parse('-621355968000000000')).toString(), '0001-01-01T00:00:00Z');
    expectThrows<RangeError>(() => Asn1Time(BigInt.parse('-621355968000000001')));
    expectThrows<RangeError>(() => Asn1Time(BigInt.zero, 900));
    expectThrows<RangeError>(() => Node.utcTime(DateTime.utc(2050)));
    expectThrows<Asn1ParseException>(
        () => Node.string(UniversalTypes.utcTime, '2613100830Z').readUtcTime(),
        'Invalid time value "2613100830Z" (offset 0).');
  });

  test('Nodes: to search, and to walk', () {
    final nodes = decode(Node.sequence([
      Node.integer(1),
      Node.sequence([Node.integer(2), Node.asn1Null().implicit(Tag.context(2))]),
      Node.utf8String('x'),
    ]).encode());
    final inner = nodes[0].nodes!;
    expect(inner.length, 3);
    expect(inner.toList().length, 3);
    expect(inner.searchNumber(2).length, 1);
    expect(nodes.searchNumber(2).length, 0);
    expect(nodes.searchNumber(2, recursive: true).length, 3);
    expect(nodes.search(Tag.integer, recursive: true).length, 2);
    expect(nodes.searchIdentifier([0x82], recursive: true).length, 1);
    expect(nodes.searchIdentifier(bytes([0x02]), recursive: true).length, 2);
    expect(nodes.find(Tag.utf8String), null);
    expect(nodes.find(Tag.utf8String, recursive: true)!.readString(), 'x');
    expect(nodes.descendants().length, 6);
    expect(nodes.searchPath([0, 1, 0])!.readInt(), 2);
    expect(nodes.searchPath([0, 5]), null);
    expect(nodes.searchPath([0, 0, 0]), null);
    expect(nodes.searchPath([]), null);
    expect(Nodes.empty.length, 0);
    // The nodes of a list can't be changed.
    expectThrows<UnsupportedError>(() => inner.add(Node.asn1Null()));
    expectThrows<UnsupportedError>(() => inner[0] = Node.asn1Null());
    expect(Nodes.of([Node.asn1Null()]).encode(), bytes([0x05, 0x00]));
  });

  test('nodes are built, and built again changed', () {
    final first = Node.sequence([Node.integer(1), Node.boolean(false)]);
    expect(first.encode(), bytes([0x30, 0x06, 0x02, 0x01, 0x01, 0x01, 0x01, 0x00]));
    expect(encode([first, Node.asn1Null()]),
        bytes([0x30, 0x06, 0x02, 0x01, 0x01, 0x01, 0x01, 0x00, 0x05, 0x00]));
    expect(first.encode(EncodingRules.cer),
        bytes([0x30, 0x80, 0x02, 0x01, 0x01, 0x01, 0x01, 0x00, 0x00, 0x00]));
    final changed = first.withNodes([first.nodes![0], Node.boolean(true)]);
    expect(changed.encode(), bytes([0x30, 0x06, 0x02, 0x01, 0x01, 0x01, 0x01, 0xff]));
    expect(first.nodes![1].readBoolean(), false);
    expect(Node.set([Node.integer(2), Node.boolean(true)]).encode(),
        bytes([0x31, 0x06, 0x01, 0x01, 0xff, 0x02, 0x01, 0x02]));
    expect(Node.setOf([Node.integer(2), Node.integer(1)]).encode(),
        bytes([0x31, 0x06, 0x02, 0x01, 0x01, 0x02, 0x01, 0x02]));
    expect(Node.primitive(Tag.context(1), bytes([0xaa])).encode(), bytes([0x81, 0x01, 0xaa]));
    expect(Node.constructed(Tag.context(1), [Node.asn1Null()]).encode(),
        bytes([0xa1, 0x02, 0x05, 0x00]));
    expect(Node.asn1Null().explicit(Tag.application(3)).encode(), bytes([0x63, 0x02, 0x05, 0x00]));
    expect(Node.primitive(Tag.context(40), bytes([])).encode(), bytes([0x9f, 0x28, 0x00]));
    expect(Node.octetString(bytes([1])).withContents(bytes([2, 3])).encode(),
        bytes([0x04, 0x02, 0x02, 0x03]));
    // What a node was made of doesn't change with the array it was made from.
    final contents = bytes([1, 2]);
    final octets = Node.octetString(contents);
    contents[0] = 9;
    expect(octets.contents, bytes([1, 2]));
  });

  test('encode: a tree too deep is refused', () {
    var node = Node.asn1Null();
    for (var i = 0; i < maxEncodingDepth - 1; i++) {
      node = node.explicit(Tag.context(0));
    }
    check(node.encode().length > maxEncodingDepth);
    final error = expectThrows<StateError>(() => node.explicit(Tag.context(0)));
    check(error.message.contains('Maximum encoding depth (1024) exceeded'));
  });

  test('contents that are an encoding themselves', () {
    final outer = Node.octetString(Node.sequence([Node.integer(5)]).encode());
    final inner = decode(outer.encode())[0].tryParseSubNodes()!;
    expect(inner.length, 1);
    expect(inner[0].offset, 2);
    expect(inner[0].nodes![0].readInt(), 5);
    expect(outer.tryParseSubNodes()![0].nodes![0].offset, 4);
    expect(Node.octetString(bytes([0x30, 0x05])).tryParseSubNodes(), null);
    expectThrows<ArgumentError>(
        () => outer.tryParseSubNodes(DecodeOptions.requireDer | DecodeOptions.requireCer));
  });

  test('strings in segments, and what DER and CER make of them', () {
    // OCTET STRING, constructed, of two segments.
    final node = decode(bytes([0x24, 0x08, 0x04, 0x02, 0x01, 0x02, 0x04, 0x02, 0x03, 0x04]))[0];
    expect(node.readOctetString(), bytes([1, 2, 3, 4]));
    expect(node.encode(), bytes([0x04, 0x04, 0x01, 0x02, 0x03, 0x04]));
    expect(node.encode(EncodingRules.ber),
        bytes([0x24, 0x08, 0x04, 0x02, 0x01, 0x02, 0x04, 0x02, 0x03, 0x04]));
    final long = Node.octetString(Uint8List(1500));
    final cer = long.encode(EncodingRules.cer);
    expect(cer.sublist(0, 6), bytes([0x24, 0x80, 0x04, 0x82, 0x03, 0xe8]));
    expect(decode(cer, options: DecodeOptions.requireCer)[0].readOctetString().length, 1500);
    expectThrows<Asn1ParseException>(() => decode(cer, options: DecodeOptions.requireDer),
        'Not valid DER: lengths must use the definite form (10.1) (offset 0).');
  });
}

void main() {
  run();
  finish();
}
