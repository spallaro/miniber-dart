// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

// The guide is the wiki of the MiniBer repository, one for the libraries of all the languages.
// The Dart examples of its pages are put in a program and run here, when the wiki is cloned
// beside this repository (or MINIBER_WIKI says where it is), and what they give is checked
// against what their comments say.

import 'dart:io';

import 'package:miniber/miniber.dart' show generateDart;
import 'package:test/test.dart';

/// How an example of a page is run, and what it prints.
///
/// In [code], `@` is the example, `@1`, `@2`... the examples of the page by their position
/// (an example often goes on from an earlier one), `@values` the example with each of its
/// lines printed, and `@throws` the example with each statement tried and its error printed.
final class _Example {
  const _Example(this.code, this.prints) : written = null;

  /// An example that is not run, because it is generated code, shown without the bodies: its
  /// lines must be, in their order, in the file with that name the generator writes for the
  /// module of the guide.
  const _Example.written(String this.written)
      : code = '',
        prints = const [];

  final String code;
  final List<String> prints;
  final String? written;
}

// The schema of the module of chapter 11, which the program has as shopText.
const _shop = 'final shop = Asn1Schema.parse([shopText]);';

// The order of chapters 12 and 13.
const _orderValue = '''
{
  'id': 42,
  'customer': 'Mario Rossi',
  'status': 'shipped',
  'items': [
    {'code': 'A-100', 'quantity': 2},
    {'code': 'B-200', 'quantity': 1},
  ],
  'payment': {'cash': null},
}''';

const _orderDer = '30 31 80 01 2A 81 0B 4D 61 72 69 6F 20 52 6F 73 73 69 83 01 01 A4 18 30 0A 80 '
    '05 41 2D 31 30 30 81 01 02 30 0A 80 05 42 2D 32 30 30 81 01 01 A5 02 81 00';

const _orderJson = '{"id":42,"customer":"Mario Rossi","status":"shipped","items":[{"code":"A-100",'
    '"quantity":2},{"code":"B-200","quantity":1}],"payment":{"cash":null}}';

// What the examples of chapters 2 and 3 are about.
const _data = '''
final data = Uint8List.fromList([0x01, 0x01, 0xFF, 0x9F, 0x1A, 0x02, 0x12, 0x34, 0x5C, 0x00,
    0xDF, 0x02, 0x81, 0x02, 0xAB, 0xCD, 0xE1, 0x05, 0x30, 0x03, 0x02, 0x01, 0x01]);
final nodes = decode(data);
''';

// A file with one node that has five inner nodes, the last a SEQUENCE: for NoCopy and Lazy.
const _file = '''
final file = Uint8List(128 + 4096);
file.setAll(0, [0x30, 0x0E, 0x05, 0x00, 0x05, 0x00, 0x05, 0x00, 0x05, 0x00, 0x30, 0x04, 0x02, 0x02, 0x00, 0x07]);
file.setAll(128, [0x04, 0x82, 0x0F, 0xFC]);
''';

