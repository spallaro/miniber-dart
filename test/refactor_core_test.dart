// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

import 'dart:typed_data';

import 'package:miniber/miniber.dart';
import 'package:test/test.dart';

Matcher throwsParseWith(String text) =>
    throwsA(isA<Asn1ParseException>().having((e) => e.message, 'message', contains(text)));

/// The octets written as hexadecimal digits, with spaces among them.
Uint8List bytesOf(String hex) =>
    Uint8List.fromList([for (final octet in hex.split(' ')) int.parse(octet, radix: 16)]);

void main() {
  test('a first subidentifier of more than 7 octets gives the two first arcs', () {
    final node = decode(bytesOf('06 08 81 80 80 80 80 80 80 00'))[0];
    expect(node.readObjectIdentifier(), '2.562949953421232');
    expect(Node.objectIdentifier('2.562949953421232').contents, node.contents);
  });

  test('a binary REAL with an exponent far below zero is zero', () {
    final node = decode(bytesOf('09 0A 83 07 80 00 00 00 00 00 00 01'))[0];
    expect(node.readReal(), 0.0);
  });

  test('the form of the types is checked on headers alone', () {
    final headersDer = DecodeOptions.noData | DecodeOptions.requireDer;
    expect(decode(bytesOf('2B 00'), options: headersDer), isNotEmpty);
    expect(decode(bytesOf('3D 00'), options: headersDer), isNotEmpty);
    expect(decode(bytesOf('1F 23 00'), options: headersDer), isNotEmpty);
    expect(decode(bytesOf('1F 24 00'), options: headersDer), isNotEmpty);
    expect(() => decode(bytesOf('0B 00'), options: headersDer),
        throwsParseWith('must use the constructed form (8.17.1)'));
    expect(() => decode(bytesOf('1D 00'), options: headersDer),
        throwsParseWith('must use the constructed form (8.24.1)'));
    expect(() => decode(bytesOf('3F 23 00'), options: headersDer),
        throwsParseWith('must use the primitive form (8.21.1)'));
    expect(() => decode(bytesOf('3F 24 00'), options: headersDer),
        throwsParseWith('must use the primitive form (8.22.1)'));
  });

  test('only the last segment of a CER BIT STRING has unused bits', () {
    final data = Uint8List.fromList([
      ...bytesOf('23 80 03 82 03 E8 01'),
      ...Uint8List(999),
      ...bytesOf('03 02 00 FF 00 00'),
    ]);
    expect(() => decode(data, options: DecodeOptions.requireCer),
        throwsParseWith('only the last BIT STRING segment can have unused bits (8.6.4)'));
  });
}
