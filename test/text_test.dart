// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

import 'dart:convert';
import 'dart:typed_data';

import 'package:miniber/miniber.dart';
import 'package:test/test.dart';

String hex(Uint8List bytes) =>
    bytes.map((b) => b.toRadixString(16).toUpperCase().padLeft(2, '0')).join(' ');

Matcher throwsParseWith(String text) =>
    throwsA(isA<Asn1ParseException>().having((e) => e.message, 'message', contains(text)));

Matcher throwsParseStarting(String text) =>
    throwsA(isA<Asn1ParseException>().having((e) => e.message, 'message', startsWith(text)));

final schema = Asn1Schema.parse([
  '''
Shop DEFINITIONS AUTOMATIC TAGS ::= BEGIN
  Order ::= SEQUENCE { number INTEGER (1..99999), customer UTF8String, urgent BOOLEAN DEFAULT FALSE,
    state ENUMERATED { open(0), shipped(1) }, pay CHOICE { cash NULL, card UTF8String },
    lines SEQUENCE OF Line, ... }
  Line ::= SEQUENCE { item UTF8String, quantity INTEGER { one(1), dozen(12) } }
  R ::= REAL
  S ::= UTF8String
  Deep ::= SEQUENCE { next Deep OPTIONAL, ... }
END'''
]);

final order = <String, Object?>{
  'number': 7,
  'customer': 'Ada',
  'state': 'shipped',
  'pay': const Asn1Choice('cash', null),
  'lines': [
    {'item': 'pen', 'quantity': 12}
  ],
};

