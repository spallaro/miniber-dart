// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

// test/data/SchemaVectors.txt holds ASN.1 modules to read and data to decode with them, each
// followed by what the .NET library makes of it: types, values, classes, objects, decoded
// values, encodings, errors. Here the same is made of them with this library and compared, line
// by line: the libraries are proven to behave the same.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';

import 'support/check.dart';
import 'support/schema_vectors.dart';

final File schemaVectorsFile = File('test/data/SchemaVectors.txt');

List<String> schemaLines(File file) {
  var text = file.readAsStringSync(encoding: utf8).replaceAll('\r\n', '\n');
  while (text.endsWith('\n')) {
    text = text.substring(0, text.length - 1);
  }
  return text.split('\n');
}

/// The modules and the data of the cases, in test/data.
final class FileSources implements VectorSources {
  const FileSources();

  @override
  List<String> modules(String name) {
    final path = 'test/data/$name';
    if (FileSystemEntity.isDirectorySync(path)) {
      final files = [
        for (final f in Directory(path).listSync())
          if (f is File && f.path.endsWith('.asn')) f
      ]..sort((a, b) => a.uri.pathSegments.last.compareTo(b.uri.pathSegments.last));
      return [for (final f in files) f.readAsStringSync(encoding: utf8)];
    }
    return [File(path).readAsStringSync(encoding: utf8)];
  }

  @override
  Uint8List data(String name) => File('test/data/$name').readAsBytesSync();
}

void main() {
  test('the schema vectors are what the library gives', () {
    final result = runSchemaVectors(schemaLines(schemaVectorsFile), const FileSources());
    final expected = result.expected;
    final actual = result.actual;
    var lastCase = '';
    for (var i = 0; i < expected.length && i < actual.length; i++) {
      if (expected[i].startsWith('> ')) {
        lastCase = expected[i];
      }
      if (expected[i] != actual[i]) {
        fail('Line ${i + 1} of the lines compared, case "$lastCase".\n'
            '  expected: ${expected[i]}\n'
            '  actual:   ${actual[i]}');
      }
    }
    expect(actual.length, expected.length);
    check(result.cases > 100, 'Only ${result.cases} cases found.');
  });

  // The files are copies of the ones of the .NET library: when that one is beside this package,
  // they are the same.
  test('the schema cases are those of the .NET library', () {
    final original = File('../MiniBer/MiniBer.UnitTests/TestData/SchemaVectors.txt');
    if (!original.existsSync()) {
      markTestSkipped('${original.path} is not there');
      return;
    }
    String normal(File file) => file.readAsStringSync(encoding: latin1).replaceAll('\r\n', '\n');
    check(normal(original) == normal(schemaVectorsFile),
        'test/data/SchemaVectors.txt is not up to date.');
  });
}
