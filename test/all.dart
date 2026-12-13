// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

// All the tests: dart run test/all.dart

import 'api_test.dart' as api;
import 'lazy_test.dart' as lazy;
import 'random_test.dart' as random;
import 'readme_test.dart' as readme;
import 'support/check.dart';
import 'vectors_test.dart' as vectors;

void main() {
  api.run();
  lazy.run();
  vectors.run();
  readme.run();
  random.run();
  finish();
}
