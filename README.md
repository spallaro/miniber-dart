# MiniBer for Dart

ASN.1 parser and encoder for Dart and Flutter: BER, DER and CER (X.690) as a tree of nodes you
can walk, read, build and write.

It is the Dart version of [MiniBer](https://github.com/spallaro/MiniBer), the library for .NET
and for JavaScript and TypeScript, which is also there [for Go](https://github.com/spallaro/miniber-go).
They are checked against the same cases: they give the same nodes, the same values, the same
encodings and the same errors.

Pure Dart, no dependencies: it runs wherever Dart does, Flutter and the web included. Dart 3.5
or later.

**In development.** The nodes are here. Not here yet: ASN.1 modules and decoding with a schema,
JSON and XML, generated code.

## A quick look

```dart
import 'dart:typed_data';

import 'package:miniber/miniber.dart';

void main() {
  // SEQUENCE { INTEGER 5, [0] { UTF8String "hi" } }
  final data = Uint8List.fromList(
      [0x30, 0x09, 0x02, 0x01, 0x05, 0xA0, 0x04, 0x0C, 0x02, 0x68, 0x69]);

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
```

## Decoding

`decode` gives the nodes of the data. Its options are flags, given together with `|`:

| Option | What it asks |
|---|---|
| `DecodeOptions.requireDer` | The data must be DER. |
| `DecodeOptions.requireCer` | The data must be CER. Not with `requireDer`. |
| `DecodeOptions.lazy` | The inner nodes are read when they are asked for. |
| `DecodeOptions.noCopy` | The nodes read the data where it is: it must not change afterwards. |
| `DecodeOptions.noData` | The data holds only tags and lengths. |

`maxDepth` (64 when not given) and `maxNodes` are limits for data that is not trusted.

Data that is not valid throws `Asn1ParseException`, which is a `FormatException`; data that ends
too early throws `UnexpectedEndOfStreamException`, which is an `Asn1ParseException`. The messages
say where, as an offset in the data.

## Reading

A `Node` has its tag (`tag`, `tagClass`, `tagNumber`), its `length`, its `contents`, its `offset`
in the data and its inner `nodes`. Its value is read with the method of its type:

| Type | Method | Gives |
|---|---|---|
| BOOLEAN | `readBoolean()` | `bool` |
| INTEGER | `readInt()`, `readInt32()`, `readInteger()` | `int`, `int`, `BigInt` |
| ENUMERATED | `readEnumerated()` | `int` |
| NULL | `readNull()` | nothing |
| BIT STRING | `readBitString()` | `BitString` |
| OCTET STRING | `readOctetString()` | `Uint8List` |
| OBJECT IDENTIFIER | `readObjectIdentifier()` | `String`, as `1.2.840.113549` |
| RELATIVE-OID | `readRelativeObjectIdentifier()` | `String` |
| REAL | `readReal()` | `double` |
| Character strings | `readString()` | `String` |
| UTCTime, GeneralizedTime | `readUtcTime()`, `readGeneralizedTime()` | `Asn1Time` |

`readInt()` gives the numbers an `int` holds exactly on every platform, the web included (up to
2^53 - 1); `readInteger()` gives numbers of any size. An `Asn1Time` keeps the tenths of a
microsecond and the offset the value was written with; its `dateTime` is a `DateTime` in UTC.

`Nodes` is a list of nodes that can't be changed, with `search`, `searchNumber`,
`searchIdentifier`, `find`, `searchPath` and `descendants()`.

`tryParseSubNodes()` reads the contents of a node as nodes, when they are an encoding themselves.

## Building and encoding

Nodes are made with the constructors of `Node`: `Node.boolean`, `Node.integer`,
`Node.bigInteger`, `Node.enumerated`, `Node.asn1Null`, `Node.bitString`, `Node.octetString`,
`Node.objectIdentifier`, `Node.relativeObjectIdentifier`, `Node.real`, `Node.utf8String`,
`Node.printableString`, `Node.ia5String`, `Node.string`, `Node.utcTime`, `Node.generalizedTime`,
`Node.sequence`, `Node.set`, `Node.setOf`, `Node.primitive` and `Node.constructed`.

A node doesn't change: `implicit(tag)`, `explicit(tag)`, `withContents(bytes)` and
`withNodes(nodes)` give another node.

`node.encode()` and `encode(nodes)` write DER; with `EncodingRules.cer` they write CER, and with
`EncodingRules.ber` decoded nodes are written as they were read.

## Tests

```
dart run test/all.dart
```

## License

MIT. See [LICENSE](LICENSE).
