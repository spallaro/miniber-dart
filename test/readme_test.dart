// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

// The programs the README shows are run, and print what their comments say.

import 'dart:io';

import 'package:miniber/miniber.dart';
import 'package:test/test.dart';

import 'support/check.dart';

final Uri _root = Directory.current.uri;

void main() {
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
    expect(result.exitCode, 0, reason: '${result.stderr}');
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

  test('the program with a schema runs, and prints what it says', () {
    final readme = File.fromUri(_root.resolve('README.md')).readAsStringSync();
    final start = readme.indexOf('```dart\n', readme.indexOf('## ASN.1 modules'));
    check(start >= 0, 'No Dart program about the modules in the README.');
    final code = readme.substring(start + 8, readme.indexOf('\n```', start));
    final folder = Directory.fromUri(_root.resolve('.dart_tool/readme_test/'))
      ..createSync(recursive: true);
    final file = File.fromUri(folder.uri.resolve('schema.dart'))..writeAsStringSync(code);
    final result = Process.runSync(Platform.resolvedExecutable, [file.path],
        workingDirectory: Directory.fromUri(_root).path);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    final lines = (result.stdout as String).replaceAll('\r\n', '\n').trim().split('\n');
    expect(lines, [
      '36',
      '1042',
      'false',
      'shipped',
      'Ada',
      'A-1 x 2',
      'B-7 x 1',
      'Item.code: the size 13 is not allowed by the constraint (SIZE (1..8)).',
    ]);
    // What the comments of the program say is what it prints.
    for (final line in lines.take(5)) {
      check(code.contains('// $line'), line);
    }
    check(code.contains('// ${lines.last}'), lines.last);
  });

  test('the program with JSON and XML runs, and prints what it says', () {
    final readme = File.fromUri(_root.resolve('README.md')).readAsStringSync();
    final start = readme.indexOf('```dart\n', readme.indexOf('## JSON and XML'));
    check(start >= 0, 'No Dart program about JSON and XML in the README.');
    final code = readme.substring(start + 8, readme.indexOf('\n```', start));
    final folder = Directory.fromUri(_root.resolve('.dart_tool/readme_test/'))
      ..createSync(recursive: true);
    final file = File.fromUri(folder.uri.resolve('text.dart'))..writeAsStringSync(code);
    final result = Process.runSync(Platform.resolvedExecutable, [file.path],
        workingDirectory: Directory.fromUri(_root).path);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    final lines = (result.stdout as String).replaceAll('\r\n', '\n').trim().split('\n');
    expect(lines, [
      '{"code":"A-1","quantity":2}',
      '<Item><code>A-1</code><quantity>2</quantity></Item>',
      'true',
      '13',
      '<Item>',
      '  <code>B-7</code>',
      '  <quantity>1</quantity>',
      '  <gift><true/></gift>',
      '</Item>',
    ]);
    // What the comments of the program say is what it prints.
    for (final line in lines.take(4)) {
      check(code.contains('// $line'), line);
    }
  });

  test('what the README lists is there', () {
    final readme = File.fromUri(_root.resolve('README.md')).readAsStringSync();
    // The options of the table are those of the library.
    for (final name in [
      'requireDer',
      'requireCer',
      'lazy',
      'noCopy',
      'noData',
      'checkConstraints'
    ]) {
      check(readme.contains('`DecodeOptions.$name`'), name);
    }
    check(DecodeOptions.requireDer != DecodeOptions.requireCer);
    expect(defaultMaxDepth, 64);
  });
}
