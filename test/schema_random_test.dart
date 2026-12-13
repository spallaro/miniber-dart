// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

// Data and modules changed at random: whatever they are, the library gives a value or says what
// is wrong with its own errors, and a value that was decoded is written again, as JSON and XML too.

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:miniber/miniber.dart';
import 'package:test/test.dart';

import 'schema_vectors_test.dart' show FileSources;

/// How many values to try: MINIBER_RANDOM=n for more than the tests do by themselves.
int _count(int usual) => int.tryParse(Platform.environment['MINIBER_RANDOM'] ?? '') ?? usual;

Uint8List _changed(Uint8List data, Random random) {
  final out = Uint8List.fromList(data);
  final changes = 1 + random.nextInt(3);
  for (var i = 0; i < changes; i++) {
    final at = random.nextInt(out.length);
    switch (random.nextInt(4)) {
      case 0:
        out[at] = random.nextInt(256);
      case 1:
        out[at] ^= 1 << random.nextInt(8);
      case 2:
        out[at] = const [0x00, 0x80, 0xff, 0x30, 0x31, 0xa0, 0x05, 0x02][random.nextInt(8)];
      default:
        final end = at + random.nextInt(out.length - at);
        return Uint8List.fromList([...out.sublist(0, at), ...out.sublist(end)]);
    }
  }
  return out;
}

const _options = [
  DecodeOptions.none,
  DecodeOptions.requireDer,
  DecodeOptions.checkConstraints,
  DecodeOptions.requireCer,
];

/// The value as JSON and as XML, each read again: a value, or the errors of the library.
List<(bool, String)> _texts(Asn1Schema schema, Asn1Element element) {
  final texts = <(bool, String)>[];
  for (final json in [true, false]) {
    for (final indented in [false, true]) {
      final String text;
      try {
        text = json
            ? schema.elementToJson(element, indented: indented)
            : schema.elementToXml(element, indented: indented);
      } on ArgumentError {
        // A character that XML can't have.
        continue;
      } on Asn1ParseException {
        // Contents that were not checked when decoding, and are not a value: a REAL, a time.
        continue;
      }
      texts.add((json, text));
      _read(schema, element.type, json, text, DecodeOptions.none);
    }
  }
  return texts;
}

/// Reads a text as a value of the type. Returns whether it was one.
bool _read(Asn1Schema schema, Asn1Type type, bool json, String text, DecodeOptions options) {
  try {
    final element = json
        ? schema.fromJson(text, type, options: options)
        : schema.fromXml(text, type, options: options);
    element.toString();
    schema.encodeElement(element);
    return true;
  } on Asn1ParseException {
    return false;
  }
}

const _letters = '{}[]",:<>/&;#x0123456789-+.eE \n\\tfnAaTNI';

String _changedText(String text, Random random) {
  var out = text;
  final changes = 1 + random.nextInt(2);
  for (var i = 0; i < changes && out.isNotEmpty; i++) {
    final at = random.nextInt(out.length);
    final letter = _letters[random.nextInt(_letters.length)];
    final end = min(out.length, at + 1 + random.nextInt(12));
    out = switch (random.nextInt(5)) {
      0 => out.substring(0, at) + out.substring(at + 1),
      1 => out.substring(0, at) + letter + out.substring(at + 1),
      2 => out.substring(0, at) + letter + out.substring(at),
      3 => out.substring(0, end) + out.substring(at, end) + out.substring(end),
      _ => out.substring(0, at) + out.substring(end),
    };
  }
  return out;
}

/// Decodes, reads all of the value as text and writes it again. Returns whether it was a value.
bool _try(Asn1Schema schema, Asn1Type type, Uint8List data, DecodeOptions options) {
  final Asn1Element element;
  try {
    element = schema.decode(data, type, options: options);
  } on Asn1ParseException {
    return false;
  }
  element.toString();
  _texts(schema, element);
  for (final rules in EncodingRules.values) {
    final Uint8List written;
    try {
      written = schema.encodeElement(element, rules: rules);
    } on ArgumentError {
      // A value the type allows to read and not to write: e.g. a time that is not one.
      continue;
    } on Asn1ParseException {
      // A node kept as it was read (an open type), with a string in parts that is not valid.
      continue;
    }
    // What was written is a value of the type again. Not in CER, where a node kept as it was
    // read can be [UNIVERSAL 0] with no contents: the same bytes as the end of the contents.
    if (rules != EncodingRules.cer) {
      schema.decode(written, type);
    }
  }
  return true;
}

