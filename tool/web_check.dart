// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

// Checks the library as it runs on the web: the cases of test/data/NodeVectors.txt are put in a
// program, the program is compiled to JavaScript and run with Node.js.
//
//   dart run tool/web_check.dart
//
// It needs the node command; without it, it says so and checks nothing.

import 'dart:convert';
import 'dart:io';

void main() {
  final root = Platform.script.resolve('../');
  final folder = Directory.fromUri(root.resolve('.dart_tool/web_check/'))
    ..createSync(recursive: true);
  final vectors =
      File.fromUri(root.resolve('test/data/NodeVectors.txt')).readAsStringSync(encoding: latin1);
  final program = File.fromUri(folder.uri.resolve('main.dart'));
  program.writeAsStringSync('''
import '../../test/support/vectors.dart';

const String vectors = ${jsonEncode(vectors).replaceAll(r'$', r'\$')};

void main() {
  final lines = linesOf(vectors);
  final decoding = compareDecoding(lines);
  final building = compareBuilding(lines);
  final lazy = compareLazy(lines);
  for (final outcome in [decoding, building, lazy]) {
    if (outcome.difference != null) {
      print('DIFFERENT\\n\${outcome.difference}');
      return;
    }
  }
  print('same: \${decoding.count} decoded, \${building.count} built, \${lazy.count} lazy');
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
