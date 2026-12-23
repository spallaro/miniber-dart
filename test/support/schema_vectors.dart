// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

// What the library makes of the cases of SchemaVectors.txt, written as the .NET library writes
// it. Nothing here reads a file: the texts and the data are given by the caller, so the same
// comparison runs on the Dart VM and compiled to JavaScript.

import 'dart:typed_data';

import 'package:miniber/miniber.dart';

/// Where the modules and the data of the cases come from.
abstract interface class VectorSources {
  /// The texts of the modules of a name: a file, or a folder (its .asn files, sorted).
  List<String> modules(String name);

  /// The bytes of a data file.
  Uint8List data(String name);
}

/// The lines the library gives for the cases, beside the ones expected of them.
({List<String> expected, List<String> actual, int cases}) runSchemaVectors(
    List<String> lines, VectorSources sources) {
  final expected = <String>[];
  final actual = <String>[];
  var cases = 0;
  Asn1Schema? schema;
  var i = 0;
  // The lines of the case that follow its first one, up to the next case or comment.
  List<String> body() {
    final found = <String>[];
    while (
        i + 1 < lines.length && !lines[i + 1].startsWith('> ') && !lines[i + 1].startsWith('#')) {
      found.add(lines[++i]);
    }
    return found;
  }

  for (; i < lines.length; i++) {
    final line = lines[i];
    if (line.startsWith('#')) {
      expected.add(line);
      actual.add(line);
    } else if (line.startsWith('> schema ')) {
      cases++;
      expected.add(line);
      actual.add(line);
      final names = line.substring(9).split(' ');
      schema = _schemaCase(() => [for (final name in names) ...sources.modules(name)], actual);
      expected.addAll(body());
    } else if (line == '> text') {
      cases++;
      expected.add(line);
      actual.add(line);
      final text = StringBuffer();
      for (; i + 1 < lines.length && lines[i + 1].startsWith('|'); i++) {
        expected.add(lines[i + 1]);
        actual.add(lines[i + 1]);
        text
          ..write(lines[i + 1].length > 2 ? lines[i + 1].substring(2) : '')
          ..write('\n');
      }
      schema = _schemaCase(() => [text.toString()], actual);
      expected.addAll(body());
    } else if (line.startsWith('> decode ') || line.startsWith('> file ')) {
      cases++;
      expected.add(line);
      actual.add(line);
      final parts = line.split(' ');
      final data = parts[1] == 'file'
          ? sources.data(parts[4])
          : Uint8List.fromList([
              for (final p in parts.skip(4))
                if (p.isNotEmpty) int.parse(p, radix: 16)
            ]);
      _decodeCase(schema, _options(parts[2]), _limit(parts[2], 'depth=', defaultMaxDepth),
          _limit(parts[2], 'nodes=', noNodeLimit), parts[3], data, parts[1] != 'file', actual);
      expected.addAll(body());
    } else if (line.startsWith('> json ') || line.startsWith('> xml ')) {
      cases++;
      expected.add(line);
      actual.add(line);
      final parts = line.split(' ');
      final text = parts.length > 4 ? parts.skip(4).join(' ') : '';
      _textCase(schema, parts[1] == 'json', _options(parts[2]), parts[3], text, actual);
      expected.addAll(body());
    }
  }
  return (expected: expected, actual: actual, cases: cases);
}

Asn1Schema? _schemaCase(List<String> Function() texts, List<String> output) {
  final Asn1Schema schema;
  try {
    schema = Asn1Schema.parse(texts());
  } on Asn1SchemaException catch (ex) {
    output.add('error: ${ex.message}');
    return null;
  }
  output.add('diagnostics: ${schema.diagnostics.length}');
  for (final d in schema.diagnostics) {
    output.add('  $d');
  }
  for (final module in schema.modules) {
    _dumpModule(module, output);
  }
  return schema;
}

void _decodeCase(Asn1Schema? schema, DecodeOptions options, int maxDepth, int maxNodes,
    String typeName, Uint8List data, bool indented, List<String> output) {
  if (schema == null) {
    output.add('error: no schema');
    return;
  }
  final Asn1Element element;
  try {
    element =
        schema.decode(data, typeName, options: options, maxDepth: maxDepth, maxNodes: maxNodes);
  } on Asn1ParseException catch (ex) {
    output.add('error: ${ex.message}');
    return;
  } on ArgumentError {
    output.add('error: no such type');
    return;
  }
  _written(schema, element, output);
  _textForms(schema, element, indented, output);
}