const Map<String, List<_Example>> _pages = {
  // The import of the package, which every program here has already: nothing to run.
  'Dart': [_Example('', [])],
  'Tags,-classes-and-nodes': [
    _Example('@values', [
      '[0]',
      '[APPLICATION 1]',
      '[PRIVATE 2]',
      '[UNIVERSAL 12]',
      '[3]',
    ]),
  ],
  'Decoding': [
    _Example('@ print(nodes.length); print(nodes[4].nodes![0].nodes![0].readInt32());', ['5', '1']),
    _Example('@values', [
      '30 06 02 01 05 01 01 FF',
      '30 06 02 01 05 01 01 FF',
      '30 06 02 01 05 01 01 FF',
      '30 06 02 01 05 01 01 FF',
      '02 01 05',
    ]),
    _Example('$_file @ print(nodes.length); print(part[0].length); print(part[0].offset);',
        ['58', '4092', '0']),
    _Example(
        'final file = Uint8List.fromList([0x30, 0x0F, 0x05, 0x00, 0x05, 0x00, 0x05, 0x00, 0x05, '
        '0x00, 0x30, 0x05, 0x02, 0x01, 0x07, 0x05, 0x00]); '
        '@ print(nodes.length); print(fields.length); print(fields[0].readInt32());',
        ['1', '2', '7']),
  ],
  'Navigating-nodes': [
    _Example(
        '$_data @ print(integer.readInt32()); print(identical(integer, same));', ['1', 'true']),
    _Example(
        '$_data print("-"); @ print([ones.length, private2.length, integers.length, '
        'private1.length, first!.tag]);',
        [
          '-',
          '0x01 (01): Class=Universal, ContentType=Primitive, Length=1',
          '0x1A (9F 1A): Class=ContextSpecific, ContentType=Primitive, Length=2',
          '0x1C (5C): Class=Application, ContentType=Primitive, Length=0',
          '0x02 (DF 02): Class=Private, ContentType=Primitive, Length=2',
          '0x01 (E1): Class=Private, ContentType=Constructed, Length=5',
          '0x10 (30): Class=Universal, ContentType=Constructed, Length=3',
          '0x02 (02): Class=Universal, ContentType=Primitive, Length=1',
          '[2, 1, 1, 1, [26]]',
        ]),
  ],
  'Encodings-inside-OCTET-STRINGs': [
    _Example('@ print(value); print(extnValue.nodes);', ['7', 'null']),
    _Example('@1 @2 print(hex(changed.encode()));', ['04 05 30 03 02 01 08']),
  ],
  'Reading-values': [
    _Example('@ print([oid, name, number, flag]);', ['[2.5.4.3, MiniBer, 5, true]']),
    _Example('@ print([bits.length, bits[0], bits[1], four]);', ['101', '[3, true, false, 1011]']),
  ],
  'Strict-DER-and-CER': [
    _Example('@throws', [
      'Asn1ParseException: Not valid DER: BOOLEAN TRUE must be 0xFF, found 0x01 (11.1) (offset 0).',
      'Asn1ParseException: Not valid DER: lengths must use the definite form (10.1) (offset 0).',
      'Asn1ParseException: Not valid CER: constructed encodings must use the indefinite length '
          'form (9.1) (offset 0).',
    ]),
  ],
  'Data-without-contents': [
    _Example(
        '@ print(dol.map((n) => "\${hex(n.identifierOctets!)}, length \${n.length}").join(" / ")); '
        'print(dol.every((n) => n.contents == null || n.contents!.isEmpty)); print(hex(again));',
        ['9F 02, length 6 / 9F 1A, length 2 / 95, length 5', 'true', '9F 02 06 9F 1A 02 95 05']),
  ],
  'Untrusted-data-and-errors': [
    _Example('final input = Uint8List.fromList([0x01, 0x01, 0x01]); @',
        ['Rejected: Not valid DER: BOOLEAN TRUE must be 0xFF, found 0x01 (11.1) (offset 0).']),
  ],
  'Building-nodes': [
    _Example('@ print(hex(node.encode()));',
        ['30 12 30 0D 06 09 2A 86 48 86 F7 0D 01 01 01 05 00 80 01 05']),
    _Example('@values', [
      '80 01 05',
      'A1 03 02 01 05',
      '45 02 01 02',
      'E3 05 05 00 01 01 00',
    ]),
    _Example(
        'final data = Uint8List.fromList([0x30, 0x0A, 0xA0, 0x03, 0x02, 0x01, 0x05, 0x31, 0x03, '
        '0x02, 0x01, 0x07]); @ print(hex(der));',
        ['30 0E A0 03 02 01 05 31 07 02 01 09 02 02 01 2C']),
    _Example('@values', ['31 07 02 01 02 02 02 01 2C', '31 06 01 01 FF 0C 01 61']),
  ],
  'Encoding': [
    _Example(
        'final node = Node.sequence([Node.sequence([Node.objectIdentifier("1.2.840.113549.1.1.1"), '
        'Node.asn1Null()]), Node.integer(5).implicit(Tag.context(0))]); '
        '@ print(hex(der)); print(hex(cer)); print(hex(several));',
        [
          '30 12 30 0D 06 09 2A 86 48 86 F7 0D 01 01 01 05 00 80 01 05',
          '30 80 30 80 06 09 2A 86 48 86 F7 0D 01 01 01 05 00 00 00 80 01 05 00 00',
          '05 00 01 01 FF',
        ]),
    _Example('@values', ['30 80 01 01 01 04 81 01 AA 00 00', '30 06 01 01 01 04 01 AA']),
  ],
  'ASN.1-modules': [
    _Example('@ print(oid);', [
      'id [0] IMPLICIT INTEGER',
      'customer [1] IMPLICIT UTF8String',
      'express [2] IMPLICIT BOOLEAN DEFAULT FALSE',
      'status [3] IMPLICIT Status',
      'items [4] IMPLICIT SEQUENCE OF Item',
      'payment [5] EXPLICIT Payment OPTIONAL',
      '1.2.380.1',
    ]),
    _Example(
        '@ print(unique);', ['id: FixedTypeValue', 'ExtnType: Type', 'Critical: ValueSet', 'true']),
    _Example('@2 print("-"); @ print([oid, type, given]); print([found!.name, valueType]);', [
      'id: FixedTypeValue',
      'ExtnType: Type',
      'Critical: ValueSet',
      '-',
      '{ ext-KeyUsage | ext-BasicConstraints, ... }',
      '[2.5.29.15, BIT STRING { digitalSignature(0), keyCertSign(5) }, false]',
      '[ext-BasicConstraints, BasicConstraints]',
    ]),
    _Example('@ print([order.name, items, constraint]);',
        ['[SIGNED, SEQUENCE OF UTF8String, SIZE (1..3)]']),
    _Example(
        r'final schema = Asn1Schema.parse(["M DEFINITIONS ::= BEGIN\n  Small Other ::= 5\n  '
        r'T ::= INTEGER\nEND"]); @',
        ['Information object (set) Small is not supported: skipped. (module M, line 2, column 3)']),
    _Example('@throws',
        ['Asn1SchemaException: Type Unknown is not defined. (module M, line 2, column 22)']),
  ],
  'Decoding-with-a-schema': [
    _Example(
        "$_shop final data = shop.encode('Order', $_orderValue); @ "
        "print([id, order.field('id')!.integer == BigInt.from(42), customer, express, "
        "order.field('express')!.isDefault, status, order.field('status')!.number, paidWith, code]);",
        ['A-100 x2', 'B-200 x1', '[42, true, Mario Rossi, false, true, shipped, 1, cash, B-200]']),
    _Example(
        'final schema = Asn1Schema.parse(["M DEFINITIONS AUTOMATIC TAGS ::= BEGIN '
        'S ::= SEQUENCE { a INTEGER, b BOOLEAN DEFAULT FALSE } END"]); @throws',
        [
          'Asn1ParseException: S.b: Not valid DER: a value equal to the DEFAULT must not be '
              'encoded (11.5) (offset 5).',
        ]),
    _Example(
        'final schema = Asn1Schema.parse(["M DEFINITIONS ::= BEGIN Key ::= OCTET STRING (SIZE (16)) '
        'END"]); final data = Uint8List.fromList([0x04, 0x02, 0x01, 0x02]); @throws',
        [
          'Asn1ParseException: Key: the size 2 is not allowed by the constraint (SIZE (16)) '
              '(offset 0).',
        ]),
    _Example(
        'final data = Node.sequence([Node.objectIdentifier("1.2.840.10045.2.1"), '
        'Node.objectIdentifier("1.2.840.10045.3.1.7")]).encode(); @ print(curve);',
        ['1.2.840.10045.3.1.7']),
    _Example(
        'final data = Node.sequence([Node.objectIdentifier("2.5.29.19"), Node.octetString('
        'Node.sequence([Node.boolean(true)]).encode())]).encode(); @ print([id, hex(bytes), ca]);',
        ['[2.5.29.19, 30 03 01 01 FF, true]']),
    _Example(
        'final explicit88 = File("test/data/Asn1Modules/PKIX1Explicit88.asn").readAsStringSync(); '
        'final implicit88 = File("test/data/Asn1Modules/PKIX1Implicit88.asn").readAsStringSync(); '
        'final der = File("test/data/SelfSigned.cer").readAsBytesSync(); @ '
        'print([version, certificate.get("tbsCertificate.version")!.namedValue, notAfter.isUtc, '
        'notAfter.year > 2000, certificate.get("tbsCertificate.extensions")!.items.isNotEmpty]);',
        ['[2, v3, true, true, true]']),
  ],
  'Encoding-with-a-schema': [
    _Example('$_shop @ print(hex(der));', [_orderDer]),
    _Example('$_shop @1 @ print(json); print(hex(again) == hex(der)); print(fromValues);',
        [_orderJson, 'true', '{', '  "code": "C-1",', '  "quantity": 3', '}']),
    _Example(
        "$_shop @1 final order = shop.decode(der, 'Order'); @ print(xml); "
        'print(hex(shop.encodeElement(back)) == hex(der));',
        [
          '<Order><id>42</id><customer>Mario Rossi</customer><status><shipped/></status><items>'
              '<Item><code>A-100</code><quantity>2</quantity></Item><Item><code>B-200</code>'
              '<quantity>1</quantity></Item></items><payment><cash/></payment></Order>',
          'true',
        ]),
    _Example('$_shop @1 @ print(hex(changed)); print(hex(same) == hex(der));', [
      '30 2E 80 01 2A 81 0C 41 6E 6E 61 20 42 69 61 6E 63 68 69 83 01 01 A4 18 30 0A 80 05 41 2D '
          '31 30 30 81 01 02 30 0A 80 05 42 2D 32 30 30 81 01 01',
      'true',
    ]),
    _Example(
        "$_shop final newer = Asn1Schema.parse([shopText.replaceFirst('...', "
        "'..., note UTF8String OPTIONAL')]); "
        "final dataFromANewerVersion = newer.encode('Order', {...$_orderValue, 'note': 'fragile'}); "
        "@ final read = newer.decode(updated, 'Order'); "
        "print([old.unknownExtensions.length, read.field('id')!.number, read.field('note')!.text]);",
        ['[1, 8, fragile]']),
    _Example('$_shop @ print(hex(both));', ['30 0C 30 08 80 03 43 2D 31 81 01 03 05 00']),
  ],
  'Generated-code': [
    _Example.written('shop_asn1.dart'),
    _Example.written('shop_asn1.dart'),
    _Example(
        '@ print(hex(der)); print([back.express, back.customer, hex(delivered), id]); print(json);',
        [
          'cash',
          _orderDer,
          '[false, Anna Bianchi, 0A 01 02, 1.2.380.1]',
          '{"id":42,"customer":"Anna Bianchi","status":"shipped","items":[{"code":"A-100",'
              '"quantity":2},{"code":"B-200","quantity":1}],"payment":{"cash":null}}',
        ]),
  ],
};

