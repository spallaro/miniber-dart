# MiniBer for Dart

ASN.1 parser and encoder for Dart and Flutter: BER, DER and CER (X.690) as a tree of nodes you
can walk, read, build and write, and, with the ASN.1 modules that describe the data, as values
with the names and the types the modules give, also as JSON (X.697) and as XML (X.693). Dart
classes can be generated from the modules.

It is the Dart version of [MiniBer](https://github.com/spallaro/MiniBer), the library for .NET
and for JavaScript and TypeScript, which is also there [for Go](https://github.com/spallaro/miniber-go).
They are checked against the same cases: they give the same nodes, the same values, the same
encodings and the same errors.

Pure Dart, no dependencies: it runs wherever Dart does, Flutter and the web included. Dart 3.5
or later.

```
dart pub add miniber
```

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

With an ASN.1 module:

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

## Documentation

The guide is the [wiki of MiniBer](https://github.com/spallaro/MiniBer/wiki), one for the
libraries of all the languages: every chapter has its examples in Dart, and the
[API Reference](https://github.com/spallaro/MiniBer/wiki/API-Reference) lists the members side by
side. Its page [Dart](https://github.com/spallaro/MiniBer/wiki/Dart) says how the names of C#
become those of Dart, and [Generated code](https://github.com/spallaro/MiniBer/wiki/Generated-code)
how classes are generated from the modules with `dart run miniber:generate`.

To report a security problem, see [SECURITY.md](SECURITY.md).

## License

MIT. See [LICENSE](LICENSE).
