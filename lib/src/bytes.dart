// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

// What the libraries of the package share and its users don't see.

import 'dart:typed_data';

const int int32Max = 0x7fffffff;

final Uint8List _empty = Uint8List(0);

/// An array of no bytes, the same for everybody: nothing can be written in it.
Uint8List noBytes() => _empty;

/// Bytes as `0A 0B 0C`.
String hexOf(Uint8List? bytes) {
  if (bytes == null) {
    return 'NULL';
  }
  final text = StringBuffer();
  for (var i = 0; i < bytes.length; i++) {
    if (i > 0) {
      text.write(' ');
    }
    text.write(hex2(bytes[i]));
  }
  return text.toString();
}

/// A number in hexadecimal, of two digits at least.
String hex2(int value) => value.toRadixString(16).toUpperCase().padLeft(2, '0');

/// A text for an error message: between quotes, of printable ASCII, and not too long.
String forMessage(String text) {
  const max = 40;
  final ret = StringBuffer('"');
  for (var i = 0; i < text.length && i < max; i++) {
    final c = text.codeUnitAt(i);
    ret.write(c >= 0x20 && c <= 0x7e && c != 0x22 ? text[i] : '?');
  }
  ret.write('"');
  if (text.length > max) {
    ret.write('... (${text.length} characters)');
  }
  return ret.toString();
}

/// A text that came from outside, as an error message holds it: its first 64 characters, then
/// "..." if there are more (63, when the 64th is the first half of a pair). A message is never
/// as long as the data that caused it.
String shortened(String text, [int max = 64]) {
  if (text.length <= max) {
    return text;
  }
  final last = text.codeUnitAt(max - 1);
  return '${text.substring(0, last >= 0xd800 && last <= 0xdbff ? max - 1 : max)}...';
}

bool sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) {
    return false;
  }
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}

/// Bytes written one after the other, in an array that grows.
final class ByteWriter {
  ByteWriter([int capacity = 64]) : _buffer = Uint8List(capacity < 16 ? 16 : capacity);

  Uint8List _buffer;
  int _count = 0;

  int get length => _count;

  /// The byte written at the given position.
  int at(int position) => _buffer[position];

  void _reserve(int more) {
    final needed = _count + more;
    if (needed <= _buffer.length) {
      return;
    }
    var capacity = _buffer.length * 2;
    while (capacity < needed) {
      capacity *= 2;
    }
    final grown = Uint8List(capacity);
    grown.setRange(0, _count, _buffer);
    _buffer = grown;
  }

  void push(int value) {
    _reserve(1);
    _buffer[_count++] = value;
  }

  void pushBytes(List<int> bytes) {
    _reserve(bytes.length);
    _buffer.setRange(_count, _count + bytes.length, bytes);
    _count += bytes.length;
  }

  void insert(int position, Uint8List bytes) {
    _reserve(bytes.length);
    _buffer.setRange(position + bytes.length, _count + bytes.length, _buffer, position);
    _buffer.setRange(position, position + bytes.length, bytes);
    _count += bytes.length;
  }

  void insertWriter(int position, ByteWriter other) {
    insert(position, Uint8List.sublistView(other._buffer, 0, other._count));
  }

  Uint8List copyFrom(int position) => _buffer.sublist(position, _count);

  void truncate(int position) {
    _count = position;
  }

  Uint8List toBytes() => _buffer.sublist(0, _count);
}
