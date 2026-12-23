// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

// The Dart types written from the modules of test/generated/modules: the files of that folder
// are what the command writes, and they work as the schema does.

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:miniber/miniber.dart';
import 'package:test/test.dart';

import 'generated/schema_asn1.dart';
import 'support/check.dart';

final Uri _root = Directory.current.uri;

String _hex(Uint8List data) =>
    data.map((b) => b.toRadixString(16).padLeft(2, '0')).join().toUpperCase();

Uint8List _bytes(String hex) => Uint8List.fromList(
    [for (var i = 0; i < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16)]);

List<String> _modules() {
  final files = Directory.fromUri(_root.resolve('test/generated/modules/'))
      .listSync()
      .whereType<File>()
      .where((f) => f.path.endsWith('.asn'))
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  return [for (final file in files) file.readAsStringSync()];
}

String _lf(String text) => text.replaceAll('\r\n', '\n');

Order _fullOrder() => Order(
      number: 7,
      customer: 'Ada',
      urgent: true,
      state: OrderState.shipped,
      pay: OrderPayTransfer(OrderPayTransferValue(iban: 'IT60X0542811101000000123456')),
      lines: [Line(item: 'pen', quantity: 12), Line(item: 'ink')],
      placed: DateTime.utc(2026, 3, 4, 5, 6, 7),
      flags: BitString(Uint8List.fromList([0x40]), 6),
      serial: BigInt.one << 100,
      note: Uint8List.fromList([1, 2, 3]),
      weight: 1.5,
      shipTo: Address(street: 'Via Roma 1', city: 'Padova', country: Country.fr),
      tags: ['b', 'a'],
    );

