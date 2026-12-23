// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

// Checks the library as it runs on the web: the cases of test/data/NodeVectors.txt and of
// test/data/SchemaVectors.txt, with the modules and the data they use, are put in a program, the
// program is compiled to JavaScript and run with Node.js. The types generated in test/generated
// are used there too, and must give what they give here.
//
//   dart run tool/web_check.dart
//
// It needs the node command; without it, it says so and checks nothing.

import 'dart:convert';
import 'dart:io';

import '../test/support/generated_check.dart';

void main() {
  final root = Platform.script.resolve('../');
  final folder = Directory.fromUri(root.resolve('.dart_tool/web_check/'))
    ..createSync(recursive: true);
  final vectors =
      File.fromUri(root.resolve('test/data/NodeVectors.txt')).readAsStringSync(encoding: latin1);
  final schemaVectors =
      File.fromUri(root.resolve('test/data/SchemaVectors.txt')).readAsStringSync(encoding: utf8);
  // The modules as text and the data in base 64, by their path in test/data.
  final data = Directory.fromUri(root.resolve('test/data/'));
  final modules = <String, String>{};
  final binaries = <String, String>{};
  for (final file in data.listSync(recursive: true).whereType<File>()) {
    final name = file.path.substring(data.path.length).replaceAll(r'\', '/');
    if (name.endsWith('.asn')) {
      modules[name] = file.readAsStringSync(encoding: utf8);
    } else if (name.endsWith('.cer') || name.endsWith('.der')) {
      binaries[name] = base64Encode(file.readAsBytesSync());
    }
  }
  String literal(Object value) => jsonEncode(value).replaceAll(r'$', r'\$');
  final program = File.fromUri(folder.uri.resolve('main.dart'));
  program.writeAsStringSync('''
import 'dart:convert';
import 'dart:typed_data';

import '../../test/support/generated_check.dart';
import '../../test/support/schema_vectors.dart';
import '../../test/support/vectors.dart';

const String vectors = ${literal(vectors)};
const String schemaVectors = ${literal(schemaVectors)};
const Map<String, String> moduleTexts = ${literal(modules)};
const Map<String, String> binaries = ${literal(binaries)};
const String generatedExpected = ${literal(generatedCheck())};

final class Embedded implements VectorSources {
  @override
  List<String> modules(String name) {
    final inside = [
      for (final path in moduleTexts.keys)
        if (path.startsWith('\$name/') && !path.substring(name.length + 1).contains('/')) path
    ]..sort();
    return inside.isEmpty ? [moduleTexts[name]!] : [for (final path in inside) moduleTexts[path]!];
  }

  @override
  Uint8List data(String name) => base64Decode(binaries[name]!);
}

void main() {
  final lines = linesOf(vectors);
  final decoding = compareDecoding(lines);
  final building = compareBuilding(lines);
  final lazy = compareLazy(lines);
  final headers = compareHeaders(lines);
  final contents = compareContents(lines);
  for (final outcome in [decoding, building, lazy, headers, contents]) {
    if (outcome.difference != null) {
      print('DIFFERENT\\n\${outcome.difference}');
      return;
    }
  }
  var text = schemaVectors.replaceAll('\\r\\n', '\\n');
  while (text.endsWith('\\n')) {
    text = text.substring(0, text.length - 1);
  }
  final schema = runSchemaVectors(text.split('\\n'), Embedded());
  for (var i = 0; i < schema.expected.length || i < schema.actual.length; i++) {
    final expected = i < schema.expected.length ? schema.expected[i] : '(nothing)';
    final actual = i < schema.actual.length ? schema.actual[i] : '(nothing)';
    if (expected != actual) {
      print('DIFFERENT, line \${i + 1} of the schema cases\\n  expected: \$expected\\n  actual:   \$actual');
      return;
    }
  }
  if (generatedCheck() != generatedExpected) {
    print('DIFFERENT, the generated types\\n  expected: \$generatedExpected\\n  actual:   \${generatedCheck()}');
    return;
  }
  print('same: \${decoding.count} decoded, \${building.count} built, \${lazy.count} lazy, '
      '\${schema.cases} with a schema, the generated types');
}
''');
  final script = File.fromUri(folder.uri.resolve('main.js'));
  final compiled = Process.runSync(
      Platform.resolvedExecutable, ['compile', 'js', '-O1', '-o', script.path, program.path],
      workingDirectory: Directory.fromUri(root).path);
  if (compiled.exitCode != 0) {
    stdout.writeln('${compiled.stdout}${compiled.stderr}');
    exitCode = 1;
    return;
  }
  // What a browser gives a program and Node.js doesn't.
  final runner = File.fromUri(folder.uri.resolve('run.cjs'))
    ..writeAsStringSync('globalThis.self = globalThis;\nrequire("./main.js");\n');
  ProcessResult result;
  try {
    result = Process.runSync('node', [runner.path], runInShell: true);
  } on ProcessException {
    stdout.writeln('skipped: the node command is not there');
    return;
  }
  final output = '${result.stdout}${result.stderr}'.trim();
  stdout.writeln(output);
  if (result.exitCode != 0 || !output.startsWith('same: ')) {
    exitCode = 1;
  }
}
