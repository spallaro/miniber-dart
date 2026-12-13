// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

// What the tests are written with: the package has no dependencies, not even to be tested.

import 'dart:io';

int _passed = 0;
int _failed = 0;

/// A failed check.
class CheckFailure implements Exception {
  CheckFailure(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Runs a test, and says how it went.
void test(String name, void Function() body) {
  final watch = Stopwatch()..start();
  try {
    body();
    _passed++;
    stdout.writeln('ok    $name (${watch.elapsedMilliseconds} ms)');
  } catch (error, stack) {
    _failed++;
    stdout.writeln('FAIL  $name');
    stdout.writeln('      $error');
    stdout.writeln(stack.toString().split('\n').take(8).map((l) => '      $l').join('\n'));
  }
}

/// Says how the tests went, and sets the exit code.
void finish() {
  stdout.writeln('tests ${_passed + _failed}, passed $_passed, failed $_failed');
  if (_failed > 0) {
    exitCode = 1;
  }
}

Never fail(String message) => throw CheckFailure(message);

/// Checks that two values are equal: lists item by item.
void expect(Object? actual, Object? expected, [String? reason]) {
  if (!_same(actual, expected)) {
    fail(
        '${reason == null ? '' : '$reason\n'}expected: ${_show(expected)}\n  actual: ${_show(actual)}');
  }
}

void check(bool condition, [String? reason]) {
  if (!condition) {
    fail(reason ?? 'The condition is false.');
  }
}

/// Checks that the body throws a [T], whose message is [message] when one is given.
T expectThrows<T extends Object>(void Function() body, [String? message]) {
  try {
    body();
  } catch (error) {
    if (error is! T) {
      fail('expected a $T, thrown: ${error.runtimeType}: $error');
    }
    if (message != null) {
      final dynamic thrown = error;
      // ignore: avoid_dynamic_calls
      expect(thrown.message, message);
    }
    return error;
  }
  fail('expected a $T, nothing thrown');
}

bool _same(Object? a, Object? b) {
  if (a is List && b is List) {
    if (a.length != b.length) {
      return false;
    }
    for (var i = 0; i < a.length; i++) {
      if (!_same(a[i], b[i])) {
        return false;
      }
    }
    return true;
  }
  if (a is double && b is double) {
    return a == b || (a.isNaN && b.isNaN);
  }
  return a == b;
}

String _show(Object? value) {
  final text = value is String ? '"$value"' : value.toString();
  return text.length > 600 ? '${text.substring(0, 600)}...' : text;
}
