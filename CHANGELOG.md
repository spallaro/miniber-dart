# Changelog

## 4.5.0

The first release.

- Nodes: BER, DER and CER (X.690) decoded to a tree to walk and read, built and encoded;
  `DecodeOptions.lazy`, limits on depth and on the number of nodes.
- ASN.1 modules (X.680 to X.683): `Asn1Schema` decodes data to values with the names of the
  modules and encodes values from maps and lists, with constraints, open types and
  parameterized types.
- JSON (X.697) and XML (X.693): values written and read back.
- Generated code: `dart run miniber:generate` writes Dart classes from the modules.
