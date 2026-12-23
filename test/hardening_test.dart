// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

import 'dart:typed_data';

import 'package:miniber/miniber.dart';
import 'package:test/test.dart';

String module(String body) => 'M DEFINITIONS ::= BEGIN $body END';

Matcher throwsSchemaWith(String text) => throwsA(isA<Asn1SchemaException>()
    .having((e) => e.message, 'message', contains(text))
    .having((e) => e.moduleName, 'moduleName', 'M'));

void main() {
  test('types and values without end are an error when the modules are read', () {
    final cases = {
      'B ::= SEQUENCE { b SEQUENCE { COMPONENTS OF B } }':
          'COMPONENTS OF refers back to the type itself',
      'B ::= SEQUENCE { b SEQUENCE OF SEQUENCE { COMPONENTS OF C } } C ::= SEQUENCE { COMPONENTS OF B }':
          'COMPONENTS OF refers back to the type itself',
      'A ::= SEQUENCE { a A DEFAULT {} }': 'The DEFAULT of component a holds the component itself',
      'A ::= SEQUENCE { a A DEFAULT {}, b A DEFAULT {} }':
          'The DEFAULT of component a holds the component itself',
      'A ::= SEQUENCE { a B DEFAULT {} } B ::= SEQUENCE { b A DEFAULT {} }':
          'holds the component itself',
      // 200,000 levels: the stack, before the levels were counted.
      'T ::= ${'INSTANCE OF ' * 200000}X': 'nested more than 100 levels',
    };
    cases.forEach((body, message) {
      expect(() => Asn1Schema.parse([module(body)]), throwsSchemaWith(message));
    });
  });

  test('COMPONENTS OF in a chain has a limit', () {
    String chain(int count) => module([
          for (var i = 0; i < count; i++) 'T$i ::= SEQUENCE { COMPONENTS OF T${i + 1} }',
          'T$count ::= SEQUENCE { a NULL }',
        ].join(' '));
    expect([
      for (final c in Asn1Schema.parse([chain(100)]).getType('T0').components) c.name
    ], [
      'a'
    ]);
    expect(() => Asn1Schema.parse([chain(5000)]),
        throwsSchemaWith('COMPONENTS OF nested more than 100 levels'));
  });

  test('COMPONENTS OF inside another type is still read', () {
    final schema = Asn1Schema.parse([
      module('B ::= SEQUENCE { b P{B} OPTIONAL } P{T} ::= SEQUENCE { COMPONENTS OF T } '
          'X ::= SEQUENCE { x B OPTIONAL, COMPONENTS OF Y } '
          'Y ::= SEQUENCE { y SEQUENCE OF SEQUENCE { COMPONENTS OF Z } } '
          'Z ::= SEQUENCE { z INTEGER DEFAULT 3, w Y OPTIONAL }')
    ]);
    expect([for (final c in schema.getType('X').components) c.name], ['x', 'y']);
    final inner = schema.getType('Y').components[0].type.elementType!;
    expect([for (final c in inner.components) c.name], ['z', 'w']);
  });

  test('a type that is its own contents is read for sixteen levels', () {
    final schema = Asn1Schema.parse([module('A ::= OCTET STRING (CONTAINING A)')]);
    // From JSON: the value in the value, for the levels decoding reads; then the octets.
    var expected = Uint8List.fromList([0]);
    for (var i = 0; i <= 16; i++) {
      expected = Node.octetString(expected).encode();
    }
    expect(schema.encodeElement(schema.fromJson('"00"', 'A')), expected);
    // From plain values: the octets must be given at some level.
    expect(() => schema.encode('A', const <Object?>[]), throwsA(isA<ArgumentError>()));
    expect(schema.encode('A', Uint8List.fromList([7])), [4, 1, 7]);
  });

  test('a list of itself has no Dart type', () {
    for (final body in [
      'T ::= SEQUENCE OF T',
      'F ::= SET OF SEQUENCE OF F',
      'A ::= SEQUENCE OF B B ::= SET OF A'
    ]) {
      expect(() => generateDart([module(body)]), throwsSchemaWith('is a list of itself'));
    }
    // A list of a type that holds the list is another thing.
    expect(generateDart([module('T ::= SEQUENCE { again SEQUENCE OF T OPTIONAL }')]).files,
        isNotEmpty);
  });

  test('an INTEGER of any length is read and written as it is', () {
    void check(BigInt value) {
      final encoded = Node.bigInteger(value).encode();
      final node = decode(encoded, options: DecodeOptions.requireDer).single; // the fewest octets
      expect(node.readInteger(), value);
    }

    for (var bits = 0; bits <= 300; bits++) {
      for (final d in [-2, -1, 0, 1, 2]) {
        final value = (BigInt.one << bits) + BigInt.from(d);
        check(value);
        check(-value);
      }
    }
    for (var i = -70000; i <= 70000; i += 7) {
      check(BigInt.from(i));
    }
    expect(Node.bigInteger(BigInt.from(-129)).encode(), [2, 2, 0xff, 0x7f]);
    expect(Node.bigInteger(BigInt.from(128)).encode(), [2, 2, 0x00, 0x80]);

    // 200,000 octets took seconds to read: the time grew with the square of the length.
    final large = -((BigInt.one << 3200000) - BigInt.from(12345));
    final watch = Stopwatch()..start();
    final data = Node.bigInteger(large).encode();
    final schema = Asn1Schema.parse([module('T ::= INTEGER')]);
    expect(schema.decode(data, 'T', options: DecodeOptions.requireDer).value, large);
    expect(watch.elapsedMilliseconds, lessThan(5000));
  });
}
