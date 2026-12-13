// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

// test/data/NodeVectors.txt holds data to decode and nodes to build, each followed by what the
// .NET library makes of it: nodes, values, encodings, errors. The .NET tests check the file
// against the .NET library; here it is checked against this one, line by line. So the libraries
// are proven to behave the same on all of it.

import 'dart:convert';
import 'dart:io';

import 'support/check.dart';
import 'support/vectors.dart';

final File vectorsFile = File.fromUri(Platform.script.resolve('data/NodeVectors.txt'));

void _same(String name, Outcome Function(List<String> lines) compare) {
  test(name, () {
    final outcome = compare(linesOf(vectorsFile.readAsStringSync(encoding: latin1)));
    final difference = outcome.difference;
    if (difference != null) {
      fail(difference);
    }
    check(outcome.count > 100, 'Only ${outcome.count} cases found.');
    stdout.writeln('      ${outcome.count} cases');
  });
}

void run() {
  _same('decode: the same results as the .NET library', compareDecoding);
  _same('build: the same results as the .NET library', compareBuilding);

  test('decode: lazily, the same nodes and the same errors', () {
    final outcome = compareLazy(linesOf(vectorsFile.readAsStringSync(encoding: latin1)));
    final difference = outcome.difference;
    if (difference != null) {
      fail(difference);
    }
    expect(outcome.count, 10, 'the cases the .NET library finds another error in');
  });

  // The file is a copy of the one of the .NET library: when that one is beside this package,
  // the two are the same.
  test('the cases are those of the .NET library', () {
    final original = File.fromUri(
        Platform.script.resolve('../../MiniBer/MiniBer.UnitTests/TestData/NodeVectors.txt'));
    if (!original.existsSync()) {
      stdout.writeln('      skipped: ${original.path} is not there');
      return;
    }
    String normal(File file) => file.readAsStringSync(encoding: latin1).replaceAll('\r\n', '\n');
    check(normal(original) == normal(vectorsFile), 'test/data/NodeVectors.txt is not up to date.');
  });
}

void main() {
  run();
  finish();
}
