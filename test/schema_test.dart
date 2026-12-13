// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

import 'dart:typed_data';

import 'package:miniber/miniber.dart';
import 'package:test/test.dart';

String hex(Uint8List bytes) =>
    bytes.map((b) => b.toRadixString(16).toUpperCase().padLeft(2, '0')).join(' ');

Uint8List bytes(String text) => Uint8List.fromList(
    [for (final p in text.split(' ').where((p) => p.isNotEmpty)) int.parse(p, radix: 16)]);

final Matcher throwsArgument = throwsA(isA<ArgumentError>());
final Matcher throwsParse = throwsA(isA<Asn1ParseException>());
final Matcher throwsState = throwsA(isA<StateError>());

Matcher throwsArgumentWith(String text) =>
    throwsA(isA<ArgumentError>().having((e) => e.message.toString(), 'message', contains(text)));

Matcher throwsParseWith(String text) =>
    throwsA(isA<Asn1ParseException>().having((e) => e.message, 'message', contains(text)));

final demo = Asn1Schema.parse([
  '''
Demo DEFINITIONS EXPLICIT TAGS ::= BEGIN
  Flags ::= BIT STRING { read(0), write(1), exec(2) }
  Level ::= ENUMERATED { low(0), high(1) }
  Rec ::= SEQUENCE { id INTEGER { first(1) }, ok BOOLEAN DEFAULT FALSE, flags Flags DEFAULT '1'B, name [0] UTF8String OPTIONAL,
    when [1] IMPLICIT GeneralizedTime OPTIONAL, ..., extra [5] INTEGER OPTIONAL }
  Bag ::= SET { a INTEGER, b [0] IMPLICIT OCTET STRING, ship-to BOOLEAN DEFAULT TRUE }
  Many ::= SET OF INTEGER
  List ::= SEQUENCE OF UTF8String
  Text ::= PrintableString (SIZE (1..4) ^ FROM ("A".."Z"))
  Pick ::= CHOICE { i INTEGER, s IA5String, n NULL, ... }
  Algo ::= SEQUENCE { algorithm OBJECT IDENTIFIER, parameters ANY DEFINED BY algorithm OPTIONAL }
  Times ::= SEQUENCE { u UTCTime, g GeneralizedTime, d DATE OPTIONAL, t TIME-OF-DAY OPTIONAL, dt DATE-TIME OPTIONAL }
  Misc ::= SEQUENCE { level Level, real REAL OPTIONAL, oid OBJECT IDENTIFIER OPTIONAL, rel RELATIVE-OID OPTIONAL,
    data OCTET STRING OPTIONAL, nothing NULL OPTIONAL, pick Pick OPTIONAL }
  Boxed ::= SEQUENCE { inner OCTET STRING (CONTAINING Level) }
  limit INTEGER ::= 42
END'''
]);

final table = Asn1Schema.parse([
  '''
Tab DEFINITIONS IMPLICIT TAGS ::= BEGIN
  ATTR ::= CLASS { &id OBJECT IDENTIFIER UNIQUE, &Type } WITH SYNTAX { TYPE &Type ID &id }
  at-name ATTR ::= { TYPE UTF8String ID { 1 2 3 1 } }
  at-age ATTR ::= { TYPE INTEGER (0..150) ID { 1 2 3 2 } }
  Known ATTR ::= { at-name | at-age }
  Attribute ::= SEQUENCE { type ATTR.&id({Known}), values SET OF ATTR.&Type({Known}{@type}) }
  One ::= SEQUENCE { type ATTR.&id({Known}), value ATTR.&Type({Known}{@type}) }
  Wrapped ::= SEQUENCE { type ATTR.&id({Known}), value OCTET STRING (CONTAINING ATTR.&Type({Known}{@type})) }
  Outer ::= SEQUENCE { kind ATTR.&id({Known}), inner SEQUENCE { value ATTR.&Type({Known}{@kind}) } }
END'''
]);

