// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

import 'package:miniber/miniber.dart';
import 'package:test/test.dart';

Matcher throwsSchemaWith(String text) =>
    throwsA(isA<Asn1SchemaException>().having((e) => e.message, 'message', contains(text)));

Asn1Schema parse(String body, [String header = 'M DEFINITIONS ::= BEGIN']) =>
    Asn1Schema.parse(['$header\n$body\nEND']);

const attr =
    'ATTR ::= CLASS { &id OBJECT IDENTIFIER UNIQUE, &Type } WITH SYNTAX { TYPE &Type ID &id }\n'
    'at-name ATTR ::= { TYPE UTF8String ID { 1 2 3 1 } }\n'
    'at-age ATTR ::= { TYPE INTEGER ID { 1 2 3 2 } }\n';

void main() {
  test('the header of a module: EXPORTS and IMPORTS', () {
    expect(() => parse('EXPORTS A, B  A ::= INTEGER'), throwsSchemaWith('at the end of EXPORTS'));
    final schema = Asn1Schema.parse([
      'Other DEFINITIONS ::= BEGIN EXPORTS Size; Size ::= INTEGER END',
      'M DEFINITIONS ::= BEGIN\n'
          'IMPORTS Size FROM Other other-id WITH SUCCESSORS;\n'
          'A ::= SEQUENCE { size Size }\nEND'
    ]);
    expect(schema.getType('M.A').components[0].type.resolve()!.kind, Asn1TypeKind.integer);
    expect(() => parse('IMPORTS Size FROM Other'), throwsSchemaWith('at the end of IMPORTS'));
  });

  test('comments and strings of the text', () {
    final schema = parse('/* one /* nested */ still a comment */\n'
        'A ::= INTEGER -- to the end -- B ::= BOOLEAN\n'
        'text UTF8String ::= "a ""quoted"" word"');
    expect(schema.getType('A').kind, Asn1TypeKind.integer);
    expect(schema.getType('B').kind, Asn1TypeKind.boolean);
    expect(schema.getValue('text').value.text, 'a "quoted" word');
  });

  test('a MACRO is skipped, the module is still read', () {
    final schema = parse('OPERATION MACRO ::= BEGIN TYPE NOTATION ::= "x" END\nA ::= INTEGER');
    expect(schema.diagnostics.single.message, 'MACRO OPERATION is not supported: skipped.');
    expect(schema.getType('A').kind, Asn1TypeKind.integer);
    expect(() => parse('OPERATION MACRO ::= BEGIN TYPE'), throwsSchemaWith('has no END'));
  });

  test('names defined twice', () {
    const cls = 'C ::= CLASS { &id INTEGER UNIQUE }\n';
    expect(() => parse('${cls}C ::= CLASS { &id INTEGER UNIQUE }'),
        throwsSchemaWith('C is defined twice.'));
    expect(() => parse('P{T} ::= SEQUENCE { a T }\nP{T} ::= SET { a T }'),
        throwsSchemaWith('P is defined twice.'));
    expect(() => parse('P{T} ::= SEQUENCE { a T }\nP{INTEGER:max} OCTET STRING ::= { \'00\'H }'),
        throwsSchemaWith('P is defined twice.'));
    expect(
        () => parse('PC{T} ::= CLASS { &id INTEGER UNIQUE, &Type DEFAULT T }\n'
            'PC{T} ::= CLASS { &id INTEGER UNIQUE }'),
        throwsSchemaWith('PC is defined twice.'));
    expect(() => parse('${attr}Known ATTR ::= { at-name }\nKnown ATTR ::= { at-age }'),
        throwsSchemaWith('Known is defined twice.'));
    expect(() => parse('one INTEGER ::= 1\none INTEGER ::= 2'),
        throwsSchemaWith('Value one is defined twice.'));
    expect(
        () => parse('A ::= INTEGER\nA ::= BOOLEAN'), throwsSchemaWith('Type A is defined twice.'));
  });

  test('parameterized assignments are kept, and read where they are used', () {
    final schema = parse('Small{INTEGER:max} INTEGER ::= { 1..max }\n'
        'Tiny ::= Small{5}\n'
        'Octets{INTEGER:max} OCTET STRING ::= { \'00\'H }\n'
        'One ::= Octets{1}\n'
        'twice{INTEGER:x} INTEGER ::= x\n'
        'ten INTEGER ::= twice{10}\n'
        'Holder{INTEGER:start} ::= SEQUENCE { a INTEGER DEFAULT start }\n'
        'Held ::= Holder{7}');
    expect(schema.diagnostics, isEmpty);
    expect(schema.getType('Tiny').resolve()!.kind, Asn1TypeKind.integer);
    expect(schema.getType('One').resolve()!.kind, Asn1TypeKind.octetString);
    expect(schema.getValue('ten').value.number, BigInt.from(10));
    expect(schema.getType('Held').resolve()!.components[0].defaultValue!.number, BigInt.from(7));
    final skipped = parse('odd{T} ::= 5\nA ::= INTEGER');
    expect(skipped.diagnostics.single.message,
        'Parameterized assignment odd is not supported: skipped.');
    expect(skipped.getType('A').kind, Asn1TypeKind.integer);
  });

  test('objects and object sets given for parameters', () {
    final schema = parse('${attr}Known ATTR ::= { at-name | at-age }\n'
        'named{ATTR:other} ATTR ::= { TYPE BOOLEAN ID { 1 2 3 9 } }\n'
        'WithObject{ATTR:one} ::= SEQUENCE { id ATTR.&id({ {one} }), value ATTR.&Type }\n'
        'ByName ::= WithObject{at-name}\n'
        'InPlace ::= WithObject{{ TYPE BOOLEAN ID { 1 2 3 4 } }}\n'
        'Passed{ATTR:inner} ::= WithObject{inner}\n'
        'Twice ::= Passed{at-age}\n'
        'WithSet{M.ATTR:Set} ::= SEQUENCE { id ATTR.&id({Set}), value ATTR.&Type({Set}{@id}) }\n'
        'OfKnown ::= WithSet{{Known}}');
    expect(schema.getType('ByName').resolve()!.kind, Asn1TypeKind.sequence);
    expect(schema.getType('InPlace').resolve()!.kind, Asn1TypeKind.sequence);
    expect(schema.getType('Twice').resolve()!.kind, Asn1TypeKind.sequence);
    expect(schema.getType('OfKnown').resolve()!.kind, Asn1TypeKind.sequence);
    final noSet = parse('${attr}WithSet{ATTR:Set} ::= SEQUENCE { id ATTR.&id({Set}) }\n'
        'Bad ::= WithSet{at-name}');
    expect(noSet.diagnostics.single.message,
        contains('Expected an object set in braces for Set, found "at-name".'));
    final noValues = parse('Small{INTEGER:Allowed} ::= INTEGER (Allowed)\nBad ::= Small{5}');
    expect(noValues.diagnostics.single.message,
        contains('Expected a set of values in braces for Allowed, found "5".'));
    final tooMany = parse('Small{INTEGER:Allowed} ::= INTEGER (Allowed)\nBad ::= Small{{5}, 6}');
    expect(tooMany.diagnostics.single.message, contains('Expected 1 parameter(s), found more.'));
  });

  test('an object set of a parameterized class', () {
    final schema = parse('PC{T} ::= CLASS { &id INTEGER UNIQUE, &value T }\n'
        'Objects PC{BOOLEAN} ::= { { &id 1, &value TRUE } }');
    expect(schema.getObjectSet('Objects').objects.single.get('id'), isNotNull);
  });

  test('the fields of a class', () {
    final schema = parse('C ::= CLASS { &id INTEGER UNIQUE, &Type DEFAULT BOOLEAN, '
        '&value &Type OPTIONAL, &Values &Type OPTIONAL }');
    final fields = schema.getClass('C').fields;
    expect(fields[1].hasDefault, isTrue);
    expect(fields[1].defaultType!.kind, Asn1TypeKind.boolean);
    expect(fields[2].kind, Asn1FieldKind.variableTypeValue);
    expect(fields[2].typeField, '&Type');
    expect(fields[3].kind, Asn1FieldKind.variableTypeValueSet);
  });

  test('the types written with keywords', () {
    final schema = parse('A ::= SEQUENCE { e EXTERNAL, o OID-IRI, r RELATIVE-OID-IRI, '
        'p EMBEDDED PDV, c CHARACTER STRING }');
    final components = schema.getType('A').components;
    expect([
      for (final c in components) c.type.universalType
    ], [
      UniversalTypes.external,
      UniversalTypes.oidIri,
      UniversalTypes.relativeOidIri,
      UniversalTypes.embeddedPdv,
      UniversalTypes.characterString
    ]);
    expect([for (final c in components) c.type.toString()],
        ['EXTERNAL', 'OID-IRI', 'RELATIVE-OID-IRI', 'EMBEDDED PDV', 'CHARACTER STRING']);
  });

  test('INSTANCE OF needs a class, and takes a table constraint', () {
    expect(() => parse('A ::= INSTANCE OF INTEGER'),
        throwsSchemaWith('INSTANCE OF needs an information object class: INTEGER is a type.'));
    final schema = parse('${attr}Known ATTR ::= { at-name | at-age }\n'
        'A ::= INSTANCE OF ATTR ({Known})');
    final instance = schema.getType('A');
    expect(instance.components.map((c) => c.name), ['type-id', 'value']);
    expect(instance.components[1].type.definedBy, 'type-id');
  });

  test('a value of another module, by its name', () {
    final schema = Asn1Schema.parse([
      'Other DEFINITIONS ::= BEGIN limit INTEGER ::= 42 END',
      'M DEFINITIONS ::= BEGIN A ::= SEQUENCE { a INTEGER DEFAULT Other.limit } END'
    ]);
    expect(schema.getType('M.A').components[0].defaultValue!.text, 'Other.limit');
  });
}
