// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

import 'dart:convert';
import 'dart:typed_data';

import 'package:miniber/miniber.dart';
import 'package:test/test.dart';

String module(String body) => 'M DEFINITIONS ::= BEGIN $body END';

Matcher throwsSchemaWith(String text) => throwsA(isA<Asn1SchemaException>()
    .having((e) => e.message, 'message', contains(text))
    .having((e) => e.moduleName, 'moduleName', 'M'));

Matcher throwsParseWith(String text) =>
    throwsA(isA<Asn1ParseException>().having((e) => e.message, 'message', contains(text)));

/// The octets written as hexadecimal digits, with spaces among them.
Uint8List bytesOf(String hex) =>
    Uint8List.fromList([for (final octet in hex.split(' ')) int.parse(octet, radix: 16)]);

/// Runs an action that has to end within the seconds given: far more than it takes.
void within(int seconds, void Function() action) {
  final watch = Stopwatch()..start();
  action();
  expect(watch.elapsedMilliseconds, lessThan(seconds * 1000));
}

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

  test('an INTEGER is written as text with the characters that are read back', () {
    final schema = Asn1Schema.parse([
      module('T ::= INTEGER E ::= ENUMERATED { a(0), ... } '
          'S ::= SEQUENCE { a SEQUENCE OF CHOICE { i T, e E } }')
    ]);
    Matcher throwsParse(String name) => throwsA(isA<Asn1ParseException>().having(
        (e) => e.message,
        'message',
        '$name: the integer is too long to be written as text (more than 4096 characters).'));
    final most = BigInt.from(10).pow(4096) - BigInt.one; // 4096 digits
    final least = -(BigInt.from(10).pow(4095) - BigInt.one); // the sign and 4095 digits
    for (final value in [most, least, BigInt.zero, -BigInt.one, BigInt.one << 13605]) {
      final text = '$value';
      final element = schema.decode(schema.encode('T', value), 'T');
      expect(schema.elementToJson(element), text);
      expect(schema.elementToXml(element), '<T>$text</T>');
      expect(schema.toJson('T', value), text);
      expect(schema.fromJson(text, 'T').integer, value);
      expect(schema.fromXml('<T>$text</T>', 'T').integer, value);
      final item = Node.primitive(Tag.enumerated, Node.bigInteger(value).contents!).encode();
      expect(schema.elementToJson(schema.decode(item, 'E')), value == BigInt.zero ? '"a"' : text);
    }
    // One character more, with as many octets and with one more; then far more.
    for (final value in [
      most + BigInt.one,
      least - BigInt.one,
      -BigInt.from(10).pow(4095),
      (BigInt.one << 13607) - BigInt.one, // 13607 bits: the most that are converted
      BigInt.one << 13607,
      -(BigInt.one << 13607) - BigInt.one,
      BigInt.one << 20000,
    ]) {
      final text = '$value';
      final element = schema.decode(schema.encode('T', value), 'T');
      expect(() => schema.elementToJson(element), throwsParse('T'));
      expect(() => schema.elementToXml(element), throwsParse('T'));
      expect(() => schema.toJson('T', element), throwsParse('T'));
      expect(() => schema.toXml(element, null), throwsParse('T'));
      // Given by the caller, it is an error of the data all the same: the number is a value
      // like the others.
      expect(() => schema.toJson('T', value), throwsParse('T'));
      expect(() => schema.toXml('T', value), throwsParse('T'));
      expect(() => schema.fromJson(text, 'T'), throwsA(isA<Asn1ParseException>()));
      expect(() => schema.fromXml('<T>$text</T>', 'T'), throwsA(isA<Asn1ParseException>()));
      final item = Node.primitive(Tag.enumerated, Node.bigInteger(value).contents!).encode();
      expect(() => schema.elementToJson(schema.decode(item, 'E')), throwsParse('E'));
      expect(() => schema.elementToXml(schema.decode(item, 'E')), throwsParse('E'));
    }

    // 400,000 octets, in a value and inside one: writing the digits took a minute.
    final large = Node.bigInteger(-(BigInt.one << 3200000)).encode();
    final item = Uint8List.fromList(large)..[0] = 0x0a;
    final inside = Node.sequence([
      Node.sequence([decode(item).single, decode(large).single])
    ]).encode();
    final watch = Stopwatch()..start();
    expect(() => schema.elementToJson(schema.decode(large, 'T')), throwsParse('T'));
    expect(() => schema.elementToXml(schema.decode(large, 'T')), throwsParse('T'));
    expect(() => schema.elementToJson(schema.decode(item, 'E')), throwsParse('E'));
    expect(() => schema.elementToXml(schema.decode(item, 'E')), throwsParse('E'));
    expect(() => schema.elementToJson(schema.decode(inside, 'S')), throwsParse('e'));
    expect(() => schema.elementToXml(schema.decode(inside, 'S'), indented: true), throwsParse('e'));
    expect(watch.elapsedMilliseconds, lessThan(5000));
  });

  test('a decoded element that can\'t be encoded or written is an error of the data', () {
    final schema = Asn1Schema.parse([
      module('P ::= PrintableString V ::= VisibleString N ::= NumericString I ::= IA5String '
          'U ::= UTF8String S ::= SEQUENCE { p P, u U OPTIONAL }')
    ]);
    Matcher throwsParse(String text) =>
        throwsA(isA<Asn1ParseException>().having((e) => e.message, 'message', contains(text)));
    // Decoding doesn't check the characters of a string: encoding does.
    final cases = {
      'P': [0x13, 0x01, 0x00],
      'V': [0x1a, 0x01, 0x00],
      'N': [0x12, 0x01, 0x41],
      'I': [0x16, 0x01, 0x80],
      'S': [0x30, 0x03, 0x13, 0x01, 0x2a],
    };
    cases.forEach((type, data) {
      final element = schema.decode(Uint8List.fromList(data), type);
      expect(() => schema.encodeElement(element), throwsParse('is not allowed in'), reason: type);
      expect(() => schema.encodeElement(element, rules: EncodingRules.ber),
          throwsParse('is not allowed in'),
          reason: type);
      expect(() => schema.toJson(type, element), throwsParse('is not allowed in'), reason: type);
      expect(() => schema.toXml(type, element), throwsParse('is not allowed in'), reason: type);
      // Inside values of the caller, it is the caller's.
      expect(() => schema.encode(type, element), throwsArgumentError, reason: type);
    });
    expect(() => schema.encode('P', '\u0000'), throwsArgumentError);
    // A character XML can't have, in a string that has every character.
    final element =
        schema.decode(Uint8List.fromList([0x30, 0x06, 0x13, 0x01, 0x41, 0x0c, 0x01, 0x01]), 'S');
    expect(schema.encodeElement(element), [0x30, 0x06, 0x13, 0x01, 0x41, 0x0c, 0x01, 0x01]);
    expect(schema.elementToJson(element), r'{"p":"A","u":"\u0001"}');
    expect(() => schema.elementToXml(element), throwsParse("Character U+0001 can't be written"));
    expect(() => schema.toXml('S', element), throwsParse("Character U+0001 can't be written"));
    expect(() => schema.toXml('S', {'p': 'A', 'u': '\u0001'}), throwsArgumentError);
    expect(() => schema.toXml('S', {'p': 'A', 'u': element.field('u')}), throwsArgumentError);
  });

  // ---------------------------------------------------------------
  // The limits of a call, in the contents of a string too.
  // ---------------------------------------------------------------

  test('tryParseSubNodes has the limits of decode', () {
    // OCTET STRING { SEQUENCE { SEQUENCE { NULL } }, NULL }: 4 nodes, 3 levels, in the contents.
    final node = decode(bytesOf('04 08 30 04 30 02 05 00 05 00'))[0];
    expect(node.tryParseSubNodes(DecodeOptions.none, 3, 4), hasLength(2));
    expect(node.tryParseSubNodes(DecodeOptions.none, 2, 4), isNull);
    expect(node.tryParseSubNodes(DecodeOptions.none, 3, 3), isNull);
    expect(node.tryParseSubNodes(), hasLength(2));
    // The same for a node that was built.
    final built = Node.octetString(bytesOf('30 04 30 02 05 00 05 00'));
    expect(built.tryParseSubNodes(DecodeOptions.none, 3, 3), isNull);
    expect(built.tryParseSubNodes(DecodeOptions.none, 3, 4), hasLength(2));
    // Limits that are not limits are an error of the caller.
    expect(() => node.tryParseSubNodes(DecodeOptions.none, 0, 4), throwsRangeError);
    expect(() => node.tryParseSubNodes(DecodeOptions.none, 3, 0), throwsRangeError);
    // A million empty values in the contents: not read beyond the limit.
    final many = Uint8List(2000000);
    for (var i = 0; i < many.length; i += 2) {
      many[i] = 0x05;
    }
    expect(Node.octetString(many).tryParseSubNodes(DecodeOptions.none, defaultMaxDepth, 10000),
        isNull);
  });

  for (final options in [
    DecodeOptions.none,
    DecodeOptions.checkConstraints,
    DecodeOptions.requireDer
  ]) {
    test('the limits of a schema decode hold inside the contents of a string ($options)', () {
      final schema = Asn1Schema.parse([
        module('W ::= OCTET STRING (CONTAINING L)  L ::= SEQUENCE OF NULL  '
            'B ::= BIT STRING (CONTAINING L)  '
            'Deep ::= SEQUENCE { w [0] EXPLICIT W }  '
            'Twice ::= SEQUENCE { a W, b W }')
      ]);
      Asn1Element read(String hex, String type, int depth, int nodes) =>
          schema.decode(bytesOf(hex), type, options: options, maxDepth: depth, maxNodes: nodes);
      // OCTET STRING { SEQUENCE { NULL, NULL, NULL } }: 1 node and 4 in the contents; 3 levels.
      const data = '04 08 30 06 05 00 05 00 05 00';
      expect(read(data, 'W', 3, 5).definedValue!.items, hasLength(3));
      expect(() => read(data, 'W', 3, 4),
          throwsParseWith('W: Maximum number of nodes (4) exceeded (offset 6).'));
      expect(() => read(data, 'W', 2, 5), throwsParseWith('Maximum nesting depth (2) exceeded'));
      expect(() => read(data, 'W', 1, 5), throwsParseWith('Maximum nesting depth (1) exceeded'));
      // BIT STRING: the same, after the octet of the unused bits.
      const bits = '03 09 00 30 06 05 00 05 00 05 00';
      expect(read(bits, 'B', 3, 5).definedValue!.items, hasLength(3));
      expect(() => read(bits, 'B', 3, 4), throwsParseWith('Maximum number of nodes (4) exceeded'));
      expect(() => read(bits, 'B', 2, 5), throwsParseWith('Maximum nesting depth (2) exceeded'));
      // The level goes on from where the string is:
      // SEQUENCE { [0] { OCTET STRING { SEQUENCE { NULL } } } }.
      const deep = '30 08 A0 06 04 04 30 02 05 00';
      expect(read(deep, 'Deep', 5, 5).field('w')!.definedValue, isNotNull);
      expect(() => read(deep, 'Deep', 4, 5), throwsParseWith('Maximum nesting depth (4) exceeded'));
      expect(
          () => read(deep, 'Deep', 5, 4), throwsParseWith('Maximum number of nodes (4) exceeded'));
      // The nodes of every string count together: 3 and 2 in each of the two.
      const twice = '30 0C 04 04 30 02 05 00 04 04 30 02 05 00';
      expect(read(twice, 'Twice', 4, 7).fields, hasLength(2));
      expect(() => read(twice, 'Twice', 4, 6),
          throwsParseWith('Maximum number of nodes (6) exceeded'));
      // Without limits given, those of decode: 64 levels, nodes without a limit.
      expect(schema.decode(bytesOf(data), 'W', options: options).definedValue!.items, hasLength(3));
    });
  }

  test('many values in the contents of a string stop at the limit', () {
    final schema =
        Asn1Schema.parse([module('W ::= OCTET STRING (CONTAINING L)  L ::= SEQUENCE OF NULL')]);
    final list = Uint8List(2000005)..setAll(0, [0x30, 0x83, 0x1e, 0x84, 0x80]);
    for (var i = 5; i < list.length; i += 2) {
      list[i] = 0x05;
    }
    final data = Node.octetString(list).encode();
    expect(schema.decode(data, 'W').definedValue!.items, hasLength(1000000));
    within(5, () {
      expect(() => schema.decode(data, 'W', maxNodes: 1000),
          throwsParseWith('Maximum number of nodes (1000) exceeded'));
    });
  });

  // ---------------------------------------------------------------
  // Text given for a value: read in a time in proportion, quoted in part.
  // ---------------------------------------------------------------

  test('an arc of an OBJECT IDENTIFIER with too many digits is refused before it is read', () {
    // 2^448 - 1 has 135 digits, and is the largest arc: 64 octets of 7 bits.
    final largest = '${(BigInt.one << 448) - BigInt.one}';
    expect(largest, hasLength(135));
    expect(Node.objectIdentifier('1.2.$largest').readObjectIdentifier(), '1.2.$largest');
    expect(Node.relativeObjectIdentifier(largest).readRelativeObjectIdentifier(), largest);
    Matcher tooLarge(String type) => throwsA(isA<ArgumentError>().having(
        (e) => '${e.message}', 'message', contains('$type arc too large (maximum 64 octets).')));
    expect(() => Node.objectIdentifier('1.2.${BigInt.one << 448}'), tooLarge('OBJECT IDENTIFIER'));
    expect(() => Node.objectIdentifier('1.2.${'9' * 136}'), tooLarge('OBJECT IDENTIFIER'));

    // A megabyte of digits: minutes, when the number was read before its size was looked at.
    final huge = '7' * 1000000;
    final schema = Asn1Schema.parse([module('O ::= OBJECT IDENTIFIER  R ::= RELATIVE-OID')]);
    within(5, () {
      expect(() => Node.objectIdentifier('1.2.$huge'), tooLarge('OBJECT IDENTIFIER'));
      expect(() => Node.relativeObjectIdentifier('$huge.1'), tooLarge('RELATIVE-OID'));
      expect(() => schema.encode('O', '1.2.$huge'), throwsArgumentError);
      expect(
          () => schema.fromJson('"1.2.$huge"', 'O'),
          throwsParseWith(
              'Invalid JSON value: O: OBJECT IDENTIFIER arc too large (maximum 64 octets).'));
      expect(() => schema.fromXml('<R>$huge</R>', 'R'),
          throwsParseWith('Invalid XML value: R: RELATIVE-OID arc too large (maximum 64 octets).'));
    });
    // In a module too.
    final arc = '${BigInt.one << 448}';
    expect(() => Asn1Schema.parse([module('v OBJECT IDENTIFIER ::= { 1 2 $arc }')]),
        throwsSchemaWith('OBJECT IDENTIFIER arc too large (maximum 64 octets).'));
    expect(() => Asn1Schema.parse([module('v RELATIVE-OID ::= { $arc }')]),
        throwsSchemaWith('RELATIVE-OID arc too large (maximum 64 octets).'));
    expect(Asn1Schema.parse([module('v OBJECT IDENTIFIER ::= { 1 2 $largest }')]), isNotNull);
  });

  test('error messages quote the first characters of a text given for a value', () {
    final schema = Asn1Schema.parse([
      module('T ::= SEQUENCE { level INTEGER { low(0) } OPTIONAL, '
          'bits BIT STRING { read(0) } OPTIONAL, pick CHOICE { a NULL } OPTIONAL, '
          'oid OBJECT IDENTIFIER OPTIONAL }')
    ]);
    final name = 'n' * 100000;
    final quoted = '${'n' * 64}...';
    String messageOf(void Function() action) {
      try {
        action();
      } on ArgumentError catch (ex) {
        return '${ex.message}';
      } on Asn1ParseException catch (ex) {
        return ex.message;
      }
      fail('No error.');
    }

    final messages = [
      messageOf(() => schema.encode('T', {'level': name})),
      messageOf(() => schema.encode('T', {
            'bits': [name]
          })),
      messageOf(() => schema.encode('T', {'pick': Asn1Choice(name, null)})),
      messageOf(() => schema.encode('T', {name: 1})),
      messageOf(() => schema.encode('T', {'oid': name})),
      messageOf(() => Node.objectIdentifier(name)),
      messageOf(() => schema.fromJson('{"level":"$name"}', 'T')),
      messageOf(() => schema.fromXml('<T><level><$name/></level></T>', 'T')),
      messageOf(() => schema.fromXml('<T><$name></T>', 'T')),
    ];
    for (final message in messages) {
      expect(message.length, lessThan(400));
    }
    expect(messages[0], contains('T.level: $quoted is not a named number of'));
    expect(messages[1], contains('T.bits: $quoted is not a named bit of'));
    expect(messages[2], contains('T.pick: $quoted is not an alternative of'));
    expect(messages[3], contains('T: $quoted is not a component of'));
    expect(messages[5], contains('Invalid OBJECT IDENTIFIER "$quoted".'));

    // 64 characters are quoted whole; a pair of surrogates is not cut in two.
    final whole = 'n' * 64;
    expect(messageOf(() => Node.objectIdentifier(whole)), contains('"$whole".'));
    final pair = '${'n' * 63}\u{1F600}nn';
    expect(messageOf(() => Node.objectIdentifier(pair)), contains('"${'n' * 63}...".'));
  });

  // ---------------------------------------------------------------
  // DER with a schema: a value equal to the DEFAULT, the order of a SET.
  // ---------------------------------------------------------------

  test('DER and CER: a value equal to the DEFAULT is not encoded, of whatever type', () {
    const cases = {
      'n NULL DEFAULT NULL': '05 00',
      't UTCTime DEFAULT "260131120000Z"': '17 0D 32 36 30 31 33 31 31 32 30 30 30 30 5A',
      'g GeneralizedTime DEFAULT "20260131120000Z"':
          '18 0F 32 30 32 36 30 31 33 31 31 32 30 30 30 30 5A',
      'r RELATIVE-OID DEFAULT { 8571 3 2 }': '0D 04 C2 7B 03 02',
      'o OBJECT IDENTIFIER DEFAULT { 1 2 840 }': '06 03 2A 86 48',
      "s OCTET STRING DEFAULT '0000111111110000'B": '04 02 0F F0',
      "h OCTET STRING DEFAULT '0FF0'H": '04 02 0F F0',
      "b BIT STRING DEFAULT '101'B": '03 02 05 A0',
      'x UTF8String DEFAULT "a"': '0C 01 61',
      'e ENUMERATED { one(1), two(2) } DEFAULT two': '0A 01 02',
      'f REAL DEFAULT 0': '09 00',
      'c CHOICE { a NULL, b INTEGER } DEFAULT a : NULL': '05 00',
      'l SEQUENCE OF NULL DEFAULT { }': '30 00',
      'q SEQUENCE { a NULL OPTIONAL } DEFAULT { }': '30 00',
    };
    cases.forEach((component, value) {
      final schema = Asn1Schema.parse([module('T ::= SEQUENCE { $component, last BOOLEAN }')]);
      final encoded = bytesOf(value);
      final present = Uint8List.fromList([0x30, encoded.length + 3, ...encoded, 0x01, 0x01, 0xff]);
      final absent = bytesOf('30 03 01 01 FF');
      // CER writes what is constructed with the indefinite length.
      final cer = encode(decode(present), EncodingRules.cer);
      expect(() => schema.decode(present, 'T', options: DecodeOptions.requireDer),
          throwsParseWith('a value equal to the DEFAULT must not be encoded (11.5)'),
          reason: component);
      expect(() => schema.decode(cer, 'T', options: DecodeOptions.requireCer),
          throwsParseWith('a value equal to the DEFAULT must not be encoded (11.5)'),
          reason: component);
      expect(schema.decode(present, 'T').fields.where((f) => !f.isDefault), hasLength(2),
          reason: component);
      expect(schema.decode(absent, 'T', options: DecodeOptions.requireDer), isNotNull);
      // The encoder leaves it out, as it does what is read without the strict options.
      expect(schema.encodeElement(schema.decode(present, 'T')), absent, reason: component);
    });
  });

  test('DER: a time equal to the DEFAULT written in another way is not encoded', () {
    // The DEFAULT as a module can write it: with seconds left out, or with a difference from UTC.
    final schema = Asn1Schema.parse([
      module('T ::= SEQUENCE { t UTCTime DEFAULT "2601311200Z", '
          'g GeneralizedTime DEFAULT "20260131130000+0100", last BOOLEAN }')
    ]);
    Asn1Element read(String hex) =>
        schema.decode(bytesOf(hex), 'T', options: DecodeOptions.requireDer);
    const equal = 'a value equal to the DEFAULT must not be encoded (11.5)';
    expect(() => read('30 12 17 0D 32 36 30 31 33 31 31 32 30 30 30 30 5A 01 01 FF'),
        throwsParseWith(equal));
    expect(() => read('30 14 18 0F 32 30 32 36 30 31 33 31 31 32 30 30 30 30 5A 01 01 FF'),
        throwsParseWith(equal));
    // Another time is a value like any other.
    expect(read('30 12 17 0D 32 36 30 31 33 31 31 32 30 30 30 31 5A 01 01 FF'), isNotNull);
    // The encoder leaves out the same time, however it is given.
    final time = DateTime.utc(2026, 1, 31, 12);
    expect(schema.encode('T', {'t': time, 'g': time, 'last': true}), bytesOf('30 03 01 01 FF'));
    expect(schema.encode('T', {'t': '260131120000Z', 'last': true}), bytesOf('30 03 01 01 FF'));
  });

  test('DER: the components of a SET in the order of their tags', () {
    final schema = Asn1Schema.parse([
      module('S ::= SET { z BOOLEAN, a INTEGER, c [1] IMPLICIT NULL, '
          'p [APPLICATION 2] IMPLICIT NULL OPTIONAL }')
    ]);
    // Universal, application, context: INTEGER (2) before BOOLEAN (1) is not the order.
    final sorted = bytesOf('31 0A 01 01 FF 02 01 05 42 00 81 00');
    final unsorted = bytesOf('31 0A 02 01 05 01 01 FF 42 00 81 00');
    final contextFirst = bytesOf('31 08 81 00 01 01 FF 02 01 05');
    final five = BigInt.from(5);
    expect(schema.decode(sorted, 'S', options: DecodeOptions.requireDer).field('a')!.integer, five);
    expect(schema.decode(unsorted, 'S').field('a')!.integer, five);
    expect(schema.decode(contextFirst, 'S').field('a')!.integer, five);
    for (final data in [unsorted, contextFirst]) {
      expect(() => schema.decode(data, 'S', options: DecodeOptions.requireDer),
          throwsParseWith('Not valid DER: SET components must be in tag order'));
    }
  });

  // ---------------------------------------------------------------
  // Modules that ask for more than their size.
  // ---------------------------------------------------------------

  test('COMPONENTS OF that doubles the components has a limit', () {
    // Each type includes the one before twice: a million components at the twentieth.
    String doubling(int count) => module([
          'A0 ::= SEQUENCE { a INTEGER OPTIONAL }',
          for (var i = 1; i <= count; i++)
            'A$i ::= SEQUENCE { COMPONENTS OF A${i - 1}, COMPONENTS OF A${i - 1} }',
        ].join(' '));
    within(5, () {
      expect(() => Asn1Schema.parse([doubling(40)]),
          throwsSchemaWith("A type with COMPONENTS OF can't have more than 10000 components."));
    });
    // Within the limit: 8192 components.
    expect(Asn1Schema.parse([doubling(13)]).getType('A13').components, hasLength(8192));
    // 10,000 are read, one more is not; a type without COMPONENTS OF has no limit.
    String many(int count) =>
        module('A ::= SEQUENCE { ${[for (var i = 0; i < count; i++) 'a$i NULL'].join(', ')} } '
            'B ::= SEQUENCE { COMPONENTS OF A }');
    expect(Asn1Schema.parse([many(10000)]).getType('B').components, hasLength(10000));
    expect(() => Asn1Schema.parse([many(10001)]),
        throwsSchemaWith("can't have more than 10000 components"));
    expect(
        Asn1Schema.parse([many(10001).replaceAll('COMPONENTS OF A', 'b NULL')])
            .getType('A')
            .components,
        hasLength(10001));
  });

  test('parameterized types that never end are refused soon', () {
    // Each use gives a longer type for the parameter.
    within(5, () {
      expect(
          () => Asn1Schema.parse(
              [module('P{X} ::= SEQUENCE { a P{SEQUENCE OF X} OPTIONAL } T ::= P{INTEGER}')]),
          throwsSchemaWith('Parameterized types used one in the other for more than 16 levels: '
              'P{...} never ends.'));
    });
    // Each type gives the next one the parameter twice: 2^24 times in the last.
    within(5, () {
      expect(
          () => Asn1Schema.parse([
                module([
                  'P0{T} ::= SEQUENCE { a T }',
                  for (var i = 1; i <= 24; i++) 'P$i{T} ::= P${i - 1}{SEQUENCE { a T, b T }}',
                  'U ::= P24{INTEGER}',
                ].join(' '))
              ]),
          throwsSchemaWith('for more than 16 levels'));
    });
  });

  test('many components without a name are named in a time in proportion', () {
    within(5, () {
      final type = Asn1Schema.parse([module('T ::= SEQUENCE { ${'INTEGER, ' * 19999}INTEGER }')])
          .getType('T');
      expect(type.components, hasLength(20000));
      expect(type.components[0].name, '');
      expect(type.components[1].name, 'integer');
      expect(type.components[2].name, 'integer2');
      expect(type.components[19999].name, 'integer19999');
    });
    // A name written is not given again.
    final mixed = Asn1Schema.parse([
      module(
          'T ::= SEQUENCE { integer2 NULL, INTEGER, INTEGER, INTEGER, integer BOOLEAN, INTEGER }')
    ]).getType('T');
    expect([for (final c in mixed.components) c.name],
        ['integer2', '', 'integer3', 'integer4', 'integer', 'integer5']);
  });

  const classText =
      'C ::= CLASS { &id INTEGER UNIQUE, &Type } WITH SYNTAX { &Type IDENTIFIED BY &id } ';

  test('long chains of object sets and of values take a time in proportion', () {
    // Each object set includes the one before, and lists all its objects: the sets of a chain
    // hold a number of objects that grows with the square of its length.
    String sets(int count) => module([
          classText,
          'S0 C ::= { { NULL IDENTIFIED BY 0 } }',
          for (var i = 1; i <= count; i++) 'S$i C ::= { S${i - 1} | { NULL IDENTIFIED BY $i } }',
        ].join(' '));
    within(20, () {
      expect(Asn1Schema.parse([sets(1000)]).getObjectSet('S1000').objects, hasLength(1001));
      expect(() => Asn1Schema.parse([sets(20000)]),
          throwsSchemaWith('The object sets hold more than 1000000 objects in all.'));
    });
    // The same object written twice is one object in the set, however many the others are.
    String objects(int from) =>
        [for (var i = from; i < from + 3000; i++) '{ NULL IDENTIFIED BY $i }'].join(' | ');
    final twice = Asn1Schema.parse([
      module('$classText A C ::= { ${objects(0)} } B C ::= { ${objects(1000)} } '
          'U C ::= { A | B }  I C ::= { A ^ B }  E C ::= { A EXCEPT B }')
    ]);
    expect(twice.getObjectSet('U').objects, hasLength(4000));
    expect(twice.getObjectSet('I').objects, hasLength(2000));
    expect(twice.getObjectSet('E').objects, hasLength(1000));

    // Each OBJECT IDENTIFIER value starts with the one before, and is written whole.
    String values(int count) => module([
          'v0 OBJECT IDENTIFIER ::= { 1 2 }',
          for (var i = 1; i <= count; i++) 'v$i OBJECT IDENTIFIER ::= { v${i - 1} 1 }',
        ].join(' '));
    within(20, () {
      expect(Asn1Schema.parse([values(254)]).getValue('v254').value.objectIdentifier!.split('.'),
          hasLength(256));
      expect(
          () => Asn1Schema.parse([values(16000)]),
          throwsSchemaWith(
              'An OBJECT IDENTIFIER value of more than 256 components is not supported.'));
    });
  });

  test('sets and values written before what they include are followed for a hundred levels', () {
    // The last one first: each is read inside the one that includes it.
    String sets(int count) => module([
          classText,
          for (var i = count; i >= 1; i--) 'S$i C ::= { S${i - 1} | { NULL IDENTIFIED BY $i } }',
          'S0 C ::= { { NULL IDENTIFIED BY 0 } }',
        ].join(' '));
    expect(() => Asn1Schema.parse([sets(100000)]),
        throwsSchemaWith('Object sets that include other object sets, more than 100 levels'));
    // A hundred levels are read.
    expect(Asn1Schema.parse([sets(99)]).getObjectSet('S99').objects, hasLength(100));
    // Values have the same limit.
    final values = module([
      for (var i = 100000; i >= 1; i--) 'v$i OBJECT IDENTIFIER ::= { v${i - 1} 1 }',
      'v0 OBJECT IDENTIFIER ::= { 1 2 }',
    ].join(' '));
    expect(() => Asn1Schema.parse([values]), throwsA(isA<Asn1SchemaException>()));
  });

  test('digits of other scripts are not digits', () {
    // An Arabic-Indic three.
    for (final body in [
      'a INTEGER ::= \u0663',
      'a INTEGER ::= 1\u0663',
      'T ::= [\u0663] INTEGER',
      'T ::= INTEGER { a(\u0663) }',
      'T ::= INTEGER (0..\u0663)  a T ::= 1',
      'a OBJECT IDENTIFIER ::= { 1 \u0663 }',
    ]) {
      expect(() => Asn1Schema.parse([module(body)]), throwsA(isA<Asn1SchemaException>()),
          reason: body);
    }
    expect(
        () => Asn1Schema.parse([module('a INTEGER ::= \u0663')]),
        throwsA(isA<Asn1SchemaException>()
            .having((e) => e.message, 'message', startsWith("Unexpected character '\u0663'."))));
    // In XML too: the number of an item of a later version.
    final schema = Asn1Schema.parse([module('E ::= ENUMERATED { a(1), ... }')]);
    expect(schema.fromXml('<E>7</E>', 'E').integer, BigInt.from(7));
    expect(() => schema.fromXml('<E>\u0663</E>', 'E'), throwsA(isA<Asn1ParseException>()));
  });

  test('a number of a module has 4096 digits at most', () {
    // 4096 digits are read, in a time in proportion; a megabyte of digits took minutes.
    expect(
        '${Asn1Schema.parse([module('a INTEGER ::= ${'7' * 4096}')]).getValue('a').value.number}',
        hasLength(4096));
    within(5, () {
      expect(
          () => Asn1Schema.parse([module('a INTEGER ::= ${'7' * 1000000}')]),
          throwsA(isA<Asn1SchemaException>().having((e) => e.message, 'message',
              startsWith('A number of more than 4096 digits is not supported.'))));
    });
  });

  test('a named bit is numbered up to 1048575', () {
    // The number is the place of the bit: a value with it set has all the octets before it.
    for (final number in ['1048576', '2000000000', '99999999999', '-1']) {
      expect(() => Asn1Schema.parse([module('T ::= BIT STRING { a($number) }')]),
          throwsSchemaWith('a: the number of a named bit must be from 0 to 1048575.'),
          reason: number);
    }
    expect(() => Asn1Schema.parse([module('n INTEGER ::= 1048576 T ::= BIT STRING { a(n) }')]),
        throwsSchemaWith('the number of a named bit must be from 0 to 1048575'));
    // The last bit allowed: 131,072 octets.
    final schema = Asn1Schema.parse(
        [module('T ::= BIT STRING { a(1048575) }  N ::= INTEGER { big(2000000000) }')]);
    expect(schema.fromXml('<T><a/></T>', 'T').bits.bytes, hasLength(131072));
    expect(schema.fromXml('<N><big/></N>', 'N').integer, BigInt.from(2000000000));
  });

  test('a constraint that includes the type it is written for is an error of the module', () {
    for (final body in [
      'D ::= INTEGER (D)',
      'D ::= INTEGER (D) (D)',
      'D ::= INTEGER (0..5 | D)',
      'D ::= INTEGER (INCLUDES D)',
      'D ::= INTEGER (E)  E ::= D',
      'D ::= E (D)  E ::= INTEGER',
      'T ::= SEQUENCE { a INTEGER (1..3) (A) }  A ::= B  B ::= INTEGER (A)',
    ]) {
      expect(() => Asn1Schema.parse([module(body)]),
          throwsSchemaWith('includes the type it is written for.'),
          reason: body);
    }
    expect(() => Asn1Schema.parse([module('D ::= INTEGER (0..5 | D)')]),
        throwsSchemaWith('The constraint (0..5 | D) includes the type it is written for.'));
    // Another type is included, or the type is in the constraint for something else.
    final schema = Asn1Schema.parse([
      module('Small ::= INTEGER (0..9)  D ::= INTEGER (Small)  L ::= SEQUENCE (SIZE (0..2)) OF L  '
          'S ::= SEQUENCE { a INTEGER, b S OPTIONAL } (WITH COMPONENTS { a (0..5) })')
    ]);
    const check = DecodeOptions.checkConstraints;
    expect(schema.decode(bytesOf('02 01 05'), 'D', options: check).integer, BigInt.from(5));
    expect(() => schema.decode(bytesOf('02 01 0A'), 'D', options: check),
        throwsA(isA<Asn1ParseException>()));
  });

  test('constraints that include the same type many times are tested once', () {
    // Each type includes the next one twice: 2^60 tests, when every one was made again.
    final schema = Asn1Schema.parse([
      module([
        for (var i = 0; i < 60; i++) 'A$i ::= INTEGER (A${i + 1} | A${i + 1})',
        'A60 ::= INTEGER (0..5)',
        for (var i = 0; i < 60; i++) 'B$i ::= INTEGER (B${i + 1}) (B${i + 1})',
        'B60 ::= INTEGER (0..5)',
        'Loop ::= INTEGER (Loop2 | Loop2)  Loop2 ::= INTEGER (Loop | Loop)',
      ].join(' '))
    ]);
    const check = DecodeOptions.checkConstraints;
    final six = BigInt.from(6);
    within(5, () {
      // 50 levels are followed: beyond them the constraint is not decided, and the value is
      // taken.
      expect(schema.decode(bytesOf('02 01 05'), 'A20', options: check).integer, BigInt.from(5));
      expect(() => schema.decode(bytesOf('02 01 06'), 'A20', options: check),
          throwsA(isA<Asn1ParseException>()));
      expect(() => schema.decode(bytesOf('02 01 06'), 'B20', options: check),
          throwsA(isA<Asn1ParseException>()));
      expect(schema.decode(bytesOf('02 01 06'), 'A0', options: check).integer, six);
      expect(schema.decode(bytesOf('02 01 06'), 'B0', options: check).integer, six);
      expect(schema.decode(bytesOf('02 01 06'), 'Loop', options: check).integer, six);
    });
  });

  test('CHOICE types of the same CHOICE many times find their tags once', () {
    // Each CHOICE has the next one twice: its first tags were found again for each.
    final schema = Asn1Schema.parse([
      module([
        for (var i = 0; i < 40; i++) 'C$i ::= CHOICE { a C${i + 1}, b C${i + 1} }',
        'C40 ::= CHOICE { a INTEGER, b BOOLEAN }',
        'T ::= SEQUENCE { c C0 OPTIONAL, n NULL }',
      ].join(' '))
    ]);
    within(5, () {
      expect(schema.decode(bytesOf('30 02 05 00'), 'T').field('c'), isNull);
      expect(schema.decode(bytesOf('30 05 02 01 05 05 00'), 'T').field('c'), isNotNull);
    });
  });

  // ---------------------------------------------------------------
  // JSON and XML: large texts.
  // ---------------------------------------------------------------

  test('a JSON text has a million values at most', () {
    final schema = Asn1Schema.parse([module('L ::= SEQUENCE OF INTEGER  N ::= SEQUENCE OF L')]);
    // The array and 999,999 numbers: a million values.
    final numbers = List.filled(999999, '1').join(',');
    expect(schema.fromJson('[$numbers]', 'L').items, hasLength(999999));
    within(20, () {
      expect(() => schema.fromJson('[$numbers,1]', 'L'),
          throwsParseWith('Invalid JSON: more than 1000000 values (position '));
      // Arrays inside arrays are values, with nothing in them.
      expect(() => schema.fromJson('[${List.filled(1000000, '[]').join(',')}]', 'N'),
          throwsParseWith('Invalid JSON: more than 1000000 values'));
      // The values of what is not of the type count too: the text is read before the type is
      // looked at.
      expect(() => schema.fromJson('{"a":[${List.filled(1000000, 'null').join(',')}]}', 'L'),
          throwsParseWith('Invalid JSON: more than 1000000 values'));
    });
  });

  test('an XML text has a million elements at most', () {
    final schema = Asn1Schema.parse([module('L ::= SEQUENCE OF NULL')]);
    // The element of the type and 999,999 inside: a million.
    final nulls = '<NULL/>' * 999999;
    expect(schema.fromXml('<L>$nulls</L>', 'L').items, hasLength(999999));
    within(10, () {
      expect(() => schema.fromXml('<L>$nulls<NULL/></L>', 'L'),
          throwsParseWith('Invalid XML: more than 1000000 elements (line 1, position '));
    });
  });

  test('a deep or large XML text is refused or read in a time in proportion', () {
    final schema = Asn1Schema.parse([
      module('T ::= SEQUENCE OF T  O ::= OCTET STRING  B ::= BIT STRING  L ::= SEQUENCE OF NULL')
    ]);
    // 64 levels of the type, and the level of an element that stands for a value, are read.
    String nested(int levels) => '${'<T>' * levels}${'</T>' * levels}';
    expect(schema.fromXml(nested(64), 'T').items, hasLength(1));
    expect(() => schema.fromXml(nested(66), 'T'),
        throwsParseWith('Invalid XML: more than 64 levels of nesting (line 1, position '));
    expect(
        () => schema.fromXml(nested(65), 'T'), throwsParseWith('more than 64 levels of nesting'));
    // 700 KB of elements one in the other: nothing is built for them.
    within(4, () {
      expect(() => schema.fromXml('<T>' * 233000, 'T'), throwsA(isA<Asn1ParseException>()));
      expect(() => schema.fromXml(nested(100000), 'T'), throwsA(isA<Asn1ParseException>()));
    });
    // 16 megabytes of hexadecimal digits, and of binary ones.
    final hex = '<O>${'A' * (16 * 1024 * 1024)}</O>';
    final spaced = '<O>${'0aF1 \n' * (1024 * 1024)}</O>';
    final binary = '<B>${'1' * (16 * 1024 * 1024)}</B>';
    final wrong = '<O>${'A' * (16 * 1024 * 1024)}G</O>';
    within(10, () {
      final octets = schema.fromXml(hex, 'O').bytes;
      expect(octets, hasLength(8 * 1024 * 1024));
      expect(octets.last, 0xaa);
    });
    within(20, () {
      expect(schema.fromXml(spaced, 'O').bytes, hasLength(2 * 1024 * 1024));
      expect(schema.fromXml(binary, 'B').bits.bytes, hasLength(2 * 1024 * 1024));
      expect(() => schema.fromXml(wrong, 'O'), throwsParseWith('hexadecimal digits expected'));
    });
  });

  test('an INTEGER of 16 megabytes is refused as text by its size', () {
    final schema = Asn1Schema.parse([module('I ::= INTEGER  E ::= ENUMERATED { a(0), ... }')]);
    final data = Uint8List(16 * 1024 * 1024 + 6)
      ..setAll(0, [0x02, 0x84, 0x01, 0x00, 0x00, 0x00, 0x7f]);
    for (final type in ['I', 'E']) {
      data[0] = type == 'I' ? 0x02 : 0x0a;
      final huge = schema.decode(data, type);
      final message =
          '$type: the integer is too long to be written as text (more than 4096 characters).';
      within(4, () {
        expect(() => schema.elementToJson(huge), throwsParseWith(message));
        expect(() => schema.elementToXml(huge), throwsParseWith(message));
        expect(() => schema.elementToJson(huge, indented: true), throwsParseWith(message));
      });
    }
  });

  test('data that can\'t be written as JSON is an error of the data', () {
    final schema = Asn1Schema.parse([module('T ::= SEQUENCE { s UTF8String, r REAL OPTIONAL }')]);
    // A REAL whose contents are no number is found when it is written.
    final notANumber = schema.decode(bytesOf('30 07 0C 01 61 09 02 03 78'), 'T');
    expect(() => schema.elementToJson(notANumber), throwsA(isA<Asn1ParseException>()));
    expect(() => schema.elementToXml(notANumber), throwsA(isA<Asn1ParseException>()));
    // Any character can be written in JSON: U+0001 too.
    expect(schema.elementToJson(schema.decode(bytesOf('30 03 0C 01 01'), 'T')), r'{"s":"\u0001"}');
  });

  // ---------------------------------------------------------------
  // DER and CER: what the strict options check.
  // ---------------------------------------------------------------

  Uint8List decimalReal(int form, String text) =>
      Uint8List.fromList([0x09, text.length + 1, form, ...text.codeUnits]);
  Nodes der(Uint8List data) => decode(data, options: DecodeOptions.requireDer);
  Nodes cer(Uint8List data) => decode(data, options: DecodeOptions.requireCer);

  test('a decimal REAL has one form in DER and CER', () {
    const valid = {
      '15.E-1': 1.5,
      '1.E+0': 1.0,
      '-1.E2': -100.0,
      '123.E-10': 123e-10,
      '-9.E-300': -9e-300
    };
    valid.forEach((text, value) {
      expect(der(decimalReal(3, text))[0].readReal(), value, reason: text);
      expect(cer(decimalReal(3, text))[0].readReal(), value, reason: text);
    });
    for (final text in [
      '1.5', // no exponent
      '10.E0', // the mantissa ends with 0
      '1.E0', // a zero exponent is +0
      '1.E+1', // a sign that can be left out
      '1.E-0', '1.E00',
      '01.E1', // a digit that can be left out
      '1.E01',
      '0.E+0', // zero is a REAL without contents
      ' 1.E1', '1.E1 ', '+1.E1', '1.e1', '1,E1', '1E1', '1.E', '.E1', '-.E1', '1.E-', '1.5E1',
    ]) {
      expect(() => der(decimalReal(3, text)),
          throwsParseWith('a decimal REAL must be written as mantissa'),
          reason: text);
      expect(() => cer(decimalReal(3, text)),
          throwsParseWith('a decimal REAL must be written as mantissa'),
          reason: text);
    }
    expect(() => der(decimalReal(1, '15.E-1')),
        throwsParseWith('a decimal REAL must use the NR3 form'));
    expect(() => der(decimalReal(2, '15.E-1')),
        throwsParseWith('a decimal REAL must use the NR3 form'));
  });

  test('a decimal REAL is a number of ISO 6093, and nothing else', () {
    const numbers = {
      '42': 42.0,
      '   42': 42.0,
      '-0042': -42.0,
      '+3.5': 3.5,
      '3,5': 3.5,
      '.5': 0.5,
      '5.': 5.0,
      '15.E-1': 1.5,
      '1.5e+3': 1500.0,
      '1E0': 1.0,
    };
    numbers.forEach((text, value) {
      for (final form in [1, 2, 3]) {
        expect(decode(decimalReal(form, text))[0].readReal(), value, reason: text);
      }
    });
    for (final text in [
      'NaN', 'nan', 'Infinity', '-Infinity', '+Infinity', 'inf', '', ' ',
      '1 ', // spaces come before the number only
      '\t1', '1e', 'e1', '.', '-', '--1', '1.2.3', '1,000.5', '0x10', '1_0', '(1)', '1e1.5',
      '\u0663',
    ]) {
      final chars = utf8.encode(text);
      final data = Uint8List.fromList([0x09, chars.length + 1, 0x03, ...chars]);
      expect(() => decode(data)[0].readReal(), throwsParseWith('nvalid decimal REAL value'),
          reason: text);
      expect(() => der(data), throwsA(isA<Asn1ParseException>()), reason: text);
    }
  });

  test('DER and CER check the universal types that have no reader', () {
    const wrong = {
      '08 00': 'External must use the constructed form (8.18.1)',
      '0B 00': 'EmbeddedPdv must use the constructed form (8.17.1)',
      '1D 00': 'CharacterString must use the constructed form (8.24.1)',
      '2E 03 0E 01 31': 'Time must use the primitive form (8.26)',
      '3F 1F 04 1F 1F 01 31': 'Date must use the primitive form (8.26)',
      '3F 20 04 1F 20 01 31': 'TimeOfDay must use the primitive form (8.26)',
      '3F 21 04 1F 21 01 31': 'DateTime must use the primitive form (8.26)',
      '3F 22 04 1F 22 01 31': 'Duration must use the primitive form (8.26)',
      '3F 23 04 1F 23 01 31': 'OidIri must use the primitive form (8.21.1)',
      '3F 24 04 1F 24 01 31': 'RelativeOidIri must use the primitive form (8.22.1)',
      '0E 00': 'the contents are not a valid Time (X.690 8.26)',
      '1F 1F 00': 'the contents are not a valid Date (X.690 8.26)',
      '1F 20 01 20': 'the contents are not a valid TimeOfDay (X.690 8.26)',
      '1F 21 02 31 7F': 'the contents are not a valid DateTime (X.690 8.26)',
      '1F 22 02 50 C3': 'the contents are not a valid Duration (X.690 8.26)',
      '1F 23 02 2F FF': 'the contents are not a valid OidIri (X.690 8.21)',
      '1F 24 02 C3 28': 'the contents are not a valid RelativeOidIri (X.690 8.22)',
      '0F 00': 'universal tag number 15 is not assigned',
      '2F 00': 'universal tag number 15 is not assigned',
      '1F 25 00': 'universal tag number 37 is not assigned',
      '3F 25 00': 'universal tag number 37 is not assigned',
      '1F 87 68 01 00': 'universal tag number 1000 is not assigned',
    };
    wrong.forEach((hex, message) {
      expect(() => der(bytesOf(hex)), throwsParseWith(message), reason: hex);
      expect(decode(bytesOf(hex)), hasLength(1), reason: hex); // BER: as it was
      if (!hex.startsWith('2') && !hex.startsWith('3')) {
        expect(() => cer(bytesOf(hex)), throwsParseWith(message), reason: hex);
      }
    });
    for (final hex in [
      '28 00', // EXTERNAL
      '2B 00', // EMBEDDED PDV
      '3D 00', // CHARACTER STRING
      '0E 01 31', // TIME
      '1F 1F 0A 32 30 32 36 2D 30 31 2D 33 31', // DATE 2026-01-31
      '1F 20 08 31 32 3A 30 30 3A 30 30', // TIME-OF-DAY 12:00:00
      '1F 21 01 7E', // DATE-TIME
      '1F 22 03 50 31 44', // DURATION P1D
      '1F 23 03 2F C3 A9', // OID-IRI
      '1F 23 00', // the value of an IRI is not read
      '1F 24 01 61', // RELATIVE-OID-IRI
    ]) {
      expect(der(bytesOf(hex)), hasLength(1), reason: hex);
    }
  });

  test('CER: the last segment of a string is not empty', () {
    final segment = [0x04, 0x82, 0x03, 0xe8, ...List.filled(1000, 0x41)];
    const one = [0x04, 0x01, 0x41];
    const empty = 'the last segment must not be empty (9.2)';
    Uint8List of(List<List<int>> parts) => Uint8List.fromList([for (final part in parts) ...part]);
    // OCTET STRING of 2000 octets: two segments, and not a third without octets.
    expect(
        cer(of([
          [0x24, 0x80],
          segment,
          segment,
          [0x00, 0x00]
        ])),
        hasLength(1));
    expect(
        cer(of([
          [0x24, 0x80],
          segment,
          segment,
          one,
          [0x00, 0x00]
        ])),
        hasLength(1));
    expect(
        () => cer(of([
              [0x24, 0x80],
              segment,
              segment,
              [0x04, 0x00, 0x00, 0x00]
            ])),
        throwsParseWith(empty));
    // A character string is made of OCTET STRING segments too.
    expect(
        cer(of([
          [0x2c, 0x80],
          segment,
          segment,
          [0x00, 0x00]
        ])),
        hasLength(1));
    expect(
        () => cer(of([
              [0x2c, 0x80],
              segment,
              segment,
              [0x04, 0x00, 0x00, 0x00]
            ])),
        throwsParseWith(empty));
    // BIT STRING: a last segment of the octet of the unused bits alone.
    final bits = [0x03, 0x82, 0x03, 0xe8, 0x00, ...List.filled(999, 0x41)];
    expect(
        cer(of([
          [0x23, 0x80],
          bits,
          bits,
          [0x00, 0x00]
        ])),
        hasLength(1));
    expect(
        cer(of([
          [0x23, 0x80],
          bits,
          bits,
          [0x03, 0x02, 0x00, 0x41, 0x00, 0x00]
        ])),
        hasLength(1));
    expect(
        () => cer(of([
              [0x23, 0x80],
              bits,
              bits,
              [0x03, 0x01, 0x00, 0x00, 0x00]
            ])),
        throwsParseWith(empty));
    // 1000 octets and a segment without octets: a string that short is not in segments at all.
    expect(
        () => cer(of([
              [0x24, 0x80],
              segment,
              [0x04, 0x00, 0x00, 0x00]
            ])),
        throwsParseWith('strings of up to 1000 octets must be primitive'));
    // BER takes them.
    expect(
        decode(of([
          [0x24, 0x80],
          segment,
          segment,
          [0x04, 0x00, 0x00, 0x00]
        ]))[0]
            .readOctetString(),
        hasLength(2000));
  });

  test('without the contents, DER and CER check what the headers say', () {
    final headersDer = DecodeOptions.noData | DecodeOptions.requireDer;
    final headersCer = DecodeOptions.noData | DecodeOptions.requireCer;
    const wrong = {
      '01 02': 'BOOLEAN must have one contents octet',
      '01 00': 'BOOLEAN must have one contents octet',
      '21 01': 'Boolean must use the primitive form',
      '02 00': 'INTEGER must have at least one contents octet',
      '0A 00': 'INTEGER must have at least one contents octet',
      '22 01': 'Integer must use the primitive form',
      '05 01': 'NULL must have no contents',
      '25 00': 'Null must use the primitive form',
      '26 01': 'ObjectIdentifier must use the primitive form',
      '06 00': '',
      '29 01': 'Real must use the primitive form',
      '10 00': 'Sequence must use the constructed form',
      '11 00': 'Set must use the constructed form',
      '24 02': 'strings must use the primitive form',
      '2C 02': 'strings must use the primitive form',
      '03 00': 'BIT STRING must have the unused bits octet',
      '08 00': 'External must use the constructed form',
      '2E 01': 'Time must use the primitive form',
      '0E 00': 'the contents are not a valid Time',
      '0F 00': 'universal tag number 15 is not assigned',
      '00 00': 'end-of-contents octets out of an indefinite-length encoding',
      '30 02 00 00': 'end-of-contents octets out of an indefinite-length encoding',
    };
    wrong.forEach((hex, message) {
      expect(() => decode(bytesOf(hex), options: headersDer), throwsParseWith(message),
          reason: hex);
      // Without the strict option, and for a tag the schema alone knows, as it was.
      expect(decode(bytesOf(hex), options: DecodeOptions.noData), isNotEmpty, reason: hex);
      final tagged = bytesOf(hex);
      tagged[0] = 0x80 | (tagged[0] & 0x20) | 0x01;
      if (!hex.startsWith('30')) {
        expect(decode(tagged, options: headersDer), isNotEmpty, reason: hex);
      }
    });
    // The headers of SEQUENCE { BOOLEAN, OCTET STRING of 1000, NULL } and its end.
    expect(
        decode(bytesOf('30 80 01 01 04 82 03 E8 05 00 00 00'), options: headersCer), hasLength(5));
    // A string of 1001 octets is in segments.
    expect(() => decode(bytesOf('04 82 03 E9'), options: headersCer),
        throwsParseWith('strings longer than 1000 octets must be constructed'));
    expect(decode(bytesOf('24 80 04 82 03 E8 04 01 00 00'), options: headersCer), hasLength(4));
    // One end for each indefinite length, and no other.
    expect(() => decode(bytesOf('30 80 00 00 00 00'), options: headersCer),
        throwsParseWith('end-of-contents octets out of an indefinite-length encoding'));
    expect(() => decode(bytesOf('30 80 01 02 00 00'), options: headersCer),
        throwsParseWith('BOOLEAN must have one contents octet'));
    expect(() => decode(bytesOf('30 80 30 80 05 01 00 00 00 00'), options: headersCer),
        throwsParseWith('NULL must have no contents'));
    expect(decode(bytesOf('30 80 30 80 00 00 00 00'), options: headersCer), hasLength(4));
    // The headers of a certificate-like value: each type with a length it can have.
    expect(
        decode(
            bytesOf('30 82 01 00 02 01 01 01 0A 01 05 00 06 03 09 08 04 00 03 01 0C 00 13 05 '
                '17 0D 18 0F 31 03'),
            options: headersDer),
        hasLength(14));
  });
}