/// The code without what a formatter changes: the spaces, and the comma before what closes a
/// list.
String _bare(String code) =>
    code.replaceAll(RegExp(r'\s+'), '').replaceAllMapped(RegExp(r',([)\]}])'), (m) => m[1]!);

final RegExp _block = RegExp(r'^```([a-z0-9]*)\n(.*?)^```', multiLine: true, dotAll: true);

/// A line of an example without the comment at its end.
String _code(String line) {
  final at = line.indexOf(' // ');
  return (at < 0 ? line : line.substring(0, at)).trimRight();
}

bool _isStatementStart(String line) =>
    line.isNotEmpty && !line.startsWith(' ') && !line.startsWith('//') && !line.startsWith(']');

/// The example with each expression printed: the lines that declare a name stay as they are.
String _values(String block) => [
      for (final line in block.split('\n'))
        if (_isStatementStart(line) && !line.startsWith('final '))
          'print(show(${_code(line).replaceFirst(RegExp(r';$'), '')}));'
        else
          line
    ].join('\n');

/// The example with each statement tried, and the error it throws printed.
String _throws(String block) => [
      for (final line in block.split('\n'))
        if (_isStatementStart(line))
          'try { ${_code(line)} print("no error"); } catch (e) { print(e); }'
        else
          line
    ].join('\n');