void main() {
  test('a value is written as JSON and read back', () {
    final json = schema.toJson('Order', order);
    expect(
        json,
        '{"number":7,"customer":"Ada","state":"shipped","pay":{"cash":null},'
        '"lines":[{"item":"pen","quantity":12}]}');
    final element = schema.fromJson(json, 'Order');
    expect(element.field('number')!.integer, BigInt.from(7));
    expect(element.field('urgent')!.isDefault, isTrue);
    expect(hex(schema.encodeElement(element)), hex(schema.encode('Order', order)));
    expect(schema.elementToJson(element), json);
    expect(schema.toJson(schema.getType('Order'), order), json);
    expect(schema.elementToJson(element, indented: true),
        schema.toJson('Order', order, indented: true));
    expect(schema.toJson('Line', {'item': 'a', 'quantity': 1}, indented: true),
        '{\n  "item": "a",\n  "quantity": 1\n}');
    final read = jsonDecode(schema.elementToJson(element, indented: true)) as Map<String, Object?>;
    expect(((read['lines']! as List<Object?>)[0]! as Map<String, Object?>)['item'], 'pen');
  });

  test('a value is written as XML and read back', () {
    final xml = schema.toXml('Order', order);
    expect(
        xml,
        '<Order><number>7</number><customer>Ada</customer><state><shipped/></state>'
        '<pay><cash/></pay><lines><Line><item>pen</item><quantity><dozen/></quantity></Line>'
        '</lines></Order>');
    final element = schema.fromXml(xml, 'Order');
    expect(element.get('lines')!.items[0].field('quantity')!.namedValue, 'dozen');
    expect(hex(schema.encodeElement(element)), hex(schema.encode('Order', order)));
    expect(schema.elementToXml(element), xml);
    expect(schema.toXml(schema.getType('Order'), order), xml);
    expect(schema.toXml('Line', {'item': 'a', 'quantity': 2}, indented: true),
        '<Line>\n  <item>a</item>\n  <quantity>2</quantity>\n</Line>');
    expect(
        schema.elementToXml(element, indented: true), schema.toXml('Order', order, indented: true));
  });

  test('the constraints are checked when asked', () {
    const json = '{"number":0,"customer":"Ada","state":"open","pay":{"cash":null},"lines":[]}';
    expect(schema.fromJson(json, 'Order').field('number')!.integer, BigInt.zero);
    expect(() => schema.fromJson(json, 'Order', options: DecodeOptions.checkConstraints),
        throwsParseWith('Order.number: the INTEGER is not allowed'));
    const xml = '<Order><number>0</number><customer>Ada</customer><state><open/></state>'
        '<pay><cash/></pay><lines/></Order>';
    expect(schema.fromXml(xml, 'Order').field('number')!.integer, BigInt.zero);
    expect(() => schema.fromXml(xml, 'Order', options: DecodeOptions.checkConstraints),
        throwsA(isA<Asn1ParseException>()));
  });

  test('what is not valid throws Asn1ParseException, what is not a type ArgumentError', () {
    expect(() => schema.fromJson('{', 'Order'), throwsParseStarting('Invalid JSON: '));
    expect(
        () => schema.fromJson(
            '{"number":7,"customer":"Ada","state":"closed","pay":{"cash":null},"lines":[]}',
            'Order'),
        throwsParseWith('Invalid JSON value: Order.state: closed is not a named number'));
    expect(() => schema.fromXml('<Order><state><closed/></state></Order>', 'Order'),
        throwsParseWith('Invalid XML value: '));
    expect(() => schema.fromJson('1', 'Nothing'), throwsArgumentError);
    expect(() => schema.fromXml('<Nothing/>', 'Nothing'), throwsArgumentError);
    expect(() => schema.toJson('Order', {'number': 1}), throwsArgumentError);
    expect(() => schema.toXml('Order', {'number': 1}), throwsArgumentError);
  });

  test('reals are written as .NET writes them', () {
    const cases = <(double, String)>[
      (0, '0'),
      (1.5, '1.5'),
      (-3, '-3'),
      (0.1, '0.1'),
      (0.0001, '0.0001'),
      (0.00001, '1E-05'),
      (-2.5e-7, '-2.5E-07'),
      (123456789012345, '123456789012345'),
      (1e15, '1000000000000000'),
      (1e16, '10000000000000000'),
      (12345678901234568, '12345678901234568'),
      (1e17, '1E+17'),
      (1.2345678901234568e17, '1.2345678901234568E+17'),
      (1e20, '1E+20'),
      (1.7976931348623157e308, '1.7976931348623157E+308'),
      (5e-324, '5E-324'),
      (-12345600, '-12345600'),
    ];
    for (final (value, text) in cases) {
      expect(schema.toJson('R', value), text);
      expect(schema.toXml('R', value), '<R>$text</R>');
      expect(schema.fromJson(text, 'R').real, value);
      expect(schema.fromXml('<R>$text</R>', 'R').real, value);
    }
    expect(schema.toJson('R', -0.0), '"-0"');
    expect(schema.fromJson('"-0"', 'R').real.isNegative, isTrue);
    expect(schema.toJson('R', double.infinity), '"INF"');
    expect(schema.toXml('R', double.nan), '<R><NOT-A-NUMBER/></R>');
    expect(schema.fromXml('<R>Infinity</R>', 'R').real, double.infinity);
    expect(schema.fromXml('<R>-Infinity</R>', 'R').real, double.negativeInfinity);
    expect(schema.fromXml('<R>+1.</R>', 'R').real, 1);
    expect(schema.fromXml('<R>.5e1</R>', 'R').real, 5);
    expect(() => schema.fromXml('<R>1e</R>', 'R'), throwsParseWith('a number expected'));
  });

  test('strings in JSON and XML', () {
    const text = 'quote " backslash \\ tab \t line \n return \r bell \u0007 € 𝄞';
    final json = schema.toJson('S', text);
    expect(json, r'"quote \" backslash \\ tab \t line \n return \r bell \u0007 € 𝄞"');
    expect(jsonDecode(json), text);
    expect(schema.fromJson(json, 'S').text, text);
    expect(schema.fromJson(r'"\b\f\/è"', 'S').text, '\b\f/è');

    expect(schema.toXml('S', 'a<b>&c\r\n'), '<S>a&lt;b&gt;&amp;c&#13;\n</S>');
    expect(schema.fromXml(schema.toXml('S', 'a<b>&c\r\n d '), 'S').text, 'a<b>&c\r\n d ');
    expect(
        () => schema.toXml('S', 'bell \u0007'),
        throwsA(isA<ArgumentError>()
            .having((e) => e.message, 'message', "Character U+0007 can't be written in XML.")));
    // XML 2.11: a line break in the text is one line feed, however it is written.
    expect(schema.fromXml('<S>a\r\nb\rc\nd<![CDATA[\r\n<e>]]></S>', 'S').text, 'a\nb\nc\nd\n<e>');
    expect(schema.fromXml('<S>&#x1D11E;&#8364;</S>', 'S').text, '𝄞€');
  });

  test('the XML reader refuses what it should', () {
    const bad = [
      '<!DOCTYPE S [<!ENTITY x "y">]><S>&x;</S>',
      '<S>&x;</S>',
      '<S>&#0;</S>',
      '<S>&#xD800;</S>',
      '<S>&#x110000;</S>',
      '<S>&amp</S>',
      '<S>a',
      '<S>a</T>',
      '<S>a</S>b',
      '<S>a</S><S/>',
      'text',
      '',
      '<S',
      '<S a>x</S>',
      '<S a=1>x</S>',
      "<S a='1'b='2'>x</S>",
      "<S a='<'>x</S>",
      '<S><!-- c </S>',
      '<S><![CDATA[ c </S>',
      '<S><?pi </S>',
      '<S>\u0001</S>',
      '<S></ S>',
      '<S></S x>',
      '</S>',
      '<1/>',
      "<?xml version='1.0'?>",
      '<!-- only a comment -->',
    ];
    for (final xml in bad) {
      expect(() => schema.fromXml(xml, 'S'), throwsParseStarting('Invalid XML: '), reason: xml);
    }
    expect(
        () => schema.fromXml('<S>\n  <a>\n</S>', 'S'),
        throwsA(isA<Asn1ParseException>().having((e) => e.message, 'message',
            endsWith('Invalid XML: </a> expected, found </S> (line 3, position 1).'))));
    expect(
        () => schema.fromXml('<T/>', 'S'),
        throwsA(isA<Asn1ParseException>().having((e) => e.message, 'message',
            endsWith('S: element <S> expected, found <T> (line 1, position 2).'))));
    expect(
        schema
            .fromXml(
                "<?xml version='1.0'?>\n<!-- c --><?pi x?>\n"
                    "<p:S xmlns:p='urn:x' a = \"1\">x<!-- c --><?pi?>y</p:S>\n<!-- c -->\n",
                'S')
            .text,
        'xy');
  });

  test('the XML declaration has the version 1.0, then the encoding and standalone', () {
    const good = [
      '<?xml version="1.0"?>',
      "<?xml version='1.0'?>",
      '<?xml  version = "1.0" ?>',
      '<?xml\tversion="1.0"\n?>',
      '<?xml version="1.0" encoding="UTF-8"?>',
      '<?xml version="1.0" encoding=""?>',
      "<?xml version='1.0' encoding='no-such-encoding'?>",
      '<?xml version="1.0" encoding="utf-16" standalone="yes"?>',
      "<?xml version=\"1.0\" encoding='a' standalone='no' ?>",
      '<?xml version="1.0" standalone="no"?>',
      "<?xml version='1.0'\r\n standalone='yes'?>",
      // Other processing instructions are not looked at.
      '<?xml-stylesheet href="a"?>',
      '<?pi version="9"?>',
    ];
    for (final declaration in good) {
      expect(schema.fromXml('$declaration<S>a</S>', 'S').text, 'a', reason: declaration);
    }
    const bad = {
      '<?xml version="1.1"?>': 'the version of XML must be 1.0 (line 1, position 15)',
      '<?xml version="2.0"?>': 'the version of XML must be 1.0',
      '<?xml version="1.00"?>': 'the version of XML must be 1.0',
      '<?xml version=""?>': 'the version of XML must be 1.0',
      '<?xml ?>': 'the XML declaration has no version',
      '<?xml encoding="UTF-8"?>': '"version" expected in the XML declaration (line 1, position 7)',
      '<?xml standalone="yes"?>': '"version" expected in the XML declaration',
      '<?xml ="1.0"?>': '"version" expected in the XML declaration',
      '<?xml version="1.0" standalone="maybe"?>': '"standalone" must be "yes" or "no"',
      '<?xml version="1.0" standalone="YES"?>': '"standalone" must be "yes" or "no"',
      '<?xml version="1.0" standalone="yes" encoding="a"?>':
          '"encoding", "standalone" or "?>" expected in the XML declaration (line 1, position 38)',
      '<?xml version="1.0" foo="bar"?>': '"encoding", "standalone" or "?>" expected',
      '<?xml version="1.0" version="1.0"?>': '"encoding", "standalone" or "?>" expected',
      '<?xml version="1.0" encoding="a" encoding="a"?>':
          '"encoding", "standalone" or "?>" expected',
      '<?xml version="1.0" standalone="no" standalone="no"?>':
          '"encoding", "standalone" or "?>" expected',
      '<?xml version="1.0" Encoding="a"?>': '"encoding", "standalone" or "?>" expected',
      '<?xml version="1.0"encoding="UTF-8"?>': 'white space or "?>" expected (line 1, position 20)',
      '<?xml version=1.0?>': 'a quoted value expected',
      '<?xml version="1.0\'?>': 'a quoted value expected',
      '<?xml version="1.0?>': 'a quoted value expected',
      '<?xml version?>': '"=" expected',
      '<?xml version="1.0" encoding?>': '"=" expected',
      '<?xml version="1.0" garbage?>': '"encoding", "standalone" or "?>" expected',
      '<?xml version="1.0" ?garbage?>': '"encoding", "standalone" or "?>" expected',
      '<?xml version="1.0"': 'white space or "?>" expected',
      '<?xml version="1.0" ': '"encoding", "standalone" or "?>" expected',
      '<?xml version="1.0">': 'white space or "?>" expected',
    };
    bad.forEach((declaration, message) {
      expect(() => schema.fromXml('$declaration<S>a</S>', 'S'),
          throwsParseStarting('Invalid XML: $message'),
          reason: declaration);
    });
    expect(() => schema.fromXml('<?xml version="1.0" ', 'S'),
        throwsParseStarting('Invalid XML: XML declaration not closed'));
  });

  test('an XML declaration is read only at the start, "]]>" is not read in the text', () {
    const bad = {
      ' <?xml version="1.0"?><S>a</S>': 'an XML declaration is allowed only at the start',
      '\n<?xml version="1.0"?><S>a</S>': 'an XML declaration is allowed only at the start',
      '<!-- c --><?xml version="1.0"?><S>a</S>': 'an XML declaration is allowed only at the start',
      '<?xml version="1.0"?><?xml version="1.0"?><S>a</S>':
          'an XML declaration is allowed only at the start',
      '<S><?xml version="1.0"?>a</S>':
          'an XML declaration is allowed only at the start of the text (line 1, position 4)',
      '<S>a<?xml version="1.0"?></S>': 'an XML declaration is allowed only at the start',
      '<S>a</S><?xml version="1.0"?>': 'an XML declaration is allowed only at the start',
      '<S>a</S>\n<?xml?>': 'an XML declaration is allowed only at the start',
      '<?xml?><S>a</S>': 'a processing instruction can\'t have the name "xml"',
      '<?XML version="1.0"?><S>a</S>': 'a processing instruction can\'t have the name "XML"',
      '<S><?Xml x?>a</S>': 'a processing instruction can\'t have the name "Xml"',
      '<S><? pi?>a</S>': 'a name expected',
      '<S><?pi<?>a</S>': 'white space or "?>" expected',
      '<S>a]]>b</S>': '"]]>" is not allowed in the text (line 1, position 5)',
      '<S>]]></S>': '"]]>" is not allowed in the text',
      '<S><![CDATA[a]]>]]></S>': '"]]>" is not allowed in the text',
      '<S>a\n]]]>b</S>': '"]]>" is not allowed in the text (line 2, position 2)',
    };
    bad.forEach((xml, message) {
      expect(() => schema.fromXml(xml, 'S'), throwsParseStarting('Invalid XML: $message'),
          reason: xml);
    });
    const good = {
      '<?xml version="1.0"?><S>a</S>': 'a',
      '<?xml version="1.0" encoding="utf-8"?>\n<S>a</S>': 'a',
      '<?xml-stylesheet href="a"?><S><?xmlx?>a<?pi ?xml ?></S><?x-xml?>': 'a',
      // The end of a CDATA section, written so that it is text.
      '<S>a]]&gt;b</S>': 'a]]>b',
      '<S>a]]&#62;b</S>': 'a]]>b',
      '<S><![CDATA[a]]>]]&gt;</S>': 'a]]>',
      '<S>]]<!-- c -->></S>': ']]>',
      '<S><![CDATA[]]]]><![CDATA[>]]></S>': ']]>',
      '<S>a]]b]>c>]</S>': 'a]]b]>c>]',
      '<S a="]]>"><!-- ]]> --><?pi ]]> ?>a</S>': 'a',
    };
    good.forEach((xml, text) {
      expect(schema.fromXml(xml, 'S').text, text, reason: xml);
    });
    // What is written is read back.
    expect(schema.toXml('S', 'a]]>b'), '<S>a]]&gt;b</S>');
  });

  test('a character XML can\'t have: of the data in a decoded element, of the caller in a value',
      () {
    final data = Uint8List.fromList([0x0c, 0x01, 0x01]);
    final element = schema.decode(data, 'S');
    const message = "Character U+0001 can't be written in XML.";
    expect(() => schema.elementToXml(element), throwsParseWith(message));
    expect(() => schema.toXml('S', element), throwsParseWith(message));
    expect(() => schema.toXml(element, null), throwsParseWith(message));
    final inside =
        schema.decode(schema.encode('Order', {...order, 'customer': 'A\u0001'}), 'Order');
    expect(() => schema.elementToXml(inside, indented: true), throwsParseWith(message));
    expect(() => schema.toXml('S', '\u0001'),
        throwsA(isA<ArgumentError>().having((e) => e.message, 'message', message)));
    expect(() => schema.toXml('Order', {...order, 'customer': 'A\u0001'}), throwsArgumentError);
    // JSON has every character.
    expect(schema.elementToJson(element), r'"\u0001"');
  });

  test('half of a pair of surrogates is not text; U+FFFE, U+FFFF and U+0000 are not XML', () {
    Matcher argument(String message) =>
        throwsA(isA<ArgumentError>().having((e) => e.message, 'message', message));
    // S is a UTF8String. A string decoded from data never has half a pair: the data is refused.
    for (final value in ['a\ud800b', 'a\udc00b', '\udc00\ud800', 'a\ud800']) {
      const message = "S: UTF8String can't hold an unpaired surrogate.";
      expect(() => schema.toXml('S', value), argument(message));
      expect(() => schema.toJson('S', value), argument(message));
      expect(() => schema.encode('S', value), argument(message));
    }
    expect(() => schema.decode(Uint8List.fromList([0x0c, 0x03, 0xed, 0xa0, 0x80]), 'S'),
        throwsParseWith('Invalid Utf8String contents'));
    // A pair is a character.
    expect(schema.toXml('S', 'a\u{1f600}b'), '<S>a\u{1f600}b</S>');
    expect(schema.toJson('S', 'a\u{1f600}b'), '"a\u{1f600}b"');
    expect(schema.fromXml(schema.toXml('S', '\u{1f600}'), 'S').text, '\u{1f600}');
    const codes = {'\ufffe': 'FFFE', '\uffff': 'FFFF', '\u0000': '0000'};
    codes.forEach((character, code) {
      final value = 'a${character}b';
      expect(
          () => schema.toXml('S', value), argument("Character U+$code can't be written in XML."));
      expect(schema.fromJson(schema.toJson('S', value), 'S').text, value);
      final element = schema.decode(schema.encode('S', value), 'S');
      expect(() => schema.elementToXml(element),
          throwsParseWith("Character U+$code can't be written in XML."));
    });
    expect(schema.toJson('S', 'a\u0000b'), r'"a\u0000b"');
  });

  test('the JSON reader refuses what it should', () {
    const bad = [
      '',
      '"a',
      '"a\\x"',
      r'"\u12"',
      '"a\tb"',
      '01',
      '-',
      '1.',
      '1e',
      'tru',
      '"a" "b"',
      '{"a":1,}',
      '{"a" 1}',
      '{a:1}',
      '{"a":1,"a":2}',
      '[1,]',
      '[1 2]',
    ];
    for (final json in bad) {
      expect(() => schema.fromJson(json, 'S'), throwsParseStarting('Invalid JSON: '), reason: json);
    }
    expect(() => schema.fromJson('"a"  x', 'S'),
        throwsParseWith('Invalid JSON: text after the value (position 5).'));
    expect(() => schema.fromJson('5', 'S'),
        throwsParseWith('S: a string expected, found a number (position 0).'));
    expect(schema.fromJson(' \r\n\t"a" ', 'S').text, 'a');
  });

  test('deep nesting is refused, not followed', () {
    const depth = 200000;
    expect(() => schema.fromJson('[' * depth, 'Deep'),
        throwsParseWith('more than 64 levels of nesting'));
    // Elements of a later version are skipped, as deep as an XML text can go: 64 levels.
    String unknown(int levels) => '${'<x>' * levels}${'</x>' * levels}';
    expect(schema.fromXml('<Deep>${unknown(64)}</Deep>', 'Deep').fields, isEmpty);
    expect(() => schema.fromXml('<Deep>${unknown(65)}</Deep>', 'Deep'),
        throwsParseWith('Invalid XML: more than 64 levels of nesting'));
    expect(() => schema.fromXml('<Deep>${unknown(depth)}</Deep>', 'Deep'),
        throwsParseWith('Invalid XML: more than 64 levels of nesting'));
    expect(() => schema.fromXml('<Deep>${'<next>' * 100}${'</next>' * 100}</Deep>', 'Deep'),
        throwsParseWith('more than 64 levels of nesting'));
    expect(() => schema.fromXml('<S>${unknown(64)}</S>', 'S'),
        throwsParseWith('text expected, found elements'));
    expect(() => schema.fromXml('<S>${unknown(depth)}</S>', 'S'),
        throwsParseWith('more than 64 levels of nesting'));
  });
}
