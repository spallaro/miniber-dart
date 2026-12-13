// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

// Data made at random: whatever it is, decoding it gives nodes or says it is not valid, and
// what is written of the nodes is read again and written the same.

import 'dart:math';
import 'dart:typed_data';

import 'package:miniber/miniber.dart';

import 'support/check.dart';

/// Bytes that look like TLVs often enough to get past the first node.
Uint8List _random(Random random) {
  const tags = [
    0x30,
    0x31,
    0x02,
    0x04,
    0x03,
    0x0c,
    0x06,
    0x05,
    0x01,
    0x09,
    0x17,
    0x18,
    0xa0,
    0x24,
    0x80
  ];
  final out = BytesBuilder();
  final count = 1 + random.nextInt(6);
  for (var i = 0; i < count; i++) {
    switch (random.nextInt(10)) {
      case 0:
        out.addByte(random.nextInt(256));
      case 1:
        out.add([tags[random.nextInt(tags.length)], 0x80]);
      case 2:
        out.add([0x00, 0x00]);
      default:
        final length = random.nextInt(8);
        out.add([
          tags[random.nextInt(tags.length)],
          random.nextInt(4) == 0 ? random.nextInt(12) : length
        ]);
        for (var j = 0; j < length; j++) {
          out.addByte(random.nextInt(5) == 0 ? random.nextInt(256) : random.nextInt(8));
        }
    }
  }
  return out.toBytes();
}

void _readAll(Nodes nodes) {
  for (final node in nodes.descendants()) {
    try {
      switch (node.tagClass == Classes.universal ? node.tagNumber : -1) {
        case 1:
          node.readBoolean();
        case 2:
          node.readInteger();
        case 3:
          node.readBitString();
        case 4:
          node.readOctetString();
        case 5:
          node.readNull();
        case 6:
          node.readObjectIdentifier();
        case 9:
          node.readReal();
        case 12:
          node.readString();
        case 23:
          node.readUtcTime();
        case 24:
          node.readGeneralizedTime();
      }
    } on Asn1ParseException {
      // Not a value of its type.
    }
    node.tryParseSubNodes();
    node.toString();
  }
}

void run() {
  test('random data: nodes or Asn1ParseException, and the nodes are written and read again', () {
    final random = Random(20261213);
    const options = [
      DecodeOptions.none,
      DecodeOptions.requireDer,
      DecodeOptions.requireCer,
      DecodeOptions.lazy,
      DecodeOptions.noData,
    ];
    var decoded = 0;
    for (var i = 0; i < 200000; i++) {
      final data = _random(random);
      for (final option in options) {
        try {
          final nodes = decode(data, options: option);
          _readAll(nodes);
          if (option == DecodeOptions.noData) {
            continue;
          }
          decoded++;
          // What BER writes of decoded nodes is the data.
          expect(encode(nodes, EncodingRules.ber), data);
          // What DER and CER write is DER and CER, and is written the same again. A string in
          // segments whose segments are not valid can't be written by them.
          for (final rules in [EncodingRules.der, EncodingRules.cer]) {
            Uint8List written;
            try {
              written = encode(nodes, rules);
            } on Asn1ParseException {
              continue;
            }
            final again = decode(written);
            expect(encode(again, rules), written);
          }
        } on Asn1ParseException {
          // Not valid: that is an answer.
        }
      }
    }
    check(decoded > 20000, 'Only $decoded were decoded.');
  });
}

void main() {
  run();
  finish();
}
