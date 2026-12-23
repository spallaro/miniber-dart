// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

// The cases of test/data/NodeVectors.txt, run and compared with what the file says. Nothing here
// needs files: the same code checks the library compiled to JavaScript.

import 'dart:typed_data';

import 'package:miniber/miniber.dart';

// ---------------------------------------------------------------
// Cases.
// ---------------------------------------------------------------

/// Reads every node, also those DecodeOptions.lazy leaves for later.
int readAll(Nodes nodes) {
  var count = 0;
  for (final node in nodes.descendants()) {
    count += node.length >= 0 ? 1 : 0;
  }
  return count;
}

void decodeCase(Uint8List data, List<String> output, [DecodeOptions more = DecodeOptions.none]) {
  Nodes? nodes;
  try {
    final decoded = decode(data, options: more);
    readAll(decoded);
    nodes = decoded;
    output.add('none: ${nodes.length}');
    dump(nodes, 1, true, output);
  } catch (error) {
    output.add('none: ${errorText(error)}');
  }
  if (nodes != null) {
    encodings(nodes, output);
  }
  output.add('requireDer: ${strict(data, DecodeOptions.requireDer | more)}');
  output.add('requireCer: ${strict(data, DecodeOptions.requireCer | more)}');
  try {
    final headers = decode(data, options: DecodeOptions.noData | more);
    output.add('noData: ${headers.length}');
    dump(headers, 1, false, output);
    output.add('noData.ber: ${encoded(headers, EncodingRules.ber)}');
  } catch (error) {
    output.add('noData: ${errorText(error)}');
  }
}

void buildCase(String text, List<String> output) {
  Node node;
  try {
    node = build(parse(text, Position()));
  } catch (_) {
    // Values the constructors refuse: which error says so is not the same in every language.
    output.add('build: error');
    return;
  }
  output.add('node: 1');
  dump([node], 1, true, output);
  encodings([node], output);
}

void encodings(List<Node> nodes, List<String> output) {
  output.add('ber: ${encoded(nodes, EncodingRules.ber)}');
  output.add('der: ${encoded(nodes, EncodingRules.der)}');
  output.add('cer: ${encoded(nodes, EncodingRules.cer)}');
}

String encoded(List<Node> nodes, EncodingRules rules) {
  try {
    return short(encode(nodes, rules));
  } catch (error) {
    return errorText(error);
  }
}

String strict(Uint8List data, DecodeOptions options) {
  try {
    final nodes = decode(data, options: options);
    readAll(nodes);
    return 'ok ${nodes.length}';
  } catch (error) {
    return errorText(error);
  }
}

String errorText(Object error) {
  if (error is UnexpectedEndOfStreamException) {
    return 'error end';
  }
  if (error is Asn1ParseException) {
    return 'error parse: ${error.message}';
  }
  return 'error other';
}

// ---------------------------------------------------------------
// Nodes, as text.
// ---------------------------------------------------------------

void dump(List<Node> nodes, int level, bool values, List<String> output) {
  for (final node in nodes) {
    final line = StringBuffer(' ' * (level * 2));
    line.write('@${node.offset}');
    line.write(' ${node.tag}');
    line.write(node.isConstructed ? ' C ' : ' P ');
    line.write(node.length);
    if (node.indefiniteLength) {
      line.write(' indefinite');
    }
    line.write(' ${plain(node.identifierOctets)}/${plain(node.lengthOctets)}');
    line.write(' [$node]');
    if (values) {
      line.write(value(node));
      if (!node.isConstructed && node.length > 0) {
        final inner = node.tryParseSubNodes();
        if (inner != null) {
          line.write(' sub=${inner.length}');
        }
      }
    }
    output.add(line.toString());
    final inner = node.nodes;
    if (inner != null) {
      dump(inner, level + 1, values, output);
    }
  }
}

