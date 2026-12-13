// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

// The program the README shows is run, and prints what its comments say.

import 'dart:io';

import 'package:miniber/miniber.dart';

import 'support/check.dart';

final Uri _root = Platform.script.resolve('../');

void run() {
  test('the program of the README runs, and prints what it says', () {
    final readme = File.fromUri(_root.resolve('README.md')).readAsStringSync();
    final start = readme.indexOf('```dart\n');
    check(start >= 0, 'No Dart program in the README.');
    final code = readme.substring(start + 8, readme.indexOf('\n```', start));
    final folder = Directory.fromUri(_root.resolve('.dart_tool/readme_test/'))
      ..createSync(recursive: true);
    final file = File.fromUri(folder.uri.resolve('example.dart'))..writeAsStringSync(code);
    final result = Process.runSync(Platform.resolvedExecutable, [file.path],
        workingDirectory: Directory.fromUri(_root).path);
    expect(result.exitCode, 0, '${result.stderr}');
    final lines = (result.stdout as String).replaceAll('\r\n', '\n').trim().split('\n');
    expect(lines, [
      '5',
      'hi',
      '0 [UNIVERSAL 16] 9',
      '2 [UNIVERSAL 2] 1',
      '5 [0] 4',
      '7 [UNIVERSAL 12] 2',
      '11',
    ]);
  });

  test('what the README lists is there', () {
    final readme = File.fromUri(_root.resolve('README.md')).readAsStringSync();
    // The options of the table are those of the library.
    for (final name in ['requireDer', 'requireCer', 'lazy', 'noCopy', 'noData']) {
      check(readme.contains('`DecodeOptions.$name`'), name);
    }
    check(DecodeOptions.requireDer != DecodeOptions.requireCer);
    expect(defaultMaxDepth, 64);
  });
}

void main() {
  run();
  finish();
}
