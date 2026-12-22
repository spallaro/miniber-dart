// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

/// ASN.1 data as a tree of nodes: BER, DER and CER (X.690) decoded, read, built and encoded.
///
/// ```dart
/// import 'dart:typed_data';
/// import 'package:miniber/miniber.dart';
///
/// // SEQUENCE { INTEGER 5, [0] { UTF8String "hi" } }
/// final data = Uint8List.fromList(
///     [0x30, 0x09, 0x02, 0x01, 0x05, 0xA0, 0x04, 0x0C, 0x02, 0x68, 0x69]);
///
/// final nodes = decode(data, options: DecodeOptions.requireDer);
/// final number = nodes.searchPath([0, 0])!.readInt(); // 5
/// final text = nodes.searchPath([0, 1, 0])!.readString(); // "hi"
/// ```
library;

export 'src/bit_string.dart' show BitString;
export 'src/errors.dart' show Asn1ParseException, UnexpectedEndOfStreamException;
export 'src/schema.dart'
    show
        Asn1Choice,
        Asn1Class,
        Asn1ClassField,
        Asn1Codec,
        Asn1Component,
        Asn1Diagnostic,
        Asn1Element,
        Asn1FieldKind,
        Asn1FieldSetting,
        Asn1Fields,
        Asn1Module,
        Asn1NamedNumber,
        Asn1Object,
        Asn1ObjectSet,
        Asn1Schema,
        Asn1SchemaException,
        Asn1SyntaxItem,
        Asn1TagDefault,
        Asn1TagMode,
        Asn1Type,
        Asn1TypeKind,
        Asn1Value,
        Asn1ValueAssignment,
        Asn1ValueKind,
        GenerateOptions,
        GeneratedCode,
        GeneratedFile,
        generateDart;
export 'src/tag.dart' show Tag;
export 'src/time.dart' show Asn1Time;
export 'src/tree.dart'
    show Node, Nodes, decode, defaultMaxDepth, encode, maxEncodingDepth, noNodeLimit;
export 'src/types.dart' show Classes, ContentTypes, DecodeOptions, EncodingRules, UniversalTypes;