void main() {
  test('a schema gives its modules, types and values', () {
    expect(demo.modules.length, 1);
    expect(demo.diagnostics, isEmpty);
    expect(demo.getModule('Demo')!.name, 'Demo');
    expect(demo.getType('Rec').kind, Asn1TypeKind.sequence);
    expect(demo.getType('Demo.Rec'), same(demo.getType('Rec')));
    expect(demo.tryGetType('Nothing'), isNull);
    expect(() => demo.getType('Nothing'), throwsArgument);
    expect(demo.getValue('limit').value.number, BigInt.from(42));
    expect(demo.tryGetValue('nothing'), isNull);
    expect(table.getClass('ATTR').fields.length, 2);
    expect(table.getObject('at-age').get('id')!.value!.objectIdentifier, '1.2.3.2');
    expect(table.getObjectSet('Known').objects.length, 2);
    expect(table.tryGetClass('NONE'), isNull);
    expect(table.tryGetObject('none'), isNull);
    expect(table.tryGetObjectSet('None'), isNull);
  });

  test('a module that is not valid throws Asn1SchemaException with the position', () {
    expect(
        () => Asn1Schema.parse(['Bad DEFINITIONS ::= BEGIN A ::= SEQUENCE { a INTEGER, END']),
        throwsA(isA<Asn1SchemaException>()
            .having((e) => e.line, 'line', 1)
            .having((e) => e.column, 'column', greaterThan(1))
            .having((e) => e.message, 'message', contains('line 1'))));
    expect(() => Asn1Schema.parse(['']), throwsA(isA<Asn1SchemaException>()));
    expect(Asn1Schema.parse(const []).modules, isEmpty);
    // A class where a type is expected, found only when the parameterized type is used.
    expect(
        () => Asn1Schema.parse([
              'M DEFINITIONS ::= BEGIN P{T} ::= SEQUENCE { a T, b CLASS { &id INTEGER } } '
                  'X ::= P{INTEGER} END'
            ]),
        throwsA(isA<Asn1SchemaException>().having((e) => e.message, 'message',
            contains('Information object classes are not supported here.'))));
  });

  test('values are encoded from maps and decoded back', () {
    final when = Asn1Time.fromDateTime(DateTime.utc(2026, 6, 10, 12, 30, 56));
    final data = demo.encode('Rec', {
      'id': 5,
      'ok': true,
      'flags': ['read', 'exec'],
      'name': 'abc',
      'when': when,
    });
    expect(
        hex(data),
        '30 22 02 01 05 01 01 FF 03 02 05 A0 A0 05 0C 03 61 62 63 81 0F 32 30 32 36 30 36 31 30 '
        '31 32 33 30 35 36 5A');
    final rec = demo.decode(data, 'Rec', options: DecodeOptions.requireDer);
    expect(rec.kind, Asn1TypeKind.sequence);
    expect(rec.field('id')!.integer, BigInt.from(5));
    expect(rec.field('id')!.number, 5);
    expect(rec.field('ok')!.boolean, isTrue);
    expect(rec.field('flags')!.namedBits, ['read', 'exec']);
    expect(rec.field('flags')!.bits.toString(), '101');
    expect(rec.get('name')!.text, 'abc');
    expect(rec.get('when')!.time.unixTicks, when.unixTicks);
    expect(rec.get('when')!.text, '20260610123056Z');
    expect(rec.get('extra'), isNull);
    expect(rec.get('name.nothing'), isNull);
    expect(rec.node!.offset, 0);
    expect(rec.name, 'Rec');
  });

  test('DEFAULT values are left out, and given back as defaults', () {
    final data = demo.encode('Rec', {
      'id': 'first',
      'ok': false,
      'flags': BitString(Uint8List.fromList([0x80]), 7),
    });
    expect(hex(data), '30 03 02 01 01');
    final rec = demo.decode(data, 'Rec');
    expect(rec.field('id')!.namedValue, 'first');
    expect(rec.field('ok')!.isDefault, isTrue);
    expect(rec.field('ok')!.boolean, isFalse);
    expect(rec.field('ok')!.node, isNull);
    expect(rec.field('flags')!.bits.toString(), '1');
    expect(rec.toString(), contains('id first(1)'));
  });

  test('field names are matched without hyphens and case', () {
    // DER: the components of a SET in the order of their tags.
    const expected = '31 0A 01 01 00 02 01 01 80 02 AB CD';
    expect(
        hex(demo.encode('Bag', {'a': BigInt.one, 'b': bytes('AB CD'), 'shipTo': false})), expected);
    expect(hex(demo.encode('Bag', {'ship-to': false, 'b': bytes('AB CD'), 'a': 1})), expected);
    expect(hex(demo.encode('Bag', {'a': 1, 'b': bytes('AB CD'), 'ship_to': true})),
        '31 07 02 01 01 80 02 AB CD');
    expect(() => demo.encode('Bag', {'a': 1, 'b': bytes('AB'), 'other': 1}),
        throwsArgumentWith('other is not a component'));
    expect(() => demo.encode('Bag', {'a': 1}), throwsArgumentWith('component b is missing'));
    expect(() => demo.encode('Bag', 5), throwsArgument);
  });

  test('lists, SET OF in DER order, choices', () {
    expect(hex(demo.encode('Many', [3, 1, 2])), '31 09 02 01 01 02 01 02 02 01 03');
    expect(hex(demo.encode('Many', {BigInt.two, BigInt.one})), '31 06 02 01 01 02 01 02');
    expect(hex(demo.encode('List', ['a', 'b'])), '30 06 0C 01 61 0C 01 62');
    expect(() => demo.encode('List', 'ab'), throwsArgument);
    expect(
        () => demo.encode('List', [1]), throwsArgumentWith('List[0]: expected String, found int'));
    expect(hex(demo.encode('Pick', const Asn1Choice('i', 7))), '02 01 07');
    expect(hex(demo.encode('Pick', {'s': 'hi'})), '16 02 68 69');
    expect(hex(demo.encode('Pick', {'n': null})), '05 00');
    expect(() => demo.encode('Pick', {'z': 1}), throwsArgumentWith('z is not an alternative'));
    expect(() => demo.encode('Pick', 7), throwsArgument);
    final unknown = demo.decode(bytes('04 01 00'), 'Pick');
    expect(unknown.choice, isNull);
    expect(unknown.chosen!.name, '?');
    expect(hex(demo.encodeElement(unknown)), '04 01 00');
    final picked = demo.decode(bytes('02 01 07'), 'Pick');
    expect(picked.choice, 'i');
    expect(picked.integer, BigInt.from(7));
    expect(picked.get('i')!.integer, BigInt.from(7));
    expect(picked.toString(), 'i : 7');
  });

  test('the other types', () {
    final value = {
      'level': 'high',
      'real': 1.5,
      'oid': '1.2.840.113549',
      'rel': '5.6',
      'data': bytes('01 02'),
      'nothing': null,
      'pick': const Asn1Choice('s', 'x'),
    };
    final data = demo.encode('Misc', value);
    final misc = demo.decode(data, 'Misc', options: DecodeOptions.requireDer);
    expect(misc.field('level')!.namedValue, 'high');
    expect(misc.field('level')!.number, 1);
    expect(misc.field('real')!.real, 1.5);
    expect(misc.field('oid')!.objectIdentifier, '1.2.840.113549');
    expect(misc.field('rel')!.objectIdentifier, '5.6');
    expect(misc.field('data')!.bytes, bytes('01 02'));
    expect(misc.field('nothing')!.value, isNull);
    expect(misc.field('nothing')!.kind, Asn1TypeKind.asn1Null);
    expect(misc.field('pick')!.text, 'x');
    expect(hex(demo.encodeElement(misc)), hex(data));
    expect(hex(demo.encode('Misc', {'level': 0, 'real': Node.real(2)})),
        '30 08 0A 01 00 09 03 80 01 01');
    expect(() => demo.encode('Misc', {'level': 'none'}),
        throwsArgumentWith('none is not a named number'));
    expect(() => demo.encode('Misc', {'level': 1.5}), throwsArgument);
    expect(() => demo.encode('Misc', {'level': 0, 'oid': '9.9'}), throwsArgument);
    expect(() => demo.encode('Misc', {'level': 0, 'oid': 5}), throwsArgument);
    expect(() => demo.encode('Misc', {'level': 0, 'rel': 5}), throwsArgument);
    expect(() => demo.encode('Misc', {'level': 0, 'data': 'x'}), throwsArgument);
    expect(() => demo.encode('Misc', {'level': 0, 'real': 'x'}), throwsArgument);
  });

  test('accessors of the wrong kind throw StateError', () {
    final misc = demo.decode(demo.encode('Misc', {'level': 1, 'data': bytes('01')}), 'Misc');
    final level = misc.field('level')!;
    expect(
        () => level.boolean,
        throwsA(isA<StateError>()
            .having((e) => e.message, 'message', matches(r'level is ENUMERATED .* not BOOLEAN'))));
    expect(() => level.text, throwsState);
    expect(() => level.bytes, throwsState);
    expect(() => level.real, throwsState);
    expect(() => level.bits, throwsState);
    expect(() => level.objectIdentifier, throwsState);
    expect(() => level.time, throwsState);
    expect(() => level.timeOfDay, throwsState);
    expect(() => misc.field('data')!.integer, throwsState);
    final big = demo.decode(bytes('02 09 01 00 00 00 00 00 00 00 00'), 'Pick');
    expect(big.integer, BigInt.two.pow(64));
    expect(() => big.number, throwsParse);
  });

  test('times', () {
    final u = DateTime.utc(2026, 12, 11, 8, 30);
    final data = demo.encode('Times', {
      'u': u,
      'g': Asn1Time.fromDateTime(u),
      'd': '2026-12-11',
      't': '08:30:15',
      'dt': '2026-12-11T08:30:15',
    });
    final times = demo.decode(data, 'Times');
    expect(times.field('u')!.text, '261211083000Z');
    expect(times.field('u')!.time.dateTime, u);
    expect(times.field('g')!.text, '20261211083000Z');
    expect(times.field('d')!.time.dateTime, DateTime.utc(2026, 12, 11));
    expect(times.field('t')!.timeOfDay, 8 * 3600 + 30 * 60 + 15);
    expect(times.field('dt')!.time.dateTime, DateTime.utc(2026, 12, 11, 8, 30, 15));
    expect(hex(demo.encodeElement(times)), hex(data));
    final bad = demo.decode(demo.encode('Times', {'u': u, 'g': u, 'd': '2026-13-41'}), 'Times');
    expect(() => bad.field('d')!.time, throwsParse);
    expect(() => demo.encode('Times', {'u': 5, 'g': u}), throwsArgument);
    expect(hex(demo.encode('Times', {'u': '261211083000Z', 'g': u})).substring(0, 14),
        '30 20 17 0D 32');
  });

  test('constraints are checked when asked', () {
    expect(hex(demo.encode('Text', 'AB', checkConstraints: true)), '13 02 41 42');
    expect(hex(demo.encode('Text', 'ABCDE')), '13 05 41 42 43 44 45');
    expect(
        () => demo.encode('Text', 'ABCDE', checkConstraints: true),
        throwsA(isA<ArgumentError>().having(
            (e) => e.message,
            'message',
            'Text: the size 5 is not allowed by the constraint '
                '(SIZE (1..4) ^ FROM ("A".."Z")).')));
    expect(() => demo.decode(bytes('13 02 41 62'), 'Text', options: DecodeOptions.checkConstraints),
        throwsParseWith("the character 'b'"));
    expect(demo.decode(bytes('13 02 41 62'), 'Text').text, 'Ab');
  });

  test('value ranges are checked by strict decoding, with MIN and MAX too', () {
    final ranges = Asn1Schema.parse([
      'R DEFINITIONS ::= BEGIN top INTEGER ::= 9 '
          'A ::= INTEGER (1..MAX) B ::= INTEGER (MIN..top) C ::= INTEGER (1..9) '
          'D ::= INTEGER (1..5 | 8) END'
    ]);
    const der = DecodeOptions.requireDer;
    expect(ranges.decode(bytes('02 01 00'), 'A').integer, BigInt.zero);
    expect(ranges.decode(bytes('02 01 01'), 'A', options: der).integer, BigInt.one);
    expect(() => ranges.decode(bytes('02 01 00'), 'A', options: der),
        throwsParseWith('the INTEGER is out of the range (1..MAX) (X.680 51.4)'));
    expect(ranges.decode(bytes('02 01 80'), 'B', options: der).number, -128);
    expect(() => ranges.decode(bytes('02 01 0A'), 'B', options: der), throwsParse);
    expect(() => ranges.decode(bytes('02 01 0A'), 'C', options: der), throwsParse);
    // Not a range alone: checked only with the constraints.
    expect(ranges.decode(bytes('02 01 07'), 'D', options: der).number, 7);
    expect(() => ranges.decode(bytes('02 01 07'), 'D', options: DecodeOptions.checkConstraints),
        throwsParse);
  });

  test('ANY DEFINED BY with a table of types', () {
    final data =
        demo.encode('Algo', {'algorithm': '1.2.3', 'parameters': Node.bigInteger(BigInt.from(7))});
    expect(hex(data), '30 07 06 02 2A 03 02 01 07');
    final plain = demo.decode(data, 'Algo');
    expect(plain.field('parameters')!.definedValue, isNull);
    expect(plain.field('parameters')!.value, isA<Node>());
    expect(
        () => demo.decode(data, 'Algo', definedBy: {'1.2.3': demo.getType('Level')}), throwsParse);
    final typed = demo.decode(data, 'Algo', definedBy: {
      '1.2.3': demo.getType('Rec').components[0].type,
      '9.9': demo.getType('Level'),
    });
    expect(typed.field('parameters')!.definedValue!.integer, BigInt.from(7));
    expect(typed.toString(), contains('-- 7'));
    expect(hex(demo.encode('Algo', {'algorithm': '1.2.3', 'parameters': bytes('02 01 07')})),
        hex(data));
    expect(hex(demo.encodeElement(typed)), hex(data));
    expect(() => demo.encode('Algo', {'algorithm': '1.2.3', 'parameters': 7}), throwsArgument);
    expect(() => demo.encode('Algo', {'algorithm': '1.2.3', 'parameters': bytes('02 01 07 05 00')}),
        throwsArgument);
    expect(() => demo.encode('Algo', {'algorithm': '1.2.3', 'parameters': bytes('02 05 07')}),
        throwsArgument);
  });

  test('open types are encoded and decoded with the type the object set gives', () {
    final data = table.encode('Attribute', {
      'type': '1.2.3.2',
      'values': [40, 41],
    });
    expect(hex(data), '30 0D 06 03 2A 03 02 31 06 02 01 28 02 01 29');
    final attribute = table.decode(data, 'Attribute');
    expect(attribute.field('values')!.items.map((i) => i.definedValue!.integer),
        [BigInt.from(40), BigInt.from(41)]);
    expect(hex(table.encodeElement(attribute)), hex(data));

    final one = table.encode('One', {'type': '1.2.3.1', 'value': 'abc'});
    expect(hex(one), '30 0A 06 03 2A 03 01 0C 03 61 62 63');
    expect(table.decode(one, 'One').field('value')!.definedValue!.text, 'abc');
    expect(hex(table.encode('One', {'type': '1.2.3.1', 'value': Node.asn1Null()})),
        '30 07 06 03 2A 03 01 05 00');

    final wrapped = table.encode('Wrapped', {'type': '1.2.3.2', 'value': 40});
    expect(hex(wrapped), '30 0A 06 03 2A 03 02 04 03 02 01 28');
    expect(table.decode(wrapped, 'Wrapped').field('value')!.definedValue!.integer, BigInt.from(40));

    final outer = table.encode('Outer', {
      'kind': '1.2.3.2',
      'inner': {'value': 40},
    });
    expect(hex(outer), '30 0A 06 03 2A 03 02 30 03 02 01 28');
    expect(table.decode(outer, 'Outer').get('inner.value')!.definedValue!.integer, BigInt.from(40));

    expect(() => table.encode('One', {'type': '1.2.3.9', 'value': 'abc'}), throwsArgument);
    expect(
        () => table.decode(bytes('30 07 06 03 2A 03 09 05 00'), 'One',
            options: DecodeOptions.checkConstraints),
        throwsParseWith('not of an object of the set Known'));
  });

  test('contents constraints', () {
    final data = demo.encode('Boxed', {'inner': 'high'});
    expect(hex(data), '30 05 04 03 0A 01 01');
    final boxed = demo.decode(data, 'Boxed');
    expect(boxed.field('inner')!.definedValue!.namedValue, 'high');
    expect(hex(demo.encode('Boxed', {'inner': bytes('0A 01 01')})), hex(data));
    expect(hex(demo.encodeElement(boxed)), hex(data));
  });

  test('decoded elements are mixed with new values', () {
    final rec = demo.decode(demo.encode('Rec', {'id': 5, 'name': 'abc'}), 'Rec');
    final changed = demo.encode('Rec', {'id': 6, 'name': rec.field('name')});
    expect(hex(changed), '30 0A 02 01 06 A0 05 0C 03 61 62 63');
    final withUnknown = demo.decode(bytes('30 06 02 01 05 87 01 00'), 'Rec');
    expect(withUnknown.unknownExtensions.length, 1);
    expect(hex(demo.encodeElement(withUnknown)), '30 06 02 01 05 87 01 00');
    final fields = Asn1Fields({'id': 9});
    fields.unknownExtensions.add(Node.asn1Null());
    expect(hex(demo.encode('Rec', fields)), '30 05 02 01 09 05 00');
  });

  test('nodes: toNode and decodeNode', () {
    final node = demo.toNode('Many', [1]);
    expect(demo.decodeNode(node, demo.getType('Many')).items[0].integer, BigInt.one);
    final nodes = decode(bytes('31 03 02 01 05'));
    expect(demo.decodeNode(nodes[0], 'Many', options: DecodeOptions.requireDer).items.length, 1);
    expect(() => demo.toNode(5, 1), throwsArgument);
    expect(() => demo.decode(bytes(''), 'Many'), throwsParseWith('No value in the data'));
    expect(() => demo.decode(bytes('05 00 05 00'), 'Many'),
        throwsParseWith('The data holds 2 values, one expected (offset 2)'));
    expect(() => demo.decode(bytes('31 03 02 01 05'), 'Many', maxNodes: 1), throwsParse);
    // Lazy changes nothing: the schema reads all it needs at once.
    expect(
        demo
            .decode(bytes('31 03 02 01 05'), 'Many',
                options: DecodeOptions.lazy | DecodeOptions.requireDer)
            .items
            .length,
        1);
  });

  test('bit strings from bytes, and without the zero bits at the end', () {
    expect(hex(demo.encode('Flags', Uint8List.fromList([0xa0]))), '03 02 05 A0');
    expect(hex(demo.encode('Flags', const <String>[])), '03 01 00');
    expect(hex(demo.encode('Flags', ['write'])), '03 02 06 40');
    expect(() => demo.encode('Flags', ['fly']), throwsArgumentWith('fly is not a named bit'));
    expect(() => demo.encode('Flags', 5), throwsArgument);
  });
}
