// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

// Builds identifier and length octets (X.690 8.1.2 and 8.1.3).

import 'dart:typed_data';

import 'bytes.dart';
import 'types.dart';

Uint8List identifierOctets(Classes tagClass, int tagNumber, bool constructed) {
  final first = (tagClass.value << 6) | (constructed ? 0x20 : 0);
  if (tagNumber < 0x1f) {
    return Uint8List(1)..[0] = first | tagNumber;
  }
  // 8.1.2.4: 0x1F, then the number in base 128, bit 8 set on all but the last octet.
  var groups = 1;
  for (var n = tagNumber ~/ 128; n > 0; n = n ~/ 128) {
    groups++;
  }
  final ret = Uint8List(1 + groups);
  ret[0] = first | 0x1f;
  var rest = tagNumber;
  for (var i = groups; i >= 1; i--) {
    ret[i] = (rest % 128) | (i == groups ? 0 : 0x80);
    rest = rest ~/ 128;
  }
  return ret;
}

Uint8List lengthOctets(int length) {
  if (length < 0) {
    throw RangeError.value(length, 'length', "length can't be negative.");
  }
  if (length < 0x80) {
    return Uint8List(1)..[0] = length;
  }
  var count = 0;
  for (var n = length; n > 0; n = n ~/ 256) {
    count++;
  }
  final ret = Uint8List(1 + count);
  ret[0] = 0x80 | count;
  var rest = length;
  for (var i = count; i >= 1; i--) {
    ret[i] = rest % 256;
    rest = rest ~/ 256;
  }
  return ret;
}

/// The length that length octets give, or -1 when they are not of the definite form.
int definiteLengthValue(Uint8List? octets) {
  if (octets == null || octets.isEmpty) {
    return -1;
  }
  final first = octets[0];
  if (first < 0x80) {
    return octets.length == 1 ? first : -1;
  }
  if (first == 0x80 || first == 0xff || octets.length != 1 + (first & 0x7f)) {
    return -1;
  }
  var value = 0;
  for (var i = 1; i < octets.length; i++) {
    value = value * 256 + octets[i];
    if (value > int32Max) {
      return -1;
    }
  }
  return value;
}

/// Whether identifier octets are those of a tag, in a form or another.
bool identifierMatches(Uint8List? octets, Classes tagClass, int tagNumber, bool constructed) {
  if (octets == null || octets.isEmpty) {
    return false;
  }
  final first = octets[0];
  if ((first >> 6) != tagClass.value || ((first & 0x20) != 0) != constructed) {
    return false;
  }
  if ((first & 0x1f) != 0x1f) {
    return octets.length == 1 && (first & 0x1f) == tagNumber;
  }
  var number = 0;
  for (var i = 1; i < octets.length; i++) {
    final b = octets[i];
    number = number * 128 + (b & 0x7f);
    if (number > int32Max) {
      return false;
    }
    final last = (b & 0x80) == 0;
    if (last != (i == octets.length - 1)) {
      return false;
    }
  }
  return octets.length > 1 && number == tagNumber;
}
