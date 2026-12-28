// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

import 'dart:typed_data';

import 'package:miniber/miniber.dart';
import 'package:test/test.dart';

Matcher throwsParseWith(String text) =>
    throwsA(isA<Asn1ParseException>().having((e) => e.message, 'message', contains(text)));

final schema = Asn1Schema.parse([
  '''
Text DEFINITIONS AUTOMATIC TAGS ::= BEGIN
  B ::= BOOLEAN
  E ::= ENUMERATED { low(0), high(1) }
  R ::= REAL
  N ::= NULL
  C ::= CHOICE { flag BOOLEAN, count INTEGER }
  Nulls ::= SEQUENCE OF NULL
  Flags ::= BIT STRING (SIZE (8))
  Holder ::= SEQUENCE { big INTEGER OPTIONAL, missing BOOLEAN DEFAULT TRUE, empty N OPTIONAL }
END'''
]);

void main() {
  test('JSON values of another kind are refused, each with what was expected', () {
    expect(() => schema.fromJson('1', 'B'), throwsParseWith('B: true or false expected'));
    expect(() => schema.fromJson('true', 'E'), throwsParseWith('the name of an item expected'));
    expect(() => schema.fromJson('true', 'R'),
        throwsParseWith('a number, "INF", "-INF", "NaN" or "-0" expected'));
    expect(() => schema.fromJson('"x"', 'R'),
        throwsParseWith('a number, "INF", "-INF", "NaN" or "-0" expected'));
    expect(() => schema.fromJson('{"flag":true,"count":1}', 'C'),
        throwsParseWith('an object with one member, the alternative, expected'));
    expect(() => schema.fromJson('"a\\', 'B'), throwsParseWith('string not closed (position 0)'));
  });

  test('the special values of a REAL and a BIT STRING of a fixed size are written as JSON', () {
    expect(schema.toJson('R', double.nan), '"NaN"');
    expect(schema.toJson('R', double.negativeInfinity), '"-INF"');
    expect(schema.toJson('Flags', BitString(Uint8List.fromList([0xa5]))), '"A5"');
    expect(schema.fromJson('"A5"', 'Flags').bits.toString(), '10100101');
  });

  test('NULL items, a negative zero and what is not a value are read from XML', () {
    expect(schema.toXml('Nulls', [null, null]), '<Nulls><NULL/><NULL/></Nulls>');
    expect(schema.fromXml('<Nulls><NULL/><NULL/></Nulls>', 'Nulls').items, hasLength(2));
    final zero = schema.fromXml('<R>-0</R>', 'R').real;
    expect(zero, 0);
    expect(zero.isNegative, isTrue);
    expect(() => schema.fromXml('<C>1</C>', 'C'),
        throwsParseWith('C: the element of an alternative expected (line 1, position 2).'));
    expect(() => schema.fromXml('<N>x</N>', 'N'),
        throwsParseWith('N: an empty element expected (line 1, position 2).'));
  });

  test('a long INTEGER and absent values are described without their digits', () {
    final element = schema.decode(schema.encode('Holder', {'big': BigInt.one << 600}), 'Holder');
    expect(element.field('big').toString(), '<INTEGER, 76 bytes>');
    expect(element.field('missing').toString(), 'TRUE');
    expect(schema.decode(schema.encode('Holder', {'empty': null}), 'Holder').toString(),
        contains('NULL'));
  });
}
