# Changelog

## Unreleased

- `Asn1Schema.parse` reads the assignment written on the same line after one that is skipped:
  in `T{X Y} ::= INTEGER U ::= BOOLEAN`, `U` was lost, with a warning about an information
  object named `INTEGER`.
- `Asn1Schema.parse` reads an object whose class has a `WITH SYNTAX` with an optional group that
  begins with a field, when the group is not there: with
  `WITH SYNTAX { [&Type] IDENTIFIED BY &id }`, the object `{ IDENTIFIED BY 4 }` was skipped with
  a warning.
- A bracket that is not closed in an assignment that is skipped gives an error that says which
  bracket and where, as in `"(" is not closed.`, not `Module M has no END.`
- `fromXml` refuses a character reference with a number too large for an integer, as
  `&#18446744073709551681;`: outside the web, the number went around and the reference was read
  as a character, here `A`.

## 4.7.1

- `fromXml` checks the XML declaration: the version, which must be `1.0`, then the encoding and
  `standalone="yes"` or `"no"` if they are there, in this order, each after white space and with
  its value in quotes. Anything else throws `Asn1ParseException`. Before, whatever came after
  `<?xml` and a space was skipped.
- `generateDart` keeps a carriage return and line feed inside a quoted string of a module:
  the value of the string has them, and the modules read by the generated code are the same.
  Before, they became a line feed alone.
- `dart run miniber:generate` writes one line and exits with 1 for a file that is not UTF-8 or
  can't be read. Before, it ended with a stack trace.

## 4.7.0

- `elementToJson`, `elementToXml`, `toJson` and `toXml` throw `Asn1ParseException` for an INTEGER
  or an ENUMERATED of more than 4096 characters, which `fromJson` and `fromXml` don't read.
  Before, the digits were written in a time that grew with the square of their number.
- `elementToXml`, and `toXml` given a decoded element, throw `Asn1ParseException`, not
  `ArgumentError`, for a string with a character that XML can't have: the character came from
  the data. `encodeElement`, and `toJson` and `toXml` given a decoded element, do the same for a
  string with a character that its type doesn't allow.
- `fromXml` throws `Asn1ParseException` for an XML declaration that is not at the start of the
  text, for a processing instruction with the name `xml` in any case, and for `]]>` in the text
  of an element. Before, they were read.
- `Asn1Schema.decode` keeps `maxDepth` and `maxNodes` for the nodes read from the contents of a
  string (`CONTAINING`): the levels go on from the string, the nodes count with the others, and
  data beyond a limit throws `Asn1ParseException` with every option. Before, the contents were
  read with the default depth and no limit of nodes.
- `Node.tryParseSubNodes` takes `maxDepth` and `maxNodes`, as `decode` does: contents beyond the
  limits are not nodes.
- `Node.readInteger` reads an INTEGER of megabytes. Before, one of some megabytes threw
  `StackOverflowError`.
- An arc of an OBJECT IDENTIFIER or RELATIVE-OID of more than 135 digits is refused before it is
  read, in `Node.objectIdentifier`, `encode`, `fromJson`, `fromXml` and in a module, where an arc
  of more than 64 octets is now an error. Before, a text of many digits was read in a time that
  grew with the square of their number.
- `fromXml` throws `Asn1ParseException` for elements nested more than 64 levels, also among
  those of a later version, which were skipped however deep, and for more than 1,000,000
  elements; `fromJson` for more than 1,000,000 values. The hexadecimal digits of a value are
  read in one pass.
- Error messages hold the first 64 characters of a name or a text given for a value, not all of
  it: `Invalid OBJECT IDENTIFIER "..."`, `is not a named number of`, `is not a named bit of`,
  `is not an alternative of`, `is not a component of`.
- DER and CER: a REAL in decimal form must be the one form of X.690 11.3.2 (`15.E-1`, `1.E+0`):
  no leading zeros, no zeros at the end of the mantissa, no `+` or space that can be left out.
  Before, other NR3 forms were taken.
- A decimal REAL is read as a number of ISO 6093 alone, of 400 characters at most, with spaces
  only before it: `readReal` throws `Asn1ParseException` for `NaN`, `Infinity` and the like.
- DER and CER check the universal types that have no reader: EXTERNAL, EMBEDDED PDV and
  CHARACTER STRING are constructed; TIME, DATE, TIME-OF-DAY, DATE-TIME and DURATION are
  primitive, visible characters and not empty; OID-IRI and RELATIVE-OID-IRI are primitive and
  UTF-8; a universal tag number that is not assigned (15, 37 and above) is an error.
- CER: the last segment of a string in segments must not be empty (X.690 9.2).
- `DecodeOptions.noData` with `requireDer` or `requireCer` checks what identifier and length
  octets say by themselves: the form of the universal types, the lengths that are fixed or
  can't be zero, end-of-contents octets out of place. Before, nothing was checked.
- DER and CER with a schema: a component equal to its DEFAULT is an error for every type (NULL,
  UTCTime, GeneralizedTime, RELATIVE-OID, an OCTET STRING written in binary digits...), and a
  time is the same time however the module writes it. `encode` leaves such a component out.
- A constraint that includes the type it is written for, as in `D ::= INTEGER (D)`, throws
  `Asn1SchemaException` when the modules are read. Constraints that include the same type many
  times test it once for a value, and the tags a CHOICE can start with are found once for each
  type: before, both took a time that doubled at every level.
- Modules have limits where reading them took a time or a memory out of proportion with their
  size, each an `Asn1SchemaException`: 10,000 components in a type with COMPONENTS OF, 16 levels
  of parameterized types used one in the other, 1,000,000 objects in all the object sets, 100
  levels of object sets that include other sets, 256 components in an OBJECT IDENTIFIER value,
  4096 digits in a number, 1,048,575 as the number of a named bit. Components without a name
  and objects of large sets are read in a time in proportion.
- The digits of a module are `0` to `9` alone: a digit of another script throws
  `Asn1SchemaException`. `fromXml` takes the number of an ENUMERATED item with the same digits.
- `generateDart` writes the text of a module that ends with a quote, or holds a carriage return
  alone or a control character, so that the generated code is valid and reads the same module.
  Before, the code had a string without end, and a carriage return alone was written as a line
  feed, which ends a comment: the modules read by the generated code could be others.
- `generateDart` writes valid code for types with the names of the library, as `Asn1Element`,
  `Asn1Schema` and `Asn1Codec`, which take the name of their module before their own, and for
  components, items and values named `int`, `bool`, `double` and `num`, which become `int_`,
  `bool_`, `double_` and `num_`.
- `generateDart` writes a class for the alternative without a name of a CHOICE of a 1988 module,
  as in `CHOICE { INTEGER, b BOOLEAN }`. Before, decoding that alternative threw `StateError`.

## 4.6.0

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
