// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

import 'dart:typed_data';

import 'package:miniber/miniber.dart';
import 'package:test/test.dart';

String module(String body) => 'M DEFINITIONS ::= BEGIN $body END';

Matcher throwsArgumentWith(String text) => throwsA(isA<ArgumentError>()
    .having((e) => e.message?.toString() ?? e.toString(), 'message', contains(text)));

Matcher throwsParseWith(String text) =>
    throwsA(isA<Asn1ParseException>().having((e) => e.message, 'message', contains(text)));

/// The octets written as hexadecimal digits, with spaces among them.
Uint8List bytesOf(String hex) =>
    Uint8List.fromList([for (final octet in hex.split(' ')) int.parse(octet, radix: 16)]);

void main() {
  test('WITH COMPONENTS: a component that is not listed must be absent', () {
    final schema = Asn1Schema.parse([
      module('S ::= SEQUENCE { a INTEGER, b INTEGER OPTIONAL } (WITH COMPONENTS { a }) '
          'C ::= CHOICE { a INTEGER, b BOOLEAN } (WITH COMPONENTS { a OPTIONAL }) '
          'D ::= CHOICE { a INTEGER, b BOOLEAN } (WITH COMPONENTS { ..., a ABSENT })')
    ]);
    expect(schema.encode('S', {'a': 1}, checkConstraints: true), bytesOf('30 03 02 01 01'));
    expect(() => schema.encode('S', {'a': 1, 'b': 2}, checkConstraints: true),
        throwsArgumentWith('the presence of b is not allowed by the constraint'));
    expect(
        schema.encode('C', const Asn1Choice('a', 1), checkConstraints: true), bytesOf('02 01 01'));
    expect(() => schema.encode('C', const Asn1Choice('b', true), checkConstraints: true),
        throwsArgumentWith('the presence of b is not allowed by the constraint'));
    expect(schema.encode('D', const Asn1Choice('b', true), checkConstraints: true),
        bytesOf('01 01 FF'));
    expect(() => schema.encode('D', const Asn1Choice('a', 1), checkConstraints: true),
        throwsArgumentWith('the presence of a is not allowed by the constraint'));
  });

  test('a REAL is encoded from a BigInt as from a number', () {
    final schema = Asn1Schema.parse([module('R ::= REAL')]);
    expect(schema.encode('R', BigInt.two), schema.encode('R', 2.0));
  });

  test('the components of a SET of a node read without rules are checked for their order', () {
    final schema = Asn1Schema.parse(
        ['M DEFINITIONS IMPLICIT TAGS ::= BEGIN S ::= SET { a [0] INTEGER, b [1] INTEGER } END']);
    final node = decode(bytesOf('31 06 81 01 02 80 01 01'))[0];
    expect(schema.decodeNode(node, 'S').field('a')!.value, BigInt.one);
    expect(() => schema.decodeNode(node, 'S', options: DecodeOptions.requireDer),
        throwsParseWith('Not valid DER: SET components must be in tag order (10.3)'));
  });

  test('the identifying component of a table constraint can be inside another component', () {
    const classes =
        'C ::= CLASS { &id INTEGER UNIQUE, &Type } WITH SYNTAX { &Type IDENTIFIED BY &id } '
        'Set C ::= { { BOOLEAN IDENTIFIED BY 1 } | { INTEGER IDENTIFIED BY 2 } } ';
    for (final id in ['C.&id({Set})', 'INTEGER']) {
      final schema = Asn1Schema.parse([
        module('$classes S ::= SEQUENCE { head SEQUENCE { id $id }, '
            'value C.&Type({Set}{@head.id}) }')
      ]);
      final data = schema.encode('S', {
        'head': {'id': 1},
        'value': true,
      });
      expect(data, bytesOf('30 08 30 03 02 01 01 01 01 FF'), reason: id);
      expect(schema.decode(data, 'S').field('value')!.definedValue!.value, true, reason: id);
      // A name that is not there, and a value that is not a map: the value is left as it is.
      expect(
          () => schema.encode('S', {
                'head': {'other': 1},
                'value': true,
              }),
          throwsA(isA<ArgumentError>()),
          reason: id);
    }
  });

  test('contents constraints inside contents constraints have a limit', () {
    final schema = Asn1Schema.parse([module('T ::= OCTET STRING (CONTAINING T)')]);
    var data = bytesOf('04 00');
    for (var i = 0; i < 20; i++) {
      data = Uint8List.fromList([0x04, data.length, ...data]);
    }
    expect(schema.decode(data, 'T').value, isA<Uint8List>());
    expect(() => schema.decode(data, 'T', options: DecodeOptions.checkConstraints),
        throwsParseWith('contents constraints nested more than 16 levels'));
  });

  test('generated code: a string type as an implicit tag, components without a name', () {
    final code = generateDart([
      module('T ::= SEQUENCE { s [UNIVERSAL 12] IMPLICIT OCTET STRING } '
          'U ::= SEQUENCE { INTEGER, BOOLEAN }')
    ]);
    final text = code.files.map((f) => f.text).join();
    expect(text, contains('Asn1Codec.octetsOfText('));
    expect(text, contains('/// The component without a name.'));
    expect(code.warnings, isEmpty);
  });
}