// JSON or XML read as a value of a type: the value, and its encodings. In an "xml" case, "\n"
// stands for a line break.
void _textCase(Asn1Schema? schema, bool json, DecodeOptions options, String typeName, String text,
    List<String> output) {
  if (schema == null) {
    output.add('error: no schema');
    return;
  }
  final Asn1Element element;
  try {
    element = json
        ? schema.fromJson(text, typeName, options: options)
        : schema.fromXml(text.replaceAll(r'\n', '\n'), typeName, options: options);
  } on Asn1ParseException catch (ex) {
    output.add('error: ${_textError(ex.message)}');
    return;
  } on ArgumentError {
    output.add('error: no such type');
    return;
  }
  _written(schema, element, output);
  _textForms(schema, element, false, output);
}

// Messages that are not the same in the libraries: those of the XML reader (in .NET, the one of
// the framework) and those about a value that can't be encoded, which name types of .NET.
String _textError(String message) {
  for (final prefix in ['Invalid XML: ', 'Invalid JSON value: ', 'Invalid XML value: ']) {
    if (message.startsWith(prefix)) {
      return prefix.substring(0, prefix.length - 2);
    }
  }
  return message;
}

// The value as JSON and as XML, and what comes of reading each again.
void _textForms(Asn1Schema schema, Asn1Element element, bool indented, List<String> output) {
  for (final json in [true, false]) {
    final name = json ? 'json' : 'xml';
    final String text;
    try {
      text = json ? schema.elementToJson(element) : schema.elementToXml(element);
      output.addAll('$name: $text'.split('\n')); // a string can hold line breaks
      if (indented) {
        final lines = json
            ? schema.elementToJson(element, indented: true)
            : schema.elementToXml(element, indented: true);
        for (final line in lines.split('\n')) {
          output.add('  $line');
        }
      }
    } on ArgumentError {
      output.add('$name: error');
      continue;
    } on Asn1ParseException catch (ex) {
      // Data that is read and can't be written. A character that XML can't hold is found by the
      // writer of each language, with its own words.
      output.add(ex.cause is ArgumentError ? '$name: error' : '$name: error: ${ex.message}');
      continue;
    }
    try {
      final back = json ? schema.fromJson(text, element.type) : schema.fromXml(text, element.type);
      output.add('$name.der: ${_hex(schema.encodeElement(back))}');
    } on Asn1ParseException catch (ex) {
      output.add('$name.der: error: ${_textError(ex.message)}');
    } on ArgumentError {
      output.add('$name.der: error');
    }
  }
}

// The value in ASN.1 notation, what the notation doesn't show, and the encodings.
void _written(Asn1Schema schema, Asn1Element element, List<String> output) {
  for (final line in element.toString().replaceAll('\r\n', '\n').split('\n')) {
    output.add('  $line');
  }
  _details(element, element.name, 0, output);
  for (final rules in [EncodingRules.der, EncodingRules.ber]) {
    final name = rules == EncodingRules.der ? 'der' : 'ber';
    try {
      output.add('$name: ${_hex(schema.encodeElement(element, rules: rules))}');
    } on ArgumentError {
      output.add('$name: error');
    }
  }
}

// What toString doesn't show: named bits, DEFAULT values, unknown extensions.
void _details(Asn1Element element, String path, int depth, List<String> output) {
  if (depth > 40) {
    return;
  }
  if (element.namedBits.isNotEmpty) {
    output.add('bits $path: ${element.namedBits.join(' ')}');
  }
  if (element.isDefault) {
    output.add('default $path');
  }
  if (element.unknownExtensions.isNotEmpty) {
    output
        .add('unknown $path: ${element.unknownExtensions.map((n) => n.tag.toString()).join(' ')}');
  }
  for (final field in element.fields) {
    _details(field, '$path.${field.name}', depth + 1, output);
  }
  for (var i = 0; i < element.items.length; i++) {
    _details(element.items[i], '$path[$i]', depth + 1, output);
  }
  final chosen = element.chosen;
  if (chosen != null) {
    _details(chosen, '$path.${chosen.name}', depth + 1, output);
  }
  final defined = element.definedValue;
  if (defined != null) {
    _details(defined, '$path!', depth + 1, output);
  }
}