void main() {
  test('the files of test/generated are what the command writes now', () {
    final out = Directory.fromUri(_root.resolve('.dart_tool/generated_test/'));
    if (out.existsSync()) {
      out.deleteSync(recursive: true);
    }
    final result = Process.runSync(Platform.resolvedExecutable,
        ['run', 'bin/generate.dart', 'test/generated/modules', '--out', out.path],
        workingDirectory: Directory.fromUri(_root).path);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect(result.stderr, isEmpty);
    final written = out.listSync().whereType<File>().toList();
    expect(written.length, 4);
    for (final file in written) {
      final name = file.uri.pathSegments.last;
      final kept = File.fromUri(_root.resolve('test/generated/$name'));
      check(
          kept.existsSync() && _lf(kept.readAsStringSync()) == _lf(file.readAsStringSync()),
          '$name is not what the generator writes now: run '
          'dart run bin/generate.dart test/generated/modules --out test/generated');
    }
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('the library gives the same files, not formatted', () {
    final code = generateDart(_modules());
    expect(code.warnings, isEmpty);
    expect([for (final file in code.files) file.name],
        ['schema_asn1.dart', 'demo_asn1.dart', 'shop_asn1.dart', 'tab_asn1.dart']);
    String bare(String text) => text.replaceAll(RegExp(r'[\s,]'), '');
    for (final file in code.files) {
      final kept = File.fromUri(_root.resolve('test/generated/${file.name}')).readAsStringSync();
      check(bare(kept) == bare(file.text), file.name);
    }
    final other = generateDart(_modules(),
        options: const GenerateOptions(allInt: true, library: 'types.dart', import: 'x.dart'));
    expect(other.files.first.name, 'types.dart');
    check(other.files.first.text.contains("import 'x.dart';"));
    check(other.files[1].text.contains("part of 'types.dart';"));
    check(other.files[2].text.contains('typedef Serial = int;'));
    expectThrows<Asn1SchemaException>(() => generateDart(['Bad DEFINITIONS ::= BEGIN A ::= END']));
  });

  test('an order is encoded as the schema encodes it', () {
    final order = _fullOrder();
    final data = order.encode();
    final want = schema.encode('Shop.Order', {
      'number': 7,
      'customer': 'Ada',
      'urgent': true,
      'state': 'shipped',
      'pay': const Asn1Choice('transfer', {'iban': 'IT60X0542811101000000123456'}),
      'lines': [
        {'item': 'pen', 'quantity': 'dozen'},
        {'item': 'ink'},
      ],
      'placed': DateTime.utc(2026, 3, 4, 5, 6, 7),
      'flags': ['fragile'],
      'serial': BigInt.one << 100,
      'note': Uint8List.fromList([1, 2, 3]),
      'weight': 1.5,
      'ship-to': {'street': 'Via Roma 1', 'city': 'Padova', 'country': 'fr'},
      'tags': ['a', 'b'],
    });
    expect(_hex(data), _hex(want));

    final back = Order.decode(data, options: DecodeOptions.requireDer);
    expect(back.number, 7);
    expect(back.customer, 'Ada');
    check(back.urgent);
    expect(back.state, OrderState.shipped);
    final pay = back.pay;
    check(pay is OrderPayTransfer && pay.value.iban == 'IT60X0542811101000000123456');
    expect([for (final line in back.lines) line.quantity], [12, 1]);
    expect(back.placed, DateTime.utc(2026, 3, 4, 5, 6, 7));
    check(back.flags![ShopFlagsBits.fragile] && !back.flags![ShopFlagsBits.gift]);
    expect(back.serial, BigInt.one << 100);
    expect(back.note, [1, 2, 3]);
    expect(back.weight, 1.5);
    expect(back.shipTo!.city, 'Padova');
    expect(back.shipTo!.country, Country.fr);
    expect(back.tags, ['a', 'b']);
    expect(back.unknownExtensions, isEmpty);
    expect(_hex(back.encode()), _hex(data));
    back.encode(checkConstraints: true);
    back.number = 0;
    final error = expectThrows<ArgumentError>(() => back.encode(checkConstraints: true));
    check('${error.message}'.contains('number'), '${error.message}');
  });

  test('what is absent is null, a DEFAULT is given with its value', () {
    final small =
        Order(number: 1, customer: 'Bo', state: OrderState.open, pay: OrderPayCash(), lines: []);
    final data = small.encode();
    // number, customer, state, pay and an empty list: nothing else.
    expect(_hex(data), '30108001018102426F830100A4028000A500');
    final order = Order.decode(data);
    check(!order.urgent && order.pay is OrderPayCash && order.lines.isEmpty);
    check(order.placed == null && order.flags == null && order.serial == null);
    check(order.note == null && order.weight == null && order.shipTo == null && order.tags == null);
    expect(order.state, OrderState.open);
    // A value equal to the DEFAULT is not encoded.
    order.urgent = false;
    expect(_hex(order.encode()), _hex(data));
    // An empty list that can be absent is encoded when it is not null.
    order.tags = [];
    expect(order.encode().length, data.length + 2);

    // A DEFAULT a constructor can't have: null stands for it to encode, its value is decoded.
    final rec = Rec.decode(_bytes('3003020101'));
    expect(rec.id, BigInt.one);
    check(!rec.ok && rec.name == null && rec.when == null && rec.extra == null);
    check(rec.flags != null && rec.flags![DemoFlagsBits.read]);
    expect(_hex(rec.encode()), '3003020101');
    expect(_hex(Rec(id: BigInt.one).encode()), '3003020101');
    final address = Address(street: 'a', city: 'b');
    expect(address.country, Country.it);
    expect(Address.decode(address.encode()).country, Country.it);
  });

  test('a CHOICE is one of its alternatives', () {
    final picks = <Pick>[PickI(BigInt.from(5)), PickS('x'), PickN()];
    final found = <String>[];
    for (final pick in picks) {
      final back = Pick.decode(pick.encode());
      found.add(switch (back) {
        PickI(:final value) => 'i $value',
        PickS(:final value) => 's $value',
        PickN() => 'n',
        PickUnknown() => 'unknown',
      });
    }
    expect(found, ['i 5', 's x', 'n']);
  });

  test('what later versions add is kept, but an item of an ENUMERATED', () {
    // An alternative the type doesn't know.
    final unknown = _bytes('9E0105');
    final pick = Pick.decode(unknown);
    check(pick is PickUnknown && pick.node.tag == Tag.context(30));
    expect(_hex(pick.encode()), '9E0105');
    // A component the type doesn't know, and an item of a later version.
    final data = _bytes('30138001018102426F830105A4028000A5009E0107');
    final order = Order.decode(data);
    expect(order.unknownExtensions.length, 1);
    expect(order.state, OrderState.unknown);
    expect(OrderState.unknown.number, isNull);
    expectThrows<ArgumentError>(order.encode);
    order.state = OrderState.open;
    expect(_hex(order.encode()), '30138001018102426F830100A4028000A5009E0107');
    // An ENUMERATED that later versions can't add to refuses the number.
    expectThrows<Asn1ParseException>(() => Country.fromNumber(7));
  });

  test('JSON and XML', () {
    final order = Order(
        number: 7,
        customer: 'Ada',
        state: OrderState.shipped,
        pay: OrderPayCard('1234'),
        lines: [Line(item: 'pen', quantity: 12)]);
    final json = order.toJsonText();
    expect(
        json,
        '{"number":7,"customer":"Ada","state":"shipped","pay":{"card":"1234"},'
        '"lines":[{"item":"pen","quantity":12}]}');
    final xml = order.toXmlText();
    expect(
        xml,
        '<Order><number>7</number><customer>Ada</customer><state><shipped/></state>'
        '<pay><card>1234</card></pay>'
        '<lines><Line><item>pen</item><quantity><dozen/></quantity></Line></lines></Order>');
    check(order.toJsonText(indented: true).contains('\n'));
    final data = order.encode();
    for (final back in [
      Order.fromJsonText(json, options: DecodeOptions.checkConstraints),
      Order.fromXmlText(xml),
    ]) {
      expect(_hex(back.encode()), _hex(data));
      final pay = back.pay;
      check(pay is OrderPayCard && pay.value == '1234');
    }
    expectThrows<Asn1ParseException>(() => Order.fromJsonText('{'));
    expectThrows<Asn1ParseException>(() => Order.fromXmlText('<Order>'));
    expectThrows<Asn1ParseException>(() => Order.decode(_bytes('3005')));
  });

  test('types that are not classes have a codec', () {
    final ids = idsCodec.encode(['1.2.3', idShop]);
    expect(_hex(ids), '300806022A0306022A03');
    expect(idsCodec.decode(ids), ['1.2.3', '1.2.3']);
    expect(serialCodec.decode(serialCodec.encode(bigNumber)), bigNumber);
    expect(_hex(smallCodec.encode(shopVersion)), '020103');
    expect(_hex(nothingCodec.encode(null)), '0500');
    nothingCodec.decode(_bytes('0500'));
    final country = Country.codec.encode(Country.fr);
    expect(_hex(country), '0A0101');
    expect(Country.codec.decode(country), Country.fr);
    expect(Country.fr.name, 'fr');
    final flags = demoFlagsCodec.decode(_bytes('030205A0'));
    check(flags[DemoFlagsBits.read] && !flags[DemoFlagsBits.write] && flags[DemoFlagsBits.exec]);
    expect(_hex(manyCodec.encode([BigInt.from(3), BigInt.one])), '3106020101020103');
    expect(textCodec.decode(textCodec.encode('AB')), 'AB');
    expectThrows<ArgumentError>(() => textCodec.encode('ab', checkConstraints: true));
    expect(limit, 42);
    expect(Order.codec.typeName, 'Shop.Order');
    expect(Order.codec.type.name, 'Order');
    check(identical(Order.codec.schema, schema));
    expect(_hex(Line.codec.toNode(Line(item: 'a')).encode()), '3003800161');
    expect(Line.codec.decodeNode(decode(_bytes('3003800161')).single).item, 'a');
  });

  test('types that hold themselves', () {
    final tree = Tree(value: 1, children: [
      Tree(value: 2, children: []),
      Tree(value: 3, children: [Tree(value: 4, children: [])]),
    ]);
    final back = Tree.decode(tree.encode());
    expect(back.children[1].children[0].value, 4);
    check(back.children[0].children.isEmpty);
  });

  test('parameterized types', () {
    final pairs = Pairs(
        flags: PairBoolean(first: true, second: false),
        names: PairUTF8String(first: 'a', second: 'b'));
    final back = Pairs.decode(pairs.encode());
    check(back.flags.first && !back.flags.second && back.more == null);
    expect([back.names.first, back.names.second], ['a', 'b']);
  });

  test('values decoded with the type found', () {
    // OCTET STRING (CONTAINING Line): the bytes, and the Line in them.
    final line = Line(item: 'pen', quantity: 2).encode();
    final data = Envelope(inner: line).encode();
    final envelope = Envelope.decode(data);
    expect(envelope.inner, line);
    check(envelope.innerDecoded!.item == 'pen' && envelope.innerDecoded!.quantity == 2);
    // What was decoded is not used to encode.
    envelope.innerDecoded!.item = 'other';
    expect(_hex(envelope.encode()), _hex(data));

    // A type the object set gives: the node, and the element decoded with that type.
    final one = One.decode(_bytes('300906032A03010C026869'));
    expect(one.type, '1.2.3.1');
    expect(one.value.tag, Tag.universal(UniversalTypes.utf8String));
    expect(one.valueDecoded!.text, 'hi');
    final attribute = Attribute.decode(_bytes('300D06032A03023106020128020129'));
    expect(attribute.values.length, 2);
    expect(attribute.valuesDecoded!.length, 2);
    expect(attribute.valuesDecoded![1]!.number, 41);
    final again = Attribute(type: attribute.type, values: attribute.values).encode();
    expect(_hex(again), '300D06032A03023106020128020129');
    // Of a type the set doesn't have: no element.
    final other = One.decode(_bytes('300806032A03630101FF'));
    check(other.valueDecoded == null && other.value.tag == Tag.universal(UniversalTypes.boolean));
    expect(_hex(other.encode()), '300806032A03630101FF');
    expect(Boxed.decode(_bytes('300504030A0101')).innerDecoded, Level.high);
    final wrapped = Wrapped.decode(_bytes('300B06032A030104040C026869'));
    expect(wrapped.valueDecoded!.text, 'hi');
    final outer = Outer.decode(_bytes('300B06032A03013004' '0C026869'));
    expect(_hex(outer.inner.value.encode()), '0C026869');
  });

  test('the other types', () {
    final times = Times(
        u: DateTime.utc(2026, 1, 2, 3, 4, 5),
        g: DateTime.utc(2026, 1, 2, 3, 4, 5),
        d: '2026-01-02',
        t: '03:04:05');
    final back = Times.decode(times.encode());
    check(back.u == times.u && back.g == times.g && back.dt == null);
    expect([back.d, back.t], ['2026-01-02', '03:04:05']);

    final misc = Misc(
        level: Level.high,
        real: -2.5,
        oid: '1.2.840',
        rel: '5.6',
        data: Uint8List(0),
        nothing: true,
        pick: PickS('x'));
    final got = Misc.decode(misc.encode());
    check(got.level == Level.high && got.real == -2.5 && got.oid == '1.2.840');
    check(got.rel == '5.6' && got.data!.isEmpty && got.nothing);
    final pick = got.pick;
    check(pick is PickS && pick.value == 'x');
    expect(_hex(got.encode()), _hex(misc.encode()));
    final empty = Misc.decode(_bytes('30030A0100'));
    check(empty.level == Level.low && empty.real == null && empty.data == null);
    check(!empty.nothing && empty.pick == null);
    expect(_hex(empty.encode()), '30030A0100');

    // A SET, in the order DER gives it.
    final bag = Bag(a: BigInt.one, b: Uint8List.fromList([0xab, 0xcd]), shipTo: false);
    expect(_hex(bag.encode()), '310A0101000201018002ABCD');
    check(Bag.decode(_bytes('31070201018002ABCD')).shipTo);

    final algo = Algo.decode(_bytes('300706032A03040500'));
    expect(algo.algorithm, '1.2.3.4');
    expect(algo.parameters!.tag, Tag.asn1Null);
    expect(_hex(algo.encode()), '300706032A03040500');
  });

  test('data changed at random: a value is encoded as its element is', () {
    final count = int.tryParse(Platform.environment['MINIBER_RANDOM'] ?? '') ?? 3000;
    final random = Random(22122026);
    final seeds = <(Asn1Codec<Object?>, Uint8List)>[
      (Order.codec, _fullOrder().encode()),
      (Order.codec, _bytes('30138001018102426F830105A4028000A5009E0107')),
      (Rec.codec, _bytes('300C0201010101FF030206408000')),
      (Misc.codec, _bytes('30030A0100')),
      (Pick.codec, _bytes('9E0105')),
      (Pick.codec, _bytes('160178')),
      (Bag.codec, _bytes('310A0101000201018002ABCD')),
      (Algo.codec, _bytes('300706032A03040500')),
      (Attribute.codec, _bytes('300D06032A03023106020128020129')),
      (One.codec, _bytes('300906032A03010C026869')),
      (Wrapped.codec, _bytes('300B06032A030104040C026869')),
      (Envelope.codec, Envelope(inner: Line(item: 'pen', quantity: 2).encode()).encode()),
      (Pairs.codec, _bytes('300E3006800101810100300480008100')),
      (Tree.codec, _bytes('300B8001013006300480010230003000')),
      (manyCodec, _bytes('3106020101020103')),
      (idsCodec, _bytes('300806022A0306022A03')),
    ];
    var decoded = 0;
    var rounded = 0;
    for (final (codec, seed) in seeds) {
      for (var i = 0; i < count; i++) {
        final data = Uint8List.fromList(seed);
        if (i > 0) {
          for (var changes = 1 + random.nextInt(3); changes > 0; changes--) {
            data[random.nextInt(data.length)] = random.nextInt(256);
          }
        }
        final Asn1Element element;
        try {
          // DER alone: of data in another form the value is the same, not the bytes.
          element = schema.decode(data, codec.type, options: DecodeOptions.requireDer);
        } on Asn1ParseException {
          expectThrows<Asn1ParseException>(
              () => codec.decode(data, options: DecodeOptions.requireDer));
          continue;
        }
        final Object? value;
        Uint8List? want;
        try {
          value = codec.fromElement(element);
        } on Asn1ParseException {
          continue; // contents that are not valid, found when they are read
        }
        try {
          want = schema.encodeElement(element);
        } on Asn1ParseException catch (error) {
          // What was decoded without checks and can't be encoded: a character a string
          // doesn't allow. Anything else is contents that are not valid.
          if (!error.message.contains('is not allowed in')) {
            continue;
          }
        }
        if (want == null) {
          expectThrows<ArgumentError>(() => codec.encode(value));
          continue;
        }
        decoded++;
        final Uint8List got;
        try {
          got = codec.encode(value);
        } on ArgumentError catch (error) {
          // An item of an ENUMERATED of a later version is not kept.
          check('${error.message}'.contains('later version'), '${_hex(data)}: ${error.message}');
          continue;
        }
        if (_hex(got) != _hex(want)) {
          // A REAL with more digits than a double holds: the same value, as far as a double
          // tells.
          rounded++;
          check(codec.toJsonText(value) == schema.elementToJson(element),
              '${codec.typeName} ${_hex(data)}: ${_hex(got)}');
        }
      }
    }
    check(decoded > seeds.length * 2 && rounded * 100 < decoded, '$decoded $rounded');
  }, timeout: const Timeout(Duration(minutes: 30)));

  test('the text of a module is in the generated code as it is', () {
    const base = 'M DEFINITIONS ::= BEGIN T ::= INTEGER END';
    final texts = [
      '$base\n',
      '\n\n  $base\n\n',
      // What ends a string of Dart, or starts something in one.
      "$base -- '",
      '$base -- "',
      "$base -- '''",
      "$base -- ''",
      "$base -- ''''",
      '$base -- \\',
      '$base -- \$',
      '$base -- """',
      "-- ''' and \${x} and \$y and \\n and \\\\ and '''' and r''' and \"\"\"\n$base -- \${",
      // A line break that is not one for ASN.1: the comment goes on to the line feed.
      'M DEFINITIONS ::= BEGIN -- c\rT ::= BOOLEAN\nT ::= INTEGER END',
      '$base -- c\r',
      "M DEFINITIONS ::= BEGIN -- '''\r\r\nT ::= INTEGER END -- \r\n-- '",
      // Characters a file can't have, or could lose.
      '$base -- \x00\x01\x1f\x7f\t\ud800 \udc00 \u{1f600} \u2028 \ufeff \u00e9',
      // The line breaks of Windows are one line feed, as in the files of the generated code.
      'M DEFINITIONS ::= BEGIN\r\nT ::= INTEGER\r\nEND\r\n',
    ];
    final out = Directory.fromUri(_root.resolve('.dart_tool/generated_test_texts/'));
    if (out.existsSync()) {
      out.deleteSync(recursive: true);
    }
    final program = StringBuffer("import 'dart:convert';\nimport 'dart:io';\n\n"
        "import 'package:miniber/miniber.dart';\n\n");
    final expected = <String>[];
    for (var i = 0; i < texts.length; i++) {
      final code = generateDart([texts[i]]);
      expect(code.warnings, isEmpty);
      final folder = Directory('${out.path}t$i')..createSync(recursive: true);
      for (final file in code.files) {
        // The library, with a way to the texts it holds.
        final more =
            file == code.files.first ? '\nList<String> get modulesOfTest => _asn1Modules;\n' : '';
        File('${folder.path}/${file.name}').writeAsStringSync('${file.text}$more');
      }
      program.write("import 't$i/schema_asn1.dart' as t$i;\n");
      final types = Asn1Schema.parse([texts[i]]).modules.single.types;
      expected.add('true ${[for (final type in types.entries) '${type.key} ${type.value}']}');
    }
    program
      ..write('\nvoid main(List<String> arguments) {\n'
          '  final texts = [\n'
          '    for (final units in jsonDecode(File(arguments[0]).readAsStringSync()) as List)\n'
          '      String.fromCharCodes((units as List).cast<int>())\n'
          '  ];\n'
          '  final found = <(List<String>, Asn1Schema)>[\n')
      ..writeAll([for (var i = 0; i < texts.length; i++) '    (t$i.modulesOfTest, t$i.schema),\n'])
      ..write('  ];\n'
          '  for (var i = 0; i < found.length; i++) {\n'
          '    final (modules, schema) = found[i];\n'
          '    final types = schema.modules.single.types;\n'
          '    final same = modules.length == 1 && modules[0] == texts[i];\n'
          r"    print('$same ${[for (final type in types.entries) '${type.key} ${type.value}']}');"
          '\n  }\n}\n');
    File('${out.path}main.dart').writeAsStringSync(program.toString());
    // The texts as their code units: half of a pair alone is not written in a file.
    File('${out.path}texts.json').writeAsStringSync(
        jsonEncode([for (final text in texts) text.replaceAll('\r\n', '\n').codeUnits]));
    final root = Directory.fromUri(_root).path;
    final analysis =
        Process.runSync(Platform.resolvedExecutable, ['analyze', out.path], workingDirectory: root);
    expect(analysis.exitCode, 0, reason: '${analysis.stdout}');
    final run = Process.runSync(
        Platform.resolvedExecutable, ['${out.path}main.dart', '${out.path}texts.json'],
        workingDirectory: root);
    expect(run.exitCode, 0, reason: '${run.stderr}');
    expect(_lf(run.stdout as String).trim().split('\n'), expected);
    // The type after the lone carriage return is in the comment.
    expect(expected[11], 'true [T INTEGER]');
  }, timeout: const Timeout(Duration(minutes: 10)));

  test('names of Dart and of the library, an alternative without a name', () {
    // Every name the library gives, and those of Dart the generated code uses.
    const taken = [
      'Asn1Choice', 'Asn1Class', 'Asn1ClassField', 'Asn1Codec', 'Asn1Component', //
      'Asn1Diagnostic', 'Asn1Element', 'Asn1FieldKind', 'Asn1FieldSetting', 'Asn1Fields',
      'Asn1Module', 'Asn1NamedNumber', 'Asn1Object', 'Asn1ObjectSet', 'Asn1ParseException',
      'Asn1Schema', 'Asn1SchemaException', 'Asn1SyntaxItem', 'Asn1TagDefault', 'Asn1TagMode',
      'Asn1Time', 'Asn1Type', 'Asn1TypeKind', 'Asn1Value', 'Asn1ValueAssignment', 'Asn1ValueKind',
      'BitString', 'Classes', 'ContentTypes', 'DecodeOptions', 'EncodingRules', 'GenerateOptions',
      'GeneratedCode', 'GeneratedFile', 'Node', 'Nodes', 'Tag', 'UnexpectedEndOfStreamException',
      'UniversalTypes', 'Uint8List', 'ArgumentError', 'BigInt', 'DateTime', 'List', 'Null',
      'Object', 'StateError', 'String',
    ];
    const shapes = [
      'SEQUENCE { int INTEGER, bool BOOLEAN OPTIONAL, ... }',
      'CHOICE { int INTEGER, bool BOOLEAN, double REAL, num NULL, ... }',
      'ENUMERATED { int(0), bool(1), double(2), num(3) }',
      'BIT STRING { int(0), bool(1) }',
      'INTEGER',
      'SEQUENCE OF Names',
    ];
    final names = StringBuffer('Taken DEFINITIONS AUTOMATIC TAGS ::= BEGIN\n'
        'Names ::= SEQUENCE { int INTEGER, bool BOOLEAN, double REAL OPTIONAL,\n'
        '  num INTEGER (0..10) DEFAULT 3, class NULL OPTIONAL, schema INTEGER OPTIONAL,\n'
        '  codec INTEGER OPTIONAL, value Asn1ClassField OPTIONAL, dynamic Asn1Class OPTIONAL,\n'
        '  override Asn1Codec OPTIONAL, data OCTET STRING OPTIONAL, options Asn1Element OPTIONAL,\n'
        '  string UTF8String OPTIONAL, list SEQUENCE OF Names OPTIONAL, ... }\n'
        'int INTEGER ::= 5\nschema INTEGER ::= 6\ndouble INTEGER ::= 7\n');
    for (var i = 0; i < taken.length; i++) {
      names.write('${taken[i]} ::= ${shapes[i % shapes.length]}\n');
    }
    names.write('END\n');
    // 1988: alternatives without a name. No tags of their own: the data tell them apart.
    const old = 'Old DEFINITIONS ::= BEGIN\n'
        'C ::= CHOICE { INTEGER, b BOOLEAN }\n'
        'D ::= CHOICE { INTEGER, BOOLEAN, x NULL }\n'
        'E ::= CHOICE { NULL, UTF8String, i INTEGER, ... }\n'
        'F ::= CHOICE { C, OCTET STRING }\n'
        'END\n';
    final code = generateDart(['$names', old]);
    expect(code.warnings, isEmpty);
    final out = Directory.fromUri(_root.resolve('.dart_tool/generated_test_names/'));
    if (out.existsSync()) {
      out.deleteSync(recursive: true);
    }
    out.createSync(recursive: true);
    for (final file in code.files) {
      File('${out.path}${file.name}').writeAsStringSync(file.text);
    }
    File('${out.path}main.dart').writeAsStringSync(_namesProgram);
    final root = Directory.fromUri(_root).path;
    final analysis =
        Process.runSync(Platform.resolvedExecutable, ['analyze', out.path], workingDirectory: root);
    expect(analysis.exitCode, 0, reason: '${analysis.stdout}');
    final run = Process.runSync(Platform.resolvedExecutable, ['${out.path}main.dart'],
        workingDirectory: root);
    expect(run.exitCode, 0, reason: '${run.stderr}');
    expect(_lf(run.stdout as String).trim().split('\n'), List.filled(12, 'true'));
  }, timeout: const Timeout(Duration(minutes: 10)));

  test('a certificate and a signed message, with the types of all the modules', () {
    // The types of every module of the tests are written, and are valid Dart.
    final out = Directory.fromUri(_root.resolve('.dart_tool/generated_test_all/'));
    if (out.existsSync()) {
      out.deleteSync(recursive: true);
    }
    final sets = {
      'test_modules': ['test/data/TestModules'],
      'modules': ['test/data/Asn1Modules'],
      'rfc': [
        'test/data/Asn1Modules/Rfc5911',
        'test/data/Asn1Modules/Rfc5912',
        'test/data/Asn1Modules/Rfc6268',
      ],
    };
    final root = Directory.fromUri(_root).path;
    for (final MapEntry(:key, :value) in sets.entries) {
      final result = Process.runSync(Platform.resolvedExecutable,
          ['run', 'bin/generate.dart', ...value, '--out', '${out.path}$key', '--no-format'],
          workingDirectory: root);
      expect(result.exitCode, 0, reason: '$key: ${result.stderr}');
    }
    File('${out.path}main.dart').writeAsStringSync(_certificateProgram);
    final analysis =
        Process.runSync(Platform.resolvedExecutable, ['analyze', out.path], workingDirectory: root);
    expect(analysis.exitCode, 0, reason: '${analysis.stdout}');
    final run = Process.runSync(Platform.resolvedExecutable, ['${out.path}main.dart'],
        workingDirectory: root);
    expect(run.exitCode, 0, reason: '${run.stderr}');
    expect(_lf(run.stdout as String).trim().split('\n'), ['true', 'true', 'true', 'true']);
  }, timeout: const Timeout(Duration(minutes: 10)));

  test('a line break in a quoted string of a module is kept as it is', () {
    // The value of a string is what is between its quotes: the line break of Windows too.
    const texts = [
      'M DEFINITIONS ::= BEGIN\r\n'
          'v UTF8String ::= "a\r\nb"\r\n'
          'T ::= SEQUENCE { s UTF8String DEFAULT "c\r\n\r\nd", n NULL }\r\n'
          'END\r\n',
      'M DEFINITIONS ::= BEGIN v UTF8String ::= "a\r\nb" -- \'\n'
          'T ::= SEQUENCE { s UTF8String DEFAULT "c\rd\n", n NULL } END',
      // Without a string that has them, the line breaks are one line feed.
      'M DEFINITIONS ::= BEGIN\r\nv UTF8String ::= "ab" -- "\r\n'
          'T ::= SEQUENCE { s UTF8String DEFAULT "c d", n NULL }\r\nEND\r\n',
    ];
    final out = Directory.fromUri(_root.resolve('.dart_tool/generated_test_strings/'));
    if (out.existsSync()) {
      out.deleteSync(recursive: true);
    }
    String shown(Asn1Schema schema, List<String> modules) {
      final value = schema.getValue('v').value.text.codeUnits;
      final absent = schema.decode(Uint8List.fromList([0x30, 0x02, 0x05, 0x00]), 'T');
      return '$value ${absent.field('s')!.text.codeUnits} ${modules.single.codeUnits}';
    }

    final program = StringBuffer("import 'dart:typed_data';\n\n"
        "import 'package:miniber/miniber.dart';\n\n");
    final expected = <String>[];
    for (var i = 0; i < texts.length; i++) {
      final code = generateDart([texts[i]]);
      final folder = Directory('${out.path}t$i')..createSync(recursive: true);
      for (final file in code.files) {
        final more =
            file == code.files.first ? '\nList<String> get modulesOfTest => _asn1Modules;\n' : '';
        File('${folder.path}/${file.name}').writeAsStringSync('${file.text}$more');
      }
      program.write("import 't$i/schema_asn1.dart' as t$i;\n");
      expected.add(shown(
          Asn1Schema.parse([texts[i]]), [i == 2 ? texts[i].replaceAll('\r\n', '\n') : texts[i]]));
    }
    expect(expected[0], startsWith('[97, 13, 10, 98] [99, 13, 10, 13, 10, 100] '));
    expect(expected[1], startsWith('[97, 13, 10, 98] [99, 13, 100, 10] '));
    program
      ..write('\nString shown(Asn1Schema schema, List<String> modules) {\n'
          "  final value = schema.getValue('v').value.text.codeUnits;\n"
          "  final absent = schema.decode(Uint8List.fromList([0x30, 0x02, 0x05, 0x00]), 'T');\n"
          r"  return '$value ${absent.field('s')!.text.codeUnits} ${modules.single.codeUnits}';"
          '\n}\n\nvoid main() {\n')
      ..writeAll([
        for (var i = 0; i < texts.length; i++) '  print(shown(t$i.schema, t$i.modulesOfTest));\n'
      ])
      ..write('}\n');
    File('${out.path}main.dart').writeAsStringSync(program.toString());
    final root = Directory.fromUri(_root).path;
    final analysis =
        Process.runSync(Platform.resolvedExecutable, ['analyze', out.path], workingDirectory: root);
    expect(analysis.exitCode, 0, reason: '${analysis.stdout}');
    final run = Process.runSync(Platform.resolvedExecutable, ['${out.path}main.dart'],
        workingDirectory: root);
    expect(run.exitCode, 0, reason: '${run.stderr}');
    expect(_lf(run.stdout as String).trim().split('\n'), expected);
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('the tool says in one line that a file is not UTF-8 text', () {
    final out = Directory.fromUri(_root.resolve('.dart_tool/generated_test_files/'));
    if (out.existsSync()) {
      out.deleteSync(recursive: true);
    }
    final folder = Directory('${out.path}modules')..createSync(recursive: true);
    // "é" in Latin-1, in a comment.
    final file = File('${folder.path}/latin.asn')
      ..writeAsBytesSync([...'M DEFINITIONS ::= BEGIN T ::= NULL END -- '.codeUnits, 0xe9, 0x0a]);
    final root = Directory.fromUri(_root).path;
    for (final input in [file.path, folder.path]) {
      final result = Process.runSync(Platform.resolvedExecutable,
          ['run', 'bin/generate.dart', input, '--out', '${out.path}code', '--no-format'],
          workingDirectory: root);
      expect(result.exitCode, 1, reason: '${result.stderr}');
      final lines = _lf(result.stderr as String).trim().split('\n');
      expect(lines, hasLength(1), reason: '${result.stderr}');
      expect(lines.single, endsWith('latin.asn: the file is not UTF-8 text.'));
      expect(result.stdout, isEmpty);
      expect(Directory('${out.path}code').existsSync(), isFalse);
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}

// A program for the types with the names of Dart and of the library, and for the alternatives
// without a name: values encoded and decoded.
const _namesProgram = r'''
import 'dart:typed_data';

import 'package:miniber/miniber.dart' as miniber;

import 'schema_asn1.dart';

Uint8List bytes(List<int> octets) => Uint8List.fromList(octets);

bool refused(void Function() body) {
  try {
    body();
    return false;
  } on miniber.Asn1ParseException {
    return true;
  }
}

void main() {
  final names = Names(
      int_: BigInt.one,
      bool_: true,
      double_: 1.5,
      num_: 4,
      class_: true,
      schema2: BigInt.two,
      value: TakenAsn1ClassField.bool_,
      dynamic_: TakenAsn1ClassDouble_(2.5),
      override: miniber.BitString(bytes([0x40]), 6),
      options: TakenAsn1Element(int_: BigInt.from(9)),
      string: 'a',
      list: []);
  final back = Names.decode(names.encode());
  final chosen = back.dynamic_;
  print(back.int_ == BigInt.one && back.bool_ && back.double_ == 1.5 && back.num_ == 4);
  print(back.class_ && back.schema2 == BigInt.two && back.codec2 == null && back.string == 'a');
  print(back.value == TakenAsn1ClassField.bool_ && back.override![TakenAsn1CodecBits.bool_]);
  print(chosen is TakenAsn1ClassDouble_ && chosen.value == 2.5 && back.list!.isEmpty);
  print(back.options!.int_ == BigInt.from(9) && back.options!.bool_ == null);
  print(int_ + schema2 + double_ == 18 && TakenAsn1CodecBits.int_ == 0);
  print(Names.fromJsonText(names.toJsonText()).encode().join() == names.encode().join());

  // The alternative without a name is decoded and encoded; the others are as they were.
  final number = C.decode(bytes([2, 1, 5]));
  print(number is CValue && number.value == BigInt.from(5) && number.encode().join() == '215');
  final flag = C.decode(bytes([1, 1, 255]));
  print(flag is CB && flag.value && CB(false).encode().join() == '110' &&
      refused(() => C.decode(bytes([4, 0]))) && refused(() => C.decode(bytes([2, 0]))));
  print(D.decode(bytes([2, 1, 5])) is DValue && D.decode(bytes([1, 1, 0])) is DBoolean &&
      D.decode(bytes([5, 0])) is DX && DValue(BigInt.one).encode().join() == '211');
  final text = E.decode(bytes([12, 1, 65]));
  print(E.decode(bytes([5, 0])) is EValue && EValue().encode().join() == '50' &&
      text is EUtF8String && text.value == 'A' && E.decode(bytes([0x85, 0])) is EUnknown);
  final inner = F.decode(bytes([2, 1, 5]));
  print(inner is FC && inner.value is CValue && inner.encode().join() == '215' &&
      F.decode(bytes([4, 0])) is FOctetString);
}
''';

// A program for the types of the RFC modules: a certificate and a signed message decoded,
// encoded again to the same bytes, and written as JSON and XML that read back to them.
const _certificateProgram = r'''
import 'dart:io';
import 'dart:typed_data';

import 'rfc/schema_asn1.dart';

bool same(Uint8List a, Uint8List b) {
  if (a.length != b.length) {
    return false;
  }
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}

void main() {
  final cer = File('test/data/SelfSigned.cer').readAsBytesSync();
  final certificate = Certificate.decode(cer);
  print(same(certificate.encode(), cer));
  print(same(Certificate.fromJsonText(certificate.toJsonText()).encode(), cer) &&
      same(Certificate.fromXmlText(certificate.toXmlText()).encode(), cer));
  final cms = File('test/data/SignedCms.der').readAsBytesSync();
  final message = CryptographicMessageSyntax2010ContentInfo.decode(cms);
  print(same(message.encode(), cms));
  print(same(CryptographicMessageSyntax2010ContentInfo.fromJsonText(message.toJsonText()).encode(), cms));
}
''';
