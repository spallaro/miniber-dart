// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

// test/data/NodeVectors.txt holds data to decode and nodes to build, each followed by what the
// .NET library makes of it: nodes, values, encodings, errors. The .NET tests check the file
// against the .NET library; here it is checked against this one, line by line. So the libraries
// are proven to behave the same on all of it.

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'support/check.dart';
import 'support/vectors.dart';

final File vectorsFile = File('test/data/NodeVectors.txt');

void _same(String name, Outcome Function(List<String> lines) compare, [int atLeast = 100]) {
  test(name, () {
    final outcome = compare(linesOf(vectorsFile.readAsStringSync(encoding: latin1)));
    final difference = outcome.difference;
    if (difference != null) {
      fail(difference);
    }
    check(outcome.count > atLeast, 'Only ${outcome.count} cases found.');
    printOnFailure('${outcome.count} cases');
  });
}

void main() {
  _same('decode: the same results as the .NET library', compareDecoding);
  _same('build: the same results as the .NET library', compareBuilding);
  _same('headers alone, with the strict rules: the same results as the .NET library',
      compareHeaders, 40);
  _same('contents read as nodes, with limits: the same results as the .NET library',
      compareContents, 5);

  test('decode: lazily, the same nodes and the same errors', () {
    final outcome = compareLazy(linesOf(vectorsFile.readAsStringSync(encoding: latin1)));
    final difference = outcome.difference;
    if (difference != null) {
      fail(difference);
    }
    expect(outcome.count, 10, reason: 'the cases the .NET library finds another error in');
  });

  // The file is a copy of the one of the .NET library: when that one is beside this package,
  // the two are the same.
  test('the cases are those of the .NET library', () {
    final original = File('../MiniBer/MiniBer.UnitTests/TestData/NodeVectors.txt');
    if (!original.existsSync()) {
      markTestSkipped('${original.path} is not there');
      return;
    }
    String normal(File file) => file.readAsStringSync(encoding: latin1).replaceAll('\r\n', '\n');
    check(normal(original) == normal(vectorsFile), 'test/data/NodeVectors.txt is not up to date.');
  });
}
