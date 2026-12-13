// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

// Two checks the tests use often, written with package:test.

import 'package:test/test.dart';

void check(bool condition, [String? reason]) {
  expect(condition, isTrue, reason: reason);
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
