// A quick look at the library: data decoded to nodes, read, and built again.

import 'dart:typed_data';

import 'package:miniber/miniber.dart';

void main() {
  // SEQUENCE { INTEGER 5, [0] { UTF8String "hi" } }
  final data =
      Uint8List.fromList([0x30, 0x09, 0x02, 0x01, 0x05, 0xA0, 0x04, 0x0C, 0x02, 0x68, 0x69]);

  final nodes = decode(data, options: DecodeOptions.requireDer);
  print(nodes.searchPath([0, 0])!.readInt()); // 5
  print(nodes.searchPath([0, 1, 0])!.readString()); // hi

  for (final node in nodes.descendants()) {
    print('${node.offset} ${node.tag} ${node.length}');
  }

  // The same data, built.
  final built = Node.sequence([
    Node.integer(5),
    Node.utf8String('hi').explicit(Tag.context(0)),
  ]);
  print(built.encode().length); // 11
}
