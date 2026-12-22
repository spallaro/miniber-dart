# MiniBer for Dart

ASN.1 parser and encoder for Dart and Flutter: BER, DER and CER (X.690) as a tree of nodes you
can walk, read, build and write.

It is the Dart version of [MiniBer](https://github.com/spallaro/MiniBer), the library for .NET
and for JavaScript and TypeScript, which is also there [for Go](https://github.com/spallaro/miniber-go).
They are checked against the same cases: they give the same nodes, the same values, the same
encodings and the same errors.

Pure Dart, no dependencies: it runs wherever Dart does, Flutter and the web included. Dart 3.5
or later.

**In development.** The nodes, the ASN.1 modules, JSON and XML, and the code generated from the
modules are here.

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

## JSON and XML

With a schema, a value is written as JSON by the JSON Encoding Rules (X.697) and as XML by the
basic XML Encoding Rules (X.693), and read back from them.

```dart
import 'package:miniber/miniber.dart';

void main() {
  final schema = Asn1Schema.parse([
    """
    Shop DEFINITIONS AUTOMATIC TAGS ::= BEGIN
      Item ::= SEQUENCE { code PrintableString, quantity INTEGER, gift BOOLEAN DEFAULT FALSE }
    END
    """
  ]);

  print(schema.toJson('Item', {'code': 'A-1', 'quantity': 2}));
  // {"code":"A-1","quantity":2}
  print(schema.toXml('Item', {'code': 'A-1', 'quantity': 2}));
  // <Item><code>A-1</code><quantity>2</quantity></Item>

  final item = schema.fromJson('{"code":"B-7","quantity":1,"gift":true}', 'Item');
  print(item.field('gift')!.boolean); // true
  print(schema.encodeElement(item).length); // 13
  print(schema.elementToXml(item, indented: true));
}
```

`toJson` and `toXml` take a type and a value, as `encode` does; `elementToJson` and
`elementToXml` take a decoded element. With `indented: true` the text is on several lines.
`fromJson` and `fromXml` give the element `decode` gives for the DER encoding of the value, so
what is read is encoded with `encodeElement`; with `DecodeOptions.checkConstraints` the
constraints of the schema are checked. A text that is not valid, or not a value of the type, is
an `Asn1ParseException`.

The texts are not trusted: the readers are the library's own, numbers have any size, nesting is
limited to 64 levels, and XML is read without DTD and without entities other than the five of
XML.

## Generated code

The `generate` command writes Dart types from ASN.1 modules: a class for each SEQUENCE and SET,
a sealed class for each CHOICE, an enum for each ENUMERATED. With this module in
`asn1/Shop.asn`:

```asn1
Shop DEFINITIONS AUTOMATIC TAGS ::= BEGIN
  Order ::= SEQUENCE {
    number    INTEGER (1..99999),
    customer  UTF8String,
    urgent    BOOLEAN DEFAULT FALSE,
    state     ENUMERATED { open(0), shipped(1) },
    pay       CHOICE { cash NULL, card UTF8String },
    lines     SEQUENCE OF Line,
    note      UTF8String OPTIONAL
  }
  Line ::= SEQUENCE { item UTF8String, quantity INTEGER (1..1000) DEFAULT 1 }
END
```

```
dart run miniber:generate asn1 --out lib/src/asn1
```

writes `schema_asn1.dart`, the library, and `shop_asn1.dart`, a part of it for the module. The
values are then Dart objects:

```dart
import 'package:miniber/miniber.dart';

import 'src/asn1/schema_asn1.dart';

void main() {
  final order = Order(
      number: 1042,
      customer: 'Ada',
      state: OrderState.shipped,
      pay: OrderPayCard('1234'),
      lines: [Line(item: 'pen', quantity: 2), Line(item: 'ink')]);

  final data = order.encode();
  print(data.length); // 41

  final back = Order.decode(data, options: DecodeOptions.requireDer);
  print(back.urgent); // false
  print(back.lines[1].quantity); // 1
  print(back.note); // null
  switch (back.pay) {
    case OrderPayCash():
      print('cash');
    case OrderPayCard(:final value):
      print('card $value'); // card 1234
  }

  back.urgent = true;
  print(back.toJsonText());
  // {"number":1042,"customer":"Ada","urgent":true,"state":"shipped","pay":{"card":"1234"},"lines":[{"item":"pen","quantity":2},{"item":"ink"}]}
  print(Order.fromXmlText(back.toXmlText()).customer); // Ada
}
```

| ASN.1 | Dart |
| --- | --- |
| SEQUENCE, SET | a class, with a named parameter for each component: `required`, or nullable when it is OPTIONAL |
| a component with a DEFAULT | the parameter has the default when it is a BOOLEAN, an INTEGER that is an `int` or an ENUMERATED; otherwise it is nullable, and `null` stands for the default |
| CHOICE | a `sealed class`, with a class for each alternative: `OrderPayCash()`, `OrderPayCard(value)` |
| ENUMERATED | an `enum`; one that later versions can add to (`...`) has the item `unknown` too |
| SEQUENCE OF, SET OF | `List<T>` |
| INTEGER | `BigInt`; `int` when a range says that its values are exact everywhere (within ±(2^53 − 1)), or always with `--int` |
| BIT STRING | `BitString`, with a constant for each named bit |
| OCTET STRING | `Uint8List` |
| character strings, OBJECT IDENTIFIER, DATE, TIME-OF-DAY... | `String` |
| REAL, BOOLEAN | `double`, `bool` |
| UTCTime, GeneralizedTime | `DateTime` |
| NULL | nothing when it must be there, a `bool` when it is OPTIONAL |
| ANY, open types | `Node`; where the schema finds the type, one more field (`valueDecoded`) has the value decoded with it |

Each class has `decode`, `encode`, `fromJsonText`, `toJsonText`, `fromXmlText` and `toXmlText`,
and a `codec` (`Order.codec`) with the same and more: `decodeNode`, `toNode`, the limits of
`decode`. A type that is not a class (`Ids ::= SEQUENCE OF OBJECT IDENTIFIER`) is a `typedef` with
a codec beside it, `idsCodec`. Values of the modules are constants. The fields can be changed:
decode, change, encode again. A SEQUENCE, SET or CHOICE that later versions can add to keeps what
it doesn't know (`unknownExtensions`, the alternative `...Unknown`) and encodes it again; the
`unknown` item of an ENUMERATED doesn't keep its number, and can't be encoded.

The code has in itself what turns the objects into the values of the schema: no reflection, no
build step other than the command, nothing but this package to depend on. So it runs on Flutter
and on the web too. The command takes files and folders (a folder stands for its `.asn` files)
and these options:

| Option | |
| --- | --- |
| `--out <folder>` | where the files are written; required |
| `--library <name>` | the name of the file of the library; `schema_asn1.dart` when not given |
| `--import <uri>` | what the code imports the library from; `package:miniber/miniber.dart` when not given |
| `--int` | every INTEGER is an `int` |
| `--no-format` | the files are not formatted with `dart format` |

`generateDart(texts)` gives the same files from a program, not formatted.

The classes don't define `==` or `toString`. On the web a `DateTime` stops at the millisecond.

## Tests

```
dart test
```

## License

MIT. See [LICENSE](LICENSE).