void _dumpModule(Asn1Module module, List<String> output) {
  output.add('module ${module.name} oid=${module.objectIdentifier ?? '-'}'
      ' tags=${_pascal(module.tagDefault.name)} extensible=${_flag(module.extensibilityImplied)}');
  for (final name in _sorted(module.imports.keys)) {
    output.add('  import $name from ${module.imports[name]}');
  }
  for (final name in _sorted(module.types.keys)) {
    final type = module.types[name]!;
    output.add('  type $name ::= ${_describe(type)}');
    _inside(type, 2, output);
  }
  for (final name in _sorted(module.values.keys)) {
    final value = module.values[name]!;
    output.add('  value $value | ${value.value.kind.label} number=${value.value.number ?? '-'}'
        ' oid=${value.value.objectIdentifier ?? '-'} elements=${value.value.elements.length}');
  }
  for (final name in _sorted(module.classes.keys)) {
    final c = module.classes[name]!;
    output.add('  class $name ::= $c');
    for (final field in c.fields) {
      output.add('    $field | ${field.kind.label} unique=${_flag(field.isUnique)}'
          ' optional=${_flag(field.isOptional)} default=${_flag(field.hasDefault)}'
          ' type=${field.type ?? '-'} typeField=${field.typeField ?? '-'}'
          ' class=${field.className ?? '-'}');
    }
    final syntax = c.syntax;
    if (syntax != null) {
      output.add('    syntax ${syntax.join(' ')}');
    }
  }
  for (final name in _sorted(module.objects.keys)) {
    final o = module.objects[name]!;
    output.add('  object $name ${o.objectClass.name} ::= $o');
  }
  for (final name in _sorted(module.objectSets.keys)) {
    final set = module.objectSets[name]!;
    output.add('  set $name ${set.objectClass.name} ::= $set | objects=${set.objects.length}'
        ' extensible=${_flag(set.isExtensible)}');
  }
}

String _describe(Asn1Type type) {
  final text = StringBuffer('$type | ${type.kind.label}');
  if (type.universalType != null) {
    text.write(' universal=${type.universalType!.label}');
  }
  if (type.tag != null) {
    text.write(' tag=${type.tag} ${type.tagMode == null ? '-' : _pascal(type.tagMode!.name)}');
  }
  if (type.isExtensible) {
    text.write(' extensible');
  }
  if (type.constraint != null) {
    text.write(' constraint=${type.constraint}');
  }
  if (type.definedBy != null) {
    text.write(' definedBy=${type.definedBy}');
  }
  if (type.referenceName != null) {
    text.write(' reference=${type.referenceModule ?? '-'}.${type.referenceName}');
  }
  if (type.kind == Asn1TypeKind.reference) {
    text.write(' target=${type.target == null ? 'none' : type.target!.name ?? '(unnamed)'}');
  }
  if (type.classField != null) {
    text.write(' field=${type.classField!.name}');
  }
  if (type.objectSet != null) {
    text.write(' set=${type.objectSet!.name ?? type.objectSet.toString()}');
  }
  if (type.contained != null) {
    text.write(' contained=${type.contained}');
  }
  if (type.elementName != null) {
    text.write(' elementName=${type.elementName}');
  }
  if (type.namedNumbers.isNotEmpty) {
    text.write(' named=${type.namedNumbers.join(',')}');
  }
  return text.toString();
}

void _inside(Asn1Type type, int depth, List<String> output) {
  if (depth > 12) {
    return;
  }
  final indent = ' ' * (depth * 2);
  for (final c in type.components) {
    output.add('$indent${c.name}: ${_describe(c.type)}${c.isOptional ? ' OPTIONAL' : ''}'
        '${c.defaultValue != null ? ' DEFAULT ${c.defaultValue}' : ''}'
        '${c.isExtensionAddition ? ' addition' : ''}');
    if (c.type.kind != Asn1TypeKind.reference) {
      _inside(c.type, depth + 1, output);
    }
  }
  final of = type.elementType;
  if (of != null) {
    output.add('${indent}of: ${_describe(of)}');
    if (of.kind != Asn1TypeKind.reference) {
      _inside(of, depth + 1, output);
    }
  }
}

// The order of the UTF-16 code units: the ordinal order of .NET.
List<String> _sorted(Iterable<String> names) => names.toList()..sort();

String _flag(bool value) => value ? 'yes' : 'no';

String _pascal(String name) => name[0].toUpperCase() + name.substring(1);

DecodeOptions _options(String text) {
  var result = DecodeOptions.none;
  for (final part in text.split('+')) {
    if (part == 'der') {
      result |= DecodeOptions.requireDer;
    } else if (part == 'cer') {
      result |= DecodeOptions.requireCer;
    } else if (part == 'check') {
      result |= DecodeOptions.checkConstraints;
    }
  }
  return result;
}

// "depth=3", "nodes=100" among the options: the limits of the call.
int _limit(String options, String name, int without) {
  for (final part in options.split('+')) {
    if (part.startsWith(name)) {
      return int.parse(part.substring(name.length));
    }
  }
  return without;
}

String _hex(Uint8List bytes) =>
    bytes.map((b) => b.toRadixString(16).toUpperCase().padLeft(2, '0')).join();
