// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

import 'dart:typed_data';

/// The value of a BIT STRING: bytes, and how many bits of the last one are not part of it.
final class BitString {
  /// Bits held in [bytes], the last [unusedBits] of which (0 to 7) are not part of the string.
  BitString(this.bytes, [this.unusedBits = 0]) {
    if (unusedBits < 0 || unusedBits > 7 || (bytes.isEmpty && unusedBits != 0)) {
      throw RangeError.value(
          unusedBits, 'unusedBits', 'unusedBits must be 0 to 7, and 0 for no bytes.');
    }
  }

  final Uint8List bytes;
  final int unusedBits;

  /// The number of bits.
  int get length => bytes.length * 8 - unusedBits;

  /// The bit at [index], the first being the most significant of the first byte.
  bool operator [](int index) {
    if (index < 0 || index >= length) {
      throw RangeError.index(index, this, 'index', 'index is not a bit of the string.', length);
    }
    return (bytes[index >> 3] & (0x80 >> (index & 7))) != 0;
  }

  @override
  bool operator ==(Object other) {
    if (other is! BitString ||
        other.unusedBits != unusedBits ||
        other.bytes.length != bytes.length) {
      return false;
    }
    for (var i = 0; i < bytes.length; i++) {
      if (bytes[i] != other.bytes[i]) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(unusedBits, Object.hashAll(bytes));

  /// The bits as zeros and ones.
  @override
  String toString() {
    final text = StringBuffer();
    final count = length;
    for (var i = 0; i < count; i++) {
      text.write((bytes[i >> 3] & (0x80 >> (i & 7))) != 0 ? '1' : '0');
    }
    return text.toString();
  }
}
