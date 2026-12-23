# Changelog

## Unreleased

- `encode` with CER, or with BER for a node that keeps its indefinite length, throws
  `Asn1ParseException` for an inner node `[UNIVERSAL 0]` without contents. Its octets, `00 00`,
  are those that end an indefinite length: the data written before was read back without that
  node.
- `Asn1Schema.parse` throws `Asn1SchemaException` for types and values that have no end: a
  `COMPONENTS OF` that refers back to its own type through a type written inside another, a
  `DEFAULT` that holds its own component, `INSTANCE OF` or `COMPONENTS OF` nested more than 100
  levels. Before, the modules were read without end, or decoding with them ended the program.
- With a type that is its own contents, as in `A ::= OCTET STRING (CONTAINING A)`, `fromJson` and
  `encode` given plain values read the value inside the value for 16 levels, as decoding does,
  and then take the octets.
- `generateDart` throws `Asn1SchemaException` for a type that is a list of itself, as in
  `T ::= SEQUENCE OF T`, which has no Dart type.
- An INTEGER of many octets is read and written in a time that grows with its length, not with
  the square of it.

## 4.5.0

The first release.

- Nodes: BER, DER and CER (X.690) decoded to a tree to walk and read, built and encoded;
  `DecodeOptions.lazy`, limits on depth and on the number of nodes.
- ASN.1 modules (X.680 to X.683): `Asn1Schema` decodes data to values with the names of the
  modules and encodes values from maps and lists, with constraints, open types and
  parameterized types.
- JSON (X.697) and XML (X.693): values written and read back.
- Generated code: `dart run miniber:generate` writes Dart classes from the modules.
