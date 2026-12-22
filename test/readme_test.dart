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

  test('the generated types of the README are written, and the program prints what it says', () {
    final readme = File.fromUri(_root.resolve('README.md')).readAsStringSync();
    final section = readme.indexOf('## Generated code');
    final moduleStart = readme.indexOf('```asn1\n', section);
    final start = readme.indexOf('```dart\n', section);
    check(section >= 0 && moduleStart > section && start > moduleStart, 'No generated code.');
    final module = readme.substring(moduleStart + 8, readme.indexOf('\n```', moduleStart));
    final code = readme.substring(start + 8, readme.indexOf('\n```', start));
    final folder = Directory.fromUri(_root.resolve('.dart_tool/readme_test/generated/'));
    if (folder.existsSync()) {
      folder.deleteSync(recursive: true);
    }
    Directory.fromUri(folder.uri.resolve('asn1/')).createSync(recursive: true);
    File.fromUri(folder.uri.resolve('asn1/Shop.asn')).writeAsStringSync(module);
    final root = Directory.fromUri(_root).path;
    // The command of the README, from the folder of the package.
    check(readme.contains('dart run miniber:generate asn1 --out lib/src/asn1'));
    final written = Process.runSync(Platform.resolvedExecutable,
        ['run', 'miniber:generate', '${folder.path}asn1', '--out', '${folder.path}src/asn1'],
        workingDirectory: root);
    expect(written.exitCode, 0, reason: '${written.stderr}');
    expect(
        (written.stdout as String)
            .replaceAll('\r\n', '\n')
            .trim()
            .split('\n')
            .map((path) => path.replaceAll(r'\', '/').split('/').last),
        ['schema_asn1.dart', 'shop_asn1.dart']);
    final file = File.fromUri(folder.uri.resolve('main.dart'))..writeAsStringSync(code);
    final result =
        Process.runSync(Platform.resolvedExecutable, [file.path], workingDirectory: root);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    final lines = (result.stdout as String).replaceAll('\r\n', '\n').trim().split('\n');
    expect(lines, [
      '41',
      'false',
      '1',
      'null',
      'card 1234',
      '{"number":1042,"customer":"Ada","urgent":true,"state":"shipped","pay":{"card":"1234"},'
          '"lines":[{"item":"pen","quantity":2},{"item":"ink"}]}',
      'Ada',
    ]);
    for (final line in lines) {
      check(code.contains('// $line'), line);
    }
    // The options of the table are those the command says it has.
    final help = Process.runSync(Platform.resolvedExecutable, ['run', 'miniber:generate', '--help'],
        workingDirectory: root);
    for (final option in RegExp(r'^\s+(--[a-z-]+)', multiLine: true)
        .allMatches(help.stdout as String)
        .map((m) => m.group(1)!)) {
      check(readme.contains('| `$option'), option);
    }
  }, timeout: const Timeout(Duration(minutes: 3)));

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