String value(Node node) {
  if (node.tagClass != Classes.universal) {
    return '';
  }
  try {
    switch (node.tagNumber) {
      case 1:
        return ' = ${node.readBoolean() ? 'true' : 'false'}';
      case 2:
        return ' = ${node.readInteger()} / ${int32(node)}';
      case 10:
        return ' = ${node.readEnumerated()}';
      case 5:
        node.readNull();
        return ' = null';
      case 3:
        final bits = node.readBitString();
        return ' = ${bits.unusedBits}:${short(bits.bytes)}';
      case 4:
        return ' = ${short(node.readOctetString())}';
      case 6:
        return ' = ${node.readObjectIdentifier()}';
      case 13:
        return ' = ${node.readRelativeObjectIdentifier()}';
      case 9:
        final real = node.readReal();
        if (real.isNaN) {
          return ' = NaN';
        }
        final view = ByteData(8)..setFloat64(0, real);
        return ' = ${hex8(view.getUint32(0))}${hex8(view.getUint32(4))}';
      case 23:
        return ' = ${time(node.readUtcTime())}';
      case 24:
        return ' = ${time(node.readGeneralizedTime())}';
      case 7:
      case 12:
      case 18:
      case 19:
      case 20:
      case 21:
      case 22:
      case 25:
      case 26:
      case 27:
      case 28:
      case 30:
        return ' = ${quote(node.readString())}';
      default:
        return '';
    }
  } on Asn1ParseException catch (error) {
    return ' = ! ${error.message}';
  }
}

String int32(Node node) {
  try {
    return node.readInt32().toString();
  } on Asn1ParseException catch (error) {
    return '! ${error.message}';
  }
}

String time(Asn1Time value) => '${value.unixTicks}/${value.offsetMinutes}';

String hex8(int value) => value.toRadixString(16).toUpperCase().padLeft(8, '0');

/// Text between quotes, with all but the printable ASCII characters as \uXXXX.
String quote(String text) {
  final ret = StringBuffer('"');
  final shown = text.length < 64 ? text.length : 64;
  for (var i = 0; i < shown; i++) {
    final ch = text.codeUnitAt(i);
    ret.write(ch >= 0x20 && ch <= 0x7e && ch != 0x22 && ch != 0x5c
        ? text[i]
        : '\\u${ch.toRadixString(16).toUpperCase().padLeft(4, '0')}');
  }
  ret.write('"');
  if (text.length > shown) {
    final units = Uint8List(text.length * 2);
    for (var i = 0; i < text.length; i++) {
      units[i * 2] = text.codeUnitAt(i) >> 8;
      units[i * 2 + 1] = text.codeUnitAt(i) & 0xff;
    }
    ret.write('... ${text.length}#${hash(units)}');
  }
  return ret.toString();
}

String plain(Uint8List? bytes) {
  if (bytes == null) {
    return 'null';
  }
  if (bytes.isEmpty) {
    return '-';
  }
  final text = StringBuffer();
  for (final b in bytes) {
    text.write(b.toRadixString(16).toUpperCase().padLeft(2, '0'));
  }
  return text.toString();
}

/// Bytes in hexadecimal; long ones as their beginning, their number and a hash of them all.
String short(Uint8List bytes) {
  if (bytes.length <= 48) {
    return plain(bytes);
  }
  return '${plain(Uint8List.sublistView(bytes, 0, 16))}... ${bytes.length}#${hash(bytes)}';
}

/// FNV-1a, 32 bits.
String hash(Uint8List bytes) {
  var h = 2166136261;
  for (final b in bytes) {
    // The product in two halves: on the web an int holds 53 bits.
    final x = h ^ b;
    h = ((x & 0xffff) * 16777619 + ((((x >> 16) * 16777619) & 0xffff) << 16)) & 0xffffffff;
  }
  return hex8(h);
}

// ---------------------------------------------------------------
// Cases, read.
// ---------------------------------------------------------------

/// Bytes written as "0A", as "0A0B0C", as "0A*1000" (the same byte many times) or as "-" (none).
Uint8List hex(List<String> tokens) {
  final bytes = BytesBuilder();
  for (final token in tokens) {
    if (token.isEmpty || token == '-') {
      continue;
    }
    final star = token.indexOf('*');
    if (star >= 0) {
      final value = int.parse(token.substring(0, star), radix: 16);
      final count = int.parse(token.substring(star + 1));
      bytes.add(Uint8List(count)..fillRange(0, count, value));
      continue;
    }
    if (token.length % 2 != 0) {
      throw FormatException('Not hexadecimal: $token');
    }
    for (var i = 0; i < token.length; i += 2) {
      bytes.addByte(int.parse(token.substring(i, i + 2), radix: 16));
    }
  }
  return bytes.toBytes();
}