void main() {
  const sources = FileSources();

  test('a certificate changed at random: a value, or Asn1ParseException', () {
    final old = Asn1Schema.parse(sources.modules('Asn1Modules'));
    final schema = Asn1Schema.parse([
      for (final folder in ['Rfc5911', 'Rfc5912', 'Rfc6268'])
        ...sources.modules('Asn1Modules/$folder')
    ]);
    final certificate = sources.data('SelfSigned.cer');
    final cms = sources.data('SignedCms.der');
    final cases = [
      (old, old.getType('PKIX1Explicit88.Certificate'), certificate),
      (schema, schema.getType('PKIX1Explicit-2009.Certificate'), certificate),
      (schema, schema.getType('CryptographicMessageSyntax-2010.ContentInfo'), cms),
    ];
    final random = Random(20261213);
    var values = 0;
    final count = _count(3000);
    for (var i = 0; i < count; i++) {
      final (schema, type, data) = cases[i % cases.length];
      final changed = _changed(data, random);
      if (_try(schema, type, changed, _options[random.nextInt(_options.length)])) {
        values++;
      }
    }
    expect(values, greaterThan(count ~/ 100), reason: 'too few changes leave a value');
  });

  test('JSON and XML changed at random: a value, or Asn1ParseException', () {
    final old = Asn1Schema.parse(sources.modules('Asn1Modules'));
    final schema = Asn1Schema.parse([
      for (final folder in ['Rfc5911', 'Rfc5912', 'Rfc6268'])
        ...sources.modules('Asn1Modules/$folder')
    ]);
    final seeds = <(Asn1Schema, Asn1Type, bool, String)>[];
    for (final (schema, name, file) in [
      (old, 'PKIX1Explicit88.Certificate', 'SelfSigned.cer'),
      (schema, 'PKIX1Explicit-2009.Certificate', 'SelfSigned.cer'),
      (schema, 'CryptographicMessageSyntax-2010.ContentInfo', 'SignedCms.der'),
    ]) {
      final element = schema.decode(sources.data(file), name);
      final texts = _texts(schema, element);
      expect(texts, hasLength(4));
      for (final (json, text) in texts) {
        expect(_read(schema, element.type, json, text, DecodeOptions.none), isTrue);
        seeds.add((schema, element.type, json, text));
      }
    }
    final random = Random(1312);
    var values = 0;
    final count = _count(3000);
    for (var i = 0; i < count; i++) {
      final (schema, type, json, text) = seeds[i % seeds.length];
      final options = random.nextBool() ? DecodeOptions.none : DecodeOptions.checkConstraints;
      if (_read(schema, type, json, _changedText(text, random), options)) {
        values++;
      }
    }
    expect(values, greaterThan(count ~/ 100), reason: 'too few changes leave a value');
  });

  test('values of small types changed at random', () {
    final schema = Asn1Schema.parse(sources.modules('TestModules'));
    final random = Random(13122026);
    final types = [
      for (final module in schema.modules)
        for (final type in module.types.values) type
    ];
    const tags = [
      0x30,
      0x31,
      0x02,
      0x04,
      0x03,
      0x0c,
      0x06,
      0x05,
      0x01,
      0x0a,
      0x13,
      0x16,
      0xa0,
      0x80,
      0x81
    ];
    final count = _count(40000);
    for (var i = 0; i < count; i++) {
      final out = BytesBuilder();
      void value(int depth) {
        final tag = tags[random.nextInt(tags.length)];
        if (depth < 4 && (tag & 0x20) != 0) {
          final inner = BytesBuilder();
          final before = out.takeBytes();
          final items = random.nextInt(4);
          for (var k = 0; k < items; k++) {
            value(depth + 1);
          }
          inner.add(out.takeBytes());
          out.add(before);
          final contents = inner.toBytes();
          out.add([tag, contents.length < 128 ? contents.length : 0x7f]);
          out.add(contents);
        } else {
          final length = random.nextInt(4);
          out.add([tag, length]);
          for (var k = 0; k < length; k++) {
            out.addByte(random.nextInt(4) == 0 ? random.nextInt(256) : random.nextInt(3));
          }
        }
      }

      value(0);
      _try(schema, types[random.nextInt(types.length)], out.toBytes(),
          _options[random.nextInt(_options.length)]);
    }
  });

  test('modules changed at random: a schema, or Asn1SchemaException', () {
    final texts = [...sources.modules('TestModules'), ...sources.modules('Asn1Modules').take(6)];
    const words = [
      '::=',
      '{',
      '}',
      '(',
      ')',
      '[',
      ']',
      ',',
      '...',
      '|',
      '^',
      '@',
      '.',
      '&',
      ':',
      ';',
      '"',
      "'",
      ' SEQUENCE ',
      ' SET ',
      ' OF ',
      ' CHOICE ',
      ' OPTIONAL ',
      ' DEFAULT ',
      ' CLASS ',
      ' WITH SYNTAX ',
      ' END ',
      ' BEGIN ',
      ' IMPORTS ',
      ' FROM ',
      ' SIZE ',
      ' CONTAINING ',
      ' COMPONENTS OF ',
      ' INTEGER ',
      ' MIN',
      ' MAX',
      '--',
      '/*',
      '*/',
      '0',
      '-1',
      '\n',
    ];
    final random = Random(1312);
    final count = _count(1500);
    for (var i = 0; i < count; i++) {
      var text = texts[i % texts.length];
      final changes = 1 + random.nextInt(3);
      for (var k = 0; k < changes; k++) {
        final at = random.nextInt(text.length);
        final end = min(text.length, at + random.nextInt(12));
        text = switch (random.nextInt(3)) {
          0 => text.substring(0, at) + text.substring(end),
          1 => text.substring(0, at) + words[random.nextInt(words.length)] + text.substring(at),
          _ => text.substring(0, at) + words[random.nextInt(words.length)] + text.substring(end),
        };
      }
      try {
        final schema = Asn1Schema.parse([text]);
        for (final module in schema.modules) {
          for (final type in module.types.values) {
            type.toString();
          }
        }
      } on Asn1SchemaException {
        // Not a module.
      }
    }
  });
}