// In one pass: an example can have an @ of its own (a table constraint, {@extnID}).
String _fill(String code, List<String> blocks, int index) =>
    code.replaceAllMapped(RegExp(r'@(values|throws|\d+)?'), (m) {
      final block = blocks[index];
      return switch (m[1]) {
        null => '\n$block\n',
        'values' => _values(block),
        'throws' => _throws(block),
        final number => '\n${blocks[int.parse(number) - 1]}\n',
      };
    });

void main() {
  final root = Directory.current.uri;
  final wiki = Platform.environment['MINIBER_WIKI'];
  final folder =
      wiki != null ? Directory(wiki) : Directory.fromUri(root.resolve('../MiniBer.wiki/'));
  final skip = File.fromUri(folder.uri.resolve('Home.md')).existsSync()
      ? null
      : 'the wiki is not cloned beside the repository';

  test('the Dart examples of the guide run, and give what they say', () {
    // The module of the guide, of chapter 11: the examples of the chapters after it are about
    // it, and those of chapter 14 use the classes generated from it.
    final module = _block
        .allMatches(File.fromUri(folder.uri.resolve('ASN.1-modules.md'))
            .readAsStringSync()
            .replaceAll('\r\n', '\n'))
        .firstWhere((m) => m[1] == 'asn1')[2]!;
    final out = Directory.fromUri(root.resolve('.dart_tool/guide_test/'))
      ..createSync(recursive: true);
    final generated = {
      for (final file in generateDart([module]).files) file.name: file.text
    };
    for (final MapEntry(key: name, value: text) in generated.entries) {
      File.fromUri(out.uri.resolve(name)).writeAsStringSync(text);
    }

    final program = StringBuffer('''
// ignore_for_file: type=lint, unused_local_variable, unnecessary_statements, dead_code
import 'dart:io';
import 'dart:typed_data';

import 'package:miniber/miniber.dart';

import 'schema_asn1.dart';

const shopText = r\'\'\'
$module\'\'\';

String hex(Uint8List data) =>
    data.map((b) => b.toRadixString(16).padLeft(2, '0')).join(' ').toUpperCase();

String show(Object? value) => switch (value) {
      Node() => hex(value.encode(value.indefiniteLength ? EncodingRules.ber : EncodingRules.der)),
      Nodes() => hex(encode(value, EncodingRules.ber)),
      Uint8List() => hex(value),
      _ => '\$value',
    };
''');
    final expected = <String>[];
    final calls = StringBuffer();
    var number = 0;
    final files = folder.listSync().whereType<File>().toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final file in files) {
      final name = file.uri.pathSegments.last;
      if (!name.endsWith('.md')) {
        continue;
      }
      final page = Uri.decodeComponent(name.substring(0, name.length - 3));
      final text = file.readAsStringSync().replaceAll('\r\n', '\n');
      final blocks = [
        for (final m in _block.allMatches(text))
          if (m[1] == 'dart') m[2]!
      ];
      final examples = _pages[page] ?? const <_Example>[];
      // An example added to a page changes the count: the test fails until it is looked at.
      expect(blocks.length, examples.length, reason: 'the Dart examples of $page');
      for (var i = 0; i < examples.length; i++) {
        if (examples[i].written case final name?) {
          final code = _bare(generated[name]!);
          var at = 0;
          for (final line in blocks[i].split('\n')) {
            // A comma that ends a line may be one the formatter adds.
            final wanted = _bare(line).replaceFirst(RegExp(r',$'), '');
            if (wanted.isEmpty || wanted.startsWith('//...')) {
              continue;
            }
            final found = code.indexOf(wanted, at);
            expect(found, isNonNegative, reason: 'example ${i + 1} of $page: $name has no "$line"');
            at = found + wanted.length;
          }
          continue;
        }
        number++;
        expected
          ..add('# $page ${i + 1}')
          ..addAll(examples[i].prints);
        program.write('\nvoid example$number() {\n${_fill(examples[i].code, blocks, i)}\n}\n');
        calls.write("  print('# $page ${i + 1}');\n  example$number();\n");
      }
    }
    program.write('\nvoid main() {\n$calls}\n');
    final main = File.fromUri(out.uri.resolve('main.dart'))..writeAsStringSync('$program');
    final result = Process.runSync(Platform.resolvedExecutable, [main.path],
        workingDirectory: Directory.fromUri(root).path);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    final lines = (result.stdout as String).replaceAll('\r\n', '\n').trimRight().split('\n');
    if (Platform.environment['MINIBER_GUIDE_PRINT'] != null) {
      print(lines.join('\n'));
    }
    expect(lines, expected);
  }, skip: skip, timeout: const Timeout(Duration(minutes: 5)));
}