class TextItem {
  TextItem(this.value);

  final String value;
}

class Position {
  int pos = 0;
}

/// An expression: a word, a text between quotes, or a list between parentheses.
Object parse(String text, Position at) {
  String charAt(int index) => index < text.length ? text[index] : '';

  while (charAt(at.pos) == ' ') {
    at.pos++;
  }
  if (charAt(at.pos) == '(') {
    at.pos++;
    final list = <Object>[];
    for (;;) {
      while (charAt(at.pos) == ' ') {
        at.pos++;
      }
      if (charAt(at.pos) == ')') {
        at.pos++;
        return list;
      }
      if (at.pos >= text.length) {
        throw const FormatException('Unfinished expression.');
      }
      list.add(parse(text, at));
    }
  }
  if (charAt(at.pos) == '"') {
    at.pos++;
    final value = StringBuffer();
    while (charAt(at.pos) != '"') {
      if (at.pos >= text.length) {
        throw const FormatException('Unfinished text.');
      }
      if (text[at.pos] == '\\') {
        value.writeCharCode(int.parse(text.substring(at.pos + 2, at.pos + 6), radix: 16));
        at.pos += 6;
      } else {
        value.write(text[at.pos++]);
      }
    }
    at.pos++;
    return TextItem(value.toString());
  }
  final start = at.pos;
  while (at.pos < text.length && text[at.pos] != ' ' && text[at.pos] != ')') {
    at.pos++;
  }
  return text.substring(start, at.pos);
}

Tag tagOf(String item) {
  final number = int.parse(item.substring(1));
  switch (item[0]) {
    case 'U':
      return Tag(Classes.universal, number);
    case 'A':
      return Tag.application(number);
    case 'C':
      return Tag.context(number);
    default:
      return Tag.private(number);
  }
}

final RegExp _whole = RegExp(r'^-?[0-9]+$');

BigInt whole(Object? item) {
  if (item is! String || !_whole.hasMatch(item)) {
    throw FormatException('Not a number: $item');
  }
  return BigInt.parse(item);
}

Node build(Object expression) {
  final list = expression as List<Object>;
  List<Node> rest(int from) => [for (final item in list.skip(from)) build(item)];
  Uint8List bytes(Object item) => hex((item as String).split('.'));
  String text(Object item) => (item as TextItem).value;

  switch (list[0] as String) {
    case 'bool':
      return Node.boolean(list[1] == 'true');
    case 'int':
      return Node.bigInteger(whole(list[1]));
    case 'enum':
      return Node.enumerated(whole(list[1]).toInt());
    case 'null':
      return Node.asn1Null();
    case 'bits':
      return Node.bitString(BitString(bytes(list[1]), whole(list[2]).toInt()));
    case 'octets':
      return Node.octetString(bytes(list[1]));
    case 'oid':
      return Node.objectIdentifier(text(list[1]));
    case 'reloid':
      return Node.relativeObjectIdentifier(text(list[1]));
    case 'str':
      final type = UniversalTypes.values.firstWhere((t) => t.label == list[1]);
      return Node.string(type, text(list[2]));
    case 'utc':
      return Node.utcTimeAt(Asn1Time(whole(list[1])));
    case 'gentime':
      return Node.generalizedTimeAt(Asn1Time(whole(list[1])));
    case 'real':
      final bits = (list[1] as String).padLeft(16, '0');
      final view = ByteData(8)
        ..setUint32(0, int.parse(bits.substring(0, 8), radix: 16))
        ..setUint32(4, int.parse(bits.substring(8), radix: 16));
      return Node.real(view.getFloat64(0));
    case 'prim':
      return Node.primitive(tagOf(list[1] as String), bytes(list[2]));
    case 'cons':
      return Node.constructed(tagOf(list[1] as String), rest(2));
    case 'seq':
      return Node.sequence(rest(1));
    case 'set':
      return Node.set(rest(1));
    case 'setof':
      return Node.setOf(rest(1));
    case 'implicit':
      return build(list[2]).implicit(tagOf(list[1] as String));
    case 'explicit':
      return build(list[2]).explicit(tagOf(list[1] as String));
    case 'withcontents':
      return build(list[1]).withContents(bytes(list[2]));
    case 'withnodes':
      return build(list[1]).withNodes(rest(2));
    case 'decode':
      return decode(bytes(list[1]))[0];
    default:
      throw FormatException('Unknown operation ${list[0]}.');
  }
}

