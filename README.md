# MiniBer for Dart

ASN.1 parser and encoder for Dart and Flutter: BER, DER and CER (X.690) as a tree of nodes you
can walk, read, build and write.

It is the Dart version of [MiniBer](https://github.com/spallaro/MiniBer), the library for .NET
and for JavaScript and TypeScript, which is also there [for Go](https://github.com/spallaro/miniber-go).
They are checked against the same cases: they give the same nodes, the same values, the same
encodings and the same errors.

Pure Dart, no dependencies: it runs wherever Dart does, Flutter and the web included. Dart 3.5
or later.

**In development.** The nodes and the ASN.1 modules are here. Not here yet: JSON and XML,
generated code.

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
| `DecodeOptions.checkConstraints` | With a schema: the constraints of the types are checked. |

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

## ASN.1 modules

`Asn1Schema.parse` reads ASN.1 modules (X.680 to X.683: types, values, constraints, information
object classes, objects and object sets, parameterized types). With a schema, data is decoded to
values that have the names of the module, and values are encoded from maps and lists.

```dart
import 'package:miniber/miniber.dart';

void main() {
  final schema = Asn1Schema.parse([
    """
    Shop DEFINITIONS AUTOMATIC TAGS ::= BEGIN
      Order ::= SEQUENCE {
        number   INTEGER (1..99999),
        customer UTF8String,
        urgent   BOOLEAN DEFAULT FALSE,
        state    ENUMERATED { open(0), shipped(1) },
        items    SEQUENCE OF Item
      }
      Item ::= SEQUENCE { code PrintableString (SIZE (1..8)), quantity INTEGER (1..MAX) }
    END
    """
  ]);

  final data = schema.encode('Order', {
    'number': 1042,
    'customer': 'Ada',
    'state': 'shipped',
    'items': [
      {'code': 'A-1', 'quantity': 2},
      {'code': 'B-7', 'quantity': 1},
    ],
  });
  print(data.length); // 36

  final order = schema.decode(data, 'Order',
      options: DecodeOptions.requireDer | DecodeOptions.checkConstraints);
  print(order.field('number')!.number); // 1042
  print(order.field('urgent')!.boolean); // false
  print(order.field('state')!.namedValue); // shipped
  print(order.get('customer')!.text); // Ada
  for (final item in order.field('items')!.items) {
    print('${item.field('code')!.text} x ${item.field('quantity')!.integer}');
  }

  try {
    schema.encode('Item', {'code': 'TOO-LONG-CODE', 'quantity': 1}, checkConstraints: true);
  } on ArgumentError catch (error) {
    print(error.message); // Item.code: the size 13 is not allowed by the constraint (SIZE (1..8)).
  }
}
```

`schema.decode` gives an `Asn1Element`: `field(name)` and `get('a.b')` give its components,
`items` the values of a SEQUENCE OF or SET OF, `choice` and `chosen` the alternative of a CHOICE.
The value is read with `boolean`, `integer`, `number`, `text`, `bytes`, `bits`, `namedBits`,
`namedValue`, `objectIdentifier`, `real`, `time`; `toString()` writes it in ASN.1 value notation.
A component left out that has a DEFAULT is there with its value, and `isDefault` says so.

`schema.encode` takes: `bool`; `int`, `BigInt` or the name of a named number; `String`;
`Uint8List`; `BitString` or the names of the bits; `DateTime` or `Asn1Time`; a `Map` of names and
values for SEQUENCE and SET; a list for SEQUENCE OF and SET OF; `Asn1Choice`, or a map with one
entry, for CHOICE; `double` for REAL; a `Node` or encoded bytes for ANY and open types; and
decoded elements, at any level. A value that is not of the type is an `ArgumentError`.

Open types are decoded and encoded with the type their object set gives for the value of the
identifying component (`definedValue`), and so are the contents of
`OCTET STRING (CONTAINING Type)`. For `ANY DEFINED BY`, `decode` takes the types in `definedBy`.

`schema.modules`, `getType`, `getValue`, `getClass`, `getObject` and `getObjectSet` give what the
modules define; `schema.diagnostics` what was skipped as not supported.

## Tests

```
dart test
```

## License

MIT. See [LICENSE](LICENSE).
