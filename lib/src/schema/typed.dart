// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

part of '../schema.dart';

/// Decodes and encodes the values of one type of a schema as values of a Dart type: the one the
/// generated code has for it. Dart has no reflection where Flutter and the web run, so the two
/// functions that turn an element into the Dart value and the Dart value into what
/// [Asn1Schema.encode] takes are given: the generated code writes them.
final class Asn1Codec<T> {
  /// A codec of the type [typeName] ("Module.Type") of the schema [schema] gives, which is asked
  /// for when it is first needed.
  Asn1Codec(Asn1Schema Function() schema, this.typeName, this.fromElement, this.toValue)
      : _schemaOf = schema;

  final Asn1Schema Function() _schemaOf;

  /// The name of the type in the schema: "Module.Type".
  final String typeName;

  /// The Dart value of a decoded element of the type.
  final T Function(Asn1Element element) fromElement;

  /// The value [Asn1Schema.encode] takes for a Dart value.
  final Object? Function(T value) toValue;

  /// The schema the type is of.
  late final Asn1Schema schema = _schemaOf();

  /// The type in the schema.
  late final Asn1Type type = schema.getType(typeName);

  /// Decodes a value of the type: see [Asn1Schema.decode].
  T decode(
    Uint8List data, {
    DecodeOptions options = DecodeOptions.none,
    int maxDepth = defaultMaxDepth,
    int maxNodes = noNodeLimit,
  }) =>
      fromElement(
          schema.decode(data, type, options: options, maxDepth: maxDepth, maxNodes: maxNodes));

  /// The value a node holds: see [Asn1Schema.decodeNode].
  T decodeNode(Node node, {DecodeOptions options = DecodeOptions.none}) =>
      fromElement(schema.decodeNode(node, type, options: options));

  /// Encodes a value: see [Asn1Schema.encode].
  Uint8List encode(
    T value, {
    EncodingRules rules = EncodingRules.der,
    bool checkConstraints = false,
  }) =>
      schema.encode(type, toValue(value), rules: rules, checkConstraints: checkConstraints);

  /// The node of a value, to be encoded later or nested.
  Node toNode(T value) => schema.toNode(type, toValue(value));

  /// The value as JSON, by the JSON Encoding Rules (X.697).
  String toJsonText(T value, {bool indented = false}) =>
      schema.toJson(type, toValue(value), indented: indented);

  /// The value read from its JSON (X.697).
  T fromJsonText(String json, {DecodeOptions options = DecodeOptions.none}) =>
      fromElement(schema.fromJson(json, type, options: options));

  /// The value as XML, by the basic XML Encoding Rules (X.693).
  String toXmlText(T value, {bool indented = false}) =>
      schema.toXml(type, toValue(value), indented: indented);

  /// The value read from its XML (X.693).
  T fromXmlText(String xml, {DecodeOptions options = DecodeOptions.none}) =>
      fromElement(schema.fromXml(xml, type, options: options));

  /// The text of an OCTET STRING that a module of 1988 tags as a string type. For the generated
  /// code.
  static String octetText(Asn1Element element, UniversalTypes stringType) =>
      Node.primitive(Tag.universal(stringType), element.bytes).readString(stringType);

  /// The octets of a text, for an OCTET STRING that a module of 1988 tags as a string type. For
  /// the generated code.
  static Uint8List octetsOfText(String text, UniversalTypes stringType) =>
      Node.string(stringType, text).readOctetString();

  /// The component of a name, if it is in the data: null if it is absent, also when it has a
  /// DEFAULT. For the generated code.
  static Asn1Element? present(Asn1Element element, String name) {
    final field = element.field(name);
    return field == null || field.isDefault ? null : field;
  }

  /// The node of a value the schema has no type for: of an ANY, of an open type, of an
  /// alternative of a later version. For the generated code.
  static Node nodeOf(Asn1Element element) {
    final value = element.value;
    if (value is Node) {
      return value;
    }
    final chosen = element.chosen?.value;
    return chosen is Node ? chosen : element.node!;
  }

  /// The elements a list has decoded for its items, with the type found for each; null where
  /// none was found. For the generated code.
  static List<Asn1Element?> decodedItems(Asn1Element element) =>
      [for (final item in element.items) item.definedValue];
}