// ---------------------------------------------------------------
// The file.
// ---------------------------------------------------------------

class Case {
  Case(this.line, this.text);

  final int line;
  final String text;
  final List<String> expected = [];
}

/// The lines of the file, whatever its line ends.
List<String> linesOf(String text) =>
    text.replaceAll('\r\n', '\n').replaceFirst(RegExp(r'\n+$'), '').split('\n');

/// The cases of the file: each with its line number and the results that follow it.
List<Case> casesOf(List<String> lines) {
  final all = <Case>[];
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (line.startsWith('> ')) {
      all.add(Case(i + 1, line));
    } else if (!line.startsWith('#')) {
      all.last.expected.add(line);
    }
  }
  return all;
}

/// What a comparison found: how many cases, and the first difference when there is one.
class Outcome {
  Outcome(this.count, [this.difference]);

  final int count;
  final String? difference;
}

Outcome _compare(
    List<String> lines, String prefix, void Function(String text, List<String> output) action) {
  var count = 0;
  for (final item in casesOf(lines)) {
    if (!item.text.startsWith(prefix)) {
      continue;
    }
    final actual = <String>[];
    action(item.text.substring(prefix.length), actual);
    final head = item.text.length > 200 ? item.text.substring(0, 200) : item.text;
    for (var i = 0; i < actual.length || i < item.expected.length; i++) {
      final a = i < actual.length ? actual[i] : '(nothing)';
      final e = i < item.expected.length ? item.expected[i] : '(nothing)';
      if (a != e) {
        return Outcome(
            count, 'Line ${item.line}: $head\nresult ${i + 1}\nexpected: $e\n  actual: $a');
      }
    }
    count++;
  }
  return Outcome(count);
}

/// The data to decode: the same results as the .NET library.
Outcome compareDecoding(List<String> lines) =>
    _compare(lines, '> decode ', (text, output) => decodeCase(hex(text.split(' ')), output));

/// The nodes to build: the same results as the .NET library.
Outcome compareBuilding(List<String> lines) => _compare(lines, '> build ', buildCase);

/// Data decoded without the contents and with the strict rules: the same results as the .NET
/// library.
Outcome compareHeaders(List<String> lines) => _compare(lines, '> headers ', (text, output) {
      final data = hex(text.split(' '));
      output
        ..add('noData.der: ${strict(data, DecodeOptions.noData | DecodeOptions.requireDer)}')
        ..add('noData.cer: ${strict(data, DecodeOptions.noData | DecodeOptions.requireCer)}');
    });

/// The contents of a value read as nodes, with the limits given ("depth nodes data"): the same
/// results as the .NET library.
Outcome compareContents(List<String> lines) => _compare(lines, '> contents ', (text, output) {
      final parts = text.split(' ');
      final inner = decode(hex(parts.sublist(2)))[0]
          .tryParseSubNodes(DecodeOptions.none, int.parse(parts[0]), int.parse(parts[1]));
      output.add('contents: ${inner == null ? 'no' : inner.length}');
    });

/// With DecodeOptions.lazy the nodes are read when they are asked for: once they are all read,
/// they are the nodes of decoding without the option, and data that is not valid is refused
/// with the same errors. The count is of the cases where another error is found first.
Outcome compareLazy(List<String> lines) {
  var otherError = 0;
  for (final line in lines.where((l) => l.startsWith('> decode '))) {
    final data = hex(line.substring(9).split(' '));
    final whole = <String>[];
    final lazy = <String>[];
    decodeCase(data, whole);
    decodeCase(data, lazy, DecodeOptions.lazy);
    if (whole.join('\n') == lazy.join('\n')) {
      continue;
    }
    // Data with more than one thing wrong: which one is found first depends on the order the
    // nodes are read in, and reading lazily reads a level before the levels inside it.
    otherError++;
    if (lazy.length != whole.length) {
      return Outcome(otherError, line);
    }
    for (var i = 0; i < whole.length; i++) {
      if (whole[i] != lazy[i] && !(whole[i].contains(': error') && lazy[i].contains(': error'))) {
        return Outcome(otherError, '$line\n${whole[i]}\n${lazy[i]}');
      }
    }
  }
  return Outcome(otherError);
}
