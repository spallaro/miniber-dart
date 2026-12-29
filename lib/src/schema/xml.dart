// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

part of '../schema.dart';

// XML for the basic XML Encoding Rules (X.693, BASIC-XER).

// ---------------------------------------------------------------
// A reader of XML: elements and text. No DTD, no entities but the five of XML and the character
// references: the text is not trusted. Attributes, comments and processing instructions are
// skipped. What a document can't have is refused as the .NET reader refuses it: an XML
// declaration after the start of the text, "]]>" in the text of an element.
// ---------------------------------------------------------------

final class _XmlElement {
  /// [name] is without the prefix of a namespace.
  _XmlElement(this.name, this.line, this.position);

  final String name;
  final int line;
  final int position;

  /// Elements and text, in their order: each is an [_XmlElement] or a [String].
  final List<Object> children = [];

  bool get hasElements => children.any((c) => c is _XmlElement);

  Iterable<_XmlElement> get elements => children.whereType<_XmlElement>();

  /// The text in the element and in the elements inside it.
  String get value {
    final text = StringBuffer();
    final pending = <Object>[this];
    while (pending.isNotEmpty) {
      final next = pending.removeLast();
      if (next is _XmlElement) {
        pending.addAll(next.children.reversed);
      } else {
        text.write(next);
      }
    }
    return text.toString();
  }
}

bool _isNameStart(int code) =>
    code >= 0x41 && code <= 0x5a ||
    code >= 0x61 && code <= 0x7a ||
    code == 0x5f ||
    code == 0x3a ||
    code >= 0x80;

bool _isNameChar(int code) =>
    _isNameStart(code) || code >= 0x30 && code <= 0x39 || code == 0x2d || code == 0x2e;

bool _isXmlSpace(int code) => code == 0x20 || code == 0x09 || code == 0x0a || code == 0x0d;

final class _XmlReader {
  _XmlReader(this._xml) {
    for (var i = 0; i < _xml.length; i++) {
      final c = _xml.codeUnitAt(i);
      if (c == 0x0a || c == 0x0d && _unit(i + 1) != 0x0a) {
        _lineStarts.add(i + 1);
      }
    }
  }

  final String _xml;
  final List<int> _lineStarts = [0];
  int _pos = 0;

  /// The code unit at a position; -1 after the end.
  int _unit(int index) => index < _xml.length ? _xml.codeUnitAt(index) : -1;

  String _char(int index) => index < _xml.length ? _xml[index] : '';

  Asn1ParseException _error(String message, [int? at]) {
    final (line, position) = _where(at ?? _pos);
    return Asn1ParseException('Invalid XML: $message (line $line, position $position).');
  }

  (int, int) _where(int offset) {
    var low = 0;
    var high = _lineStarts.length - 1;
    while (low < high) {
      final middle = (low + high + 1) >> 1;
      if (_lineStarts[middle] <= offset) {
        low = middle;
      } else {
        high = middle - 1;
      }
    }
    return (low + 1, offset - _lineStarts[low] + 1);
  }

  void _skipSpace() {
    while (_pos < _xml.length && _isXmlSpace(_xml.codeUnitAt(_pos))) {
      _pos++;
    }
  }

  String _skipTo(String end, String what) {
    final at = _xml.indexOf(end, _pos);
    if (at < 0) {
      throw _error('$what not closed');
    }
    final text = _xml.substring(_pos, at);
    _pos = at + end.length;
    return text;
  }

  /// Comments, processing instructions and white space, outside the root element.
  void _misc() {
    for (;;) {
      _skipSpace();
      if (_xml.startsWith('<!--', _pos)) {
        _pos += 4;
        _skipTo('-->', 'comment');
      } else if (_xml.startsWith('<?', _pos)) {
        _instruction();
      } else {
        return;
      }
    }
  }

  /// A processing instruction, skipped: "<?name ...?>". The name "xml", in any case, is of the
  /// XML declaration alone, which is read where the text starts (XML 2.6, 2.8).
  void _instruction() {
    final at = _pos;
    _pos += 2;
    final name = _name();
    if (name.toLowerCase() == 'xml') {
      throw _error(
          name == 'xml' && at > 0
              ? 'an XML declaration is allowed only at the start of the text'
              : 'a processing instruction can\'t have the name "$name"',
          at);
    }
    if (!_xml.startsWith('?>', _pos) &&
        !(_pos < _xml.length && _isXmlSpace(_xml.codeUnitAt(_pos)))) {
      throw _error('white space or "?>" expected');
    }
    _skipTo('?>', 'processing instruction');
  }

  /// The XML declaration, where the text starts (XML 2.8): "<?xml", the version, which is 1.0,
  /// then the encoding and "standalone" if they are there, in this order. The encoding is not
  /// looked at: the text is already characters.
  void _declaration() {
    if (!_xml.startsWith('<?xml') || !_isXmlSpace(_unit(5))) {
      return;
    }
    _pos = 5;
    var next = 0; // the place of the last attribute read, among the three
    for (;;) {
      final before = _pos;
      _skipSpace();
      if (_xml.startsWith('?>', _pos)) {
        if (next == 0) {
          throw _error('the XML declaration has no version');
        }
        _pos += 2;
        return;
      }
      if (_pos >= _xml.length) {
        throw _error('XML declaration not closed');
      }
      if (_pos == before) {
        throw _error('white space or "?>" expected');
      }
      next = _declarationAttribute(next);
    }
  }

  static const _declarationNames = ['version', 'encoding', 'standalone'];

  /// One attribute of the XML declaration, after the one at the place [next]: its place.
  int _declarationAttribute(int next) {
    final at = _pos;
    final name = _pos < _xml.length && _isNameStart(_xml.codeUnitAt(_pos)) ? _name() : '';
    final place = _declarationNames.indexOf(name) + 1;
    if (place == 0 || place <= next || next == 0 && place != 1) {
      throw _error(
          next == 0
              ? '"version" expected in the XML declaration'
              : '"encoding", "standalone" or "?>" expected in the XML declaration',
          at);
    }
    _skipSpace();
    if (_char(_pos) != '=') {
      throw _error('"=" expected');
    }
    _pos++;
    _skipSpace();
    final end = _declarationValueEnd();
    final value = _xml.substring(_pos + 1, end);
    if (place == 1 && value != '1.0') {
      throw _error('the version of XML must be 1.0', _pos);
    }
    if (place == 3 && value != 'yes' && value != 'no') {
      throw _error('"standalone" must be "yes" or "no"', _pos);
    }
    _pos = end + 1;
    return place;
  }

  /// Where the quoted value of an attribute of the XML declaration, which starts here, ends.
  int _declarationValueEnd() {
    final quote = _char(_pos);
    final end = quote == '"' || quote == "'" ? _xml.indexOf(quote, _pos + 1) : -1;
    final close = _xml.indexOf('?>', _pos);
    if (end < 0 || close >= 0 && end > close) {
      throw _error('a quoted value expected');
    }
    return end;
  }

  String _name() {
    final start = _pos;
    if (_pos >= _xml.length || !_isNameStart(_xml.codeUnitAt(_pos))) {
      throw _error('a name expected');
    }
    while (_pos < _xml.length && _isNameChar(_xml.codeUnitAt(_pos))) {
      _pos++;
    }
    return _xml.substring(start, _pos);
  }

  _XmlElement parse() {
    _declaration();
    _misc();
    if (_xml.startsWith('<!DOCTYPE', _pos)) {
      throw _error('a DTD is not allowed');
    }
    if (_pos + 1 >= _xml.length || _xml[_pos] != '<' || !_isNameStart(_xml.codeUnitAt(_pos + 1))) {
      throw _error('an element expected');
    }
    do {
      if (_pos >= _xml.length) {
        throw _error('element <${_unquoted(_open.last.qualified)}> not closed');
      }
      final c = _xml.codeUnitAt(_pos);
      if (c != 0x3c) {
        _textChar(c);
      } else {
        _markup();
      }
    } while (_open.isNotEmpty);
    _misc();
    if (_pos < _xml.length) {
      throw _error('text after the element');
    }
    return _root!;
  }

  // What parse has read so far: the root, the number of elements, the elements not closed yet
  // (the innermost last) and the text of the innermost not yet added to it.
  _XmlElement? _root;
  int _elements = 0;
  final List<({_XmlElement element, String qualified})> _open = [];
  final StringBuffer _text = StringBuffer();

  /// Adds the text read so far to the innermost open element.
  void _flushText() {
    if (_text.isNotEmpty) {
      _open.last.element.children.add(_text.toString());
      _text.clear();
    }
  }

  /// A character of the text of an element, which is not the start of a tag.
  void _textChar(int c) {
    if (c == 0x26) {
      _text.write(_reference());
    } else if (c == 0x0d) {
      // XML 2.11: a line break is one line feed.
      _text.write('\n');
      _pos += _unit(_pos + 1) == 0x0a ? 2 : 1;
    } else if (c < 0x20 && c != 0x09 && c != 0x0a || c == 0xfffe || c == 0xffff) {
      throw _error('character not allowed');
    } else if (c == 0x5d && _xml.startsWith(']]>', _pos)) {
      // XML 2.4: the end of a CDATA section can't be in the text.
      throw _error('"]]>" is not allowed in the text');
    } else {
      _text.writeCharCode(c);
      _pos++;
    }
  }

  /// What starts with "<" inside the root element: a comment, a CDATA section, a processing
  /// instruction, an end tag or a start tag.
  void _markup() {
    if (_xml.startsWith('<!--', _pos)) {
      _pos += 4;
      _skipTo('-->', 'comment');
    } else if (_xml.startsWith('<![CDATA[', _pos)) {
      _pos += 9;
      _text.write(_skipTo(']]>', 'CDATA section').replaceAll('\r\n', '\n').replaceAll('\r', '\n'));
    } else if (_xml.startsWith('<?', _pos)) {
      _instruction();
    } else if (_xml.startsWith('</', _pos)) {
      _endTag();
    } else {
      _startTag();
    }
  }

  /// An end tag: it closes the innermost open element.
  void _endTag() {
    final at = _pos;
    _pos += 2;
    final qualified = _name();
    _skipSpace();
    if (_char(_pos) != '>') {
      throw _error('">" expected');
    }
    _pos++;
    final top = _open.last;
    if (qualified != top.qualified) {
      throw _error('</${_unquoted(top.qualified)}> expected, found </${_unquoted(qualified)}>', at);
    }
    _flushText();
    _open.removeLast();
  }

  /// A start tag, or the tag of an empty element: the element is added to the innermost open one.
  void _startTag() {
    _pos++;
    final (line, position) = _where(_pos);
    // The limits, before anything more is built from the text. The values nest for 64
    // levels (the check is where they are read, and says where); the last can hold an empty
    // element, as <true/>. Nothing is read beyond.
    if (_open.length > _maxTextDepth) {
      throw _error('more than $_maxTextDepth levels of nesting');
    }
    if (++_elements > _maxTextValues) {
      throw _error('more than $_maxTextValues elements');
    }
    final qualified = _name();
    final element =
        _XmlElement(qualified.substring(qualified.lastIndexOf(':') + 1), line, position);
    final empty = _attributes();
    if (_root == null) {
      _root = element;
    } else {
      _flushText();
      _open.last.element.children.add(element);
    }
    if (!empty) {
      _open.add((element: element, qualified: qualified));
    }
  }

  /// The attributes of a start tag, skipped, up to its end. True if the tag is of an empty
  /// element.
  bool _attributes() {
    for (;;) {
      final before = _pos;
      _skipSpace();
      if (_xml.startsWith('/>', _pos)) {
        _pos += 2;
        return true;
      }
      if (_char(_pos) == '>') {
        _pos++;
        return false;
      }
      if (_pos == before) {
        throw _error('white space, ">" or "/>" expected');
      }
      _name();
      _skipSpace();
      if (_char(_pos) != '=') {
        throw _error('"=" expected');
      }
      _pos++;
      _skipSpace();
      final quote = _char(_pos);
      if (quote != '"' && quote != "'") {
        throw _error('a quoted value expected');
      }
      final end = _xml.indexOf(quote, _pos + 1);
      if (end < 0 || _xml.substring(_pos + 1, end).contains('<')) {
        throw _error('attribute value not closed');
      }
      _pos = end + 1;
    }
  }

  /// "&name;", "&#n;" or "&#xn;".
  String _reference() {
    final end = _xml.indexOf(';', _pos);
    final name = end < 0 || end - _pos > 12 ? '' : _xml.substring(_pos + 1, end);
    final text = switch (name) {
      'amp' => '&',
      'lt' => '<',
      'gt' => '>',
      'quot' => '"',
      'apos' => "'",
      _ => _xmlCharacterReference(name),
    };
    if (text == null) {
      throw _error('reference not allowed');
    }
    _pos = end + 1;
    return text;
  }
}

/// The character of a reference "#n" or "#xn", if XML allows it (XML 2.2); null otherwise.
String? _xmlCharacterReference(String name) {
  final hex = name.startsWith('#x');
  final radix = hex ? 16 : 10;
  final digits = name.startsWith('#') ? name.substring(hex ? 2 : 1) : '';
  var code = digits.isEmpty ? -1 : 0;
  for (var i = 0; i < digits.length && code >= 0; i++) {
    final digit = _tryNumber(digits, i, 1, radix);
    // Beyond the last character already: more digits would only go around the int.
    code = digit == null || code > 0x10ffff ? -1 : code * radix + digit;
  }
  return _isXmlCharacter(code) ? String.fromCharCode(code) : null;
}

/// True for the code of a character an XML text can hold (XML 2.2).
bool _isXmlCharacter(int code) =>
    code == 0x09 ||
    code == 0x0a ||
    code == 0x0d ||
    code >= 0x20 && code <= 0xd7ff ||
    code >= 0xe000 && code <= 0xfffd ||
    code >= 0x10000 && code <= 0x10ffff;

_XmlElement _parseXml(String xml) => _XmlReader(xml).parse();

// ---------------------------------------------------------------
// Names.
// ---------------------------------------------------------------

/// The element name of a component: its name. The one component of a type that has none (1988)
/// can't be an element without a name: it is named after its type, as a value that stands alone.
String _xmlNameOfNamed(String name, Asn1Type type) => name.isNotEmpty ? name : _xmlNameOf(type);

/// The element name of a type (X.693 8.1 and X.680 table 5): the name of the type it is or
/// refers to, or the name of the built-in type, with an underscore for the space.
String _xmlNameOf(Asn1Type type) {
  final own = type.name;
  if (own != null) {
    return own;
  }
  final targetName = type.target?.name;
  if (type.kind == Asn1TypeKind.reference && type.referenceName != null && targetName != null) {
    return targetName;
  }
  final t = type.kind == Asn1TypeKind.reference ? type.resolve() ?? type : type;
  switch (t.kind) {
    case Asn1TypeKind.boolean:
      return 'BOOLEAN';
    case Asn1TypeKind.integer:
      return 'INTEGER';
    case Asn1TypeKind.enumerated:
      return 'ENUMERATED';
    case Asn1TypeKind.real:
      return 'REAL';
    case Asn1TypeKind.asn1Null:
      return 'NULL';
    case Asn1TypeKind.bitString:
      return 'BIT_STRING';
    case Asn1TypeKind.octetString:
      return 'OCTET_STRING';
    case Asn1TypeKind.objectIdentifier:
      return 'OBJECT_IDENTIFIER';
    case Asn1TypeKind.relativeOid:
      return 'RELATIVE_OID';
    case Asn1TypeKind.sequence:
      return 'SEQUENCE';
    case Asn1TypeKind.set:
      return 'SET';
    case Asn1TypeKind.sequenceOf:
      return 'SEQUENCE_OF';
    case Asn1TypeKind.setOf:
      return 'SET_OF';
    case Asn1TypeKind.choice:
      return 'CHOICE';
    case Asn1TypeKind.characterString || Asn1TypeKind.time:
      return switch (t.universalType) {
        UniversalTypes.utf8String => 'UTF8String',
        UniversalTypes.bmpString => 'BMPString',
        UniversalTypes.utcTime => 'UTCTime',
        UniversalTypes.date => 'DATE',
        UniversalTypes.timeOfDay => 'TIME_OF_DAY',
        UniversalTypes.dateTime => 'DATE_TIME',
        UniversalTypes.duration => 'DURATION',
        UniversalTypes.time => 'TIME',
        null => 'STRING',
        final other => other.label,
      };
    case Asn1TypeKind.any:
      return 'ANY';
    default:
      return 'OPEN_TYPE';
  }
}

/// X.693 8.3.2: in a SEQUENCE OF or SET OF, a BOOLEAN, an ENUMERATED, a NULL and a CHOICE have
/// no element of their own: their value already is one (true, an item, NULL, the alternative).
bool _itemIsItsOwnElement(Asn1Type? itemType) {
  final kind = itemType?.resolve()?.kind;
  return kind == Asn1TypeKind.boolean ||
      kind == Asn1TypeKind.enumerated ||
      kind == Asn1TypeKind.asn1Null ||
      kind == Asn1TypeKind.choice;
}

// ---------------------------------------------------------------
// Writer.
// ---------------------------------------------------------------

String _xmlText(String text) {
  final out = StringBuffer();
  for (var i = 0; i < text.length; i++) {
    final code = text.codeUnitAt(i);
    switch (code) {
      case 0x26:
        out.write('&amp;');
      case 0x3c:
        out.write('&lt;');
      case 0x3e:
        out.write('&gt;');
      case 0x0d:
        // Kept as it is by a reader only if written this way.
        out.write('&#13;');
      default:
        if (code < 0x20 && code != 0x09 && code != 0x0a || code == 0xfffe || code == 0xffff) {
          throw _NotWritable(
              "Character U+${code.toRadixString(16).toUpperCase().padLeft(4, '0')} can't be "
              'written in XML.');
        }
        out.writeCharCode(code);
    }
  }
  return out.toString();
}

String _indent(bool indented, int level) => indented ? '\n${' ' * (level * 2)}' : '';

/// `<name>value</name>`, or `<name/>` for a value without contents.
String _writeXmlElement(String name, Asn1Element e, bool indented, int level) {
  final (contents, nested) = _writeXmlValue(e, indented, level + 1);
  if (contents.isEmpty) {
    return '<$name/>';
  }
  return '<$name>$contents${nested ? _indent(indented, level) : ''}</$name>';
}

/// The contents of an element, and whether they are elements on lines of their own.
(String, bool) _writeXmlValue(Asn1Element e, bool indented, int level) {
  switch (e.kind) {
    case Asn1TypeKind.sequence || Asn1TypeKind.set:
      return _writeXmlFields(e, indented, level);
    case Asn1TypeKind.sequenceOf || Asn1TypeKind.setOf:
      return _writeXmlItems(e, indented, level);
    case Asn1TypeKind.boolean:
      return (e.boolean ? '<true/>' : '<false/>', false);
    case Asn1TypeKind.integer || Asn1TypeKind.enumerated:
      // A named number or an item, as an empty element (X.680 19.9); any other value as a
      // number.
      final named = e.namedValue;
      return (named != null ? '<$named/>' : _integerText(e), false);
    case Asn1TypeKind.asn1Null:
      return ('', false);
    case Asn1TypeKind.real:
      return (_writeXmlReal(e.real), false);
    case Asn1TypeKind.bitString:
      return (e.bits.toString(), false);
    case Asn1TypeKind.objectIdentifier || Asn1TypeKind.relativeOid:
      return (e.objectIdentifier, false);
    case Asn1TypeKind.characterString || Asn1TypeKind.time:
      return (_xmlText(e.text), false);
    default:
      return _writeXmlOther(e, indented, level);
  }
}

/// The components of a SEQUENCE or SET, each as an element on its line.
(String, bool) _writeXmlFields(Asn1Element e, bool indented, int level) {
  final out = StringBuffer();
  var any = false;
  for (final field in e.fields) {
    if (field.isDefault) {
      continue;
    }
    out
      ..write(_indent(indented, level))
      ..write(_writeXmlElement(_xmlNameOfNamed(field.name, field.type), field, indented, level));
    any = true;
  }
  return (out.toString(), any);
}

/// The items of a SEQUENCE OF or SET OF, each on its line.
(String, bool) _writeXmlItems(Asn1Element e, bool indented, int level) {
  final list = e.definition;
  final own = _itemIsItsOwnElement(list?.elementType);
  final itemName = list?.elementName;
  final out = StringBuffer();
  for (final item in e.items) {
    // The alternative of a CHOICE starts its own line.
    if (!(own && item.kind == Asn1TypeKind.choice)) {
      out.write(_indent(indented, level));
    }
    if (own && item.kind == Asn1TypeKind.asn1Null) {
      out.write('<NULL/>'); // alone, a NULL has no contents to stand for it
    } else if (own) {
      out.write(_writeXmlValue(item, indented, level).$1);
    } else {
      out.write(_writeXmlElement(itemName ?? _xmlNameOf(item.type), item, indented, level));
    }
  }
  return (out.toString(), e.items.isNotEmpty);
}

/// A REAL: a number, or the empty element of a special value.
String _writeXmlReal(double real) {
  if (real.isNaN) {
    return '<NOT-A-NUMBER/>';
  }
  if (real == double.infinity) {
    return '<PLUS-INFINITY/>';
  }
  if (real == double.negativeInfinity) {
    return '<MINUS-INFINITY/>';
  }
  return real == 0 && real.isNegative ? '-0' : _realText(real);
}

/// The contents of a CHOICE, of an OCTET STRING and of a value whose type the schema doesn't say.
(String, bool) _writeXmlOther(Asn1Element e, bool indented, int level) {
  final choice = e.choice;
  final chosen = e.chosen;
  final defined = e.definedValue;
  if (e.kind == Asn1TypeKind.choice && choice != null && chosen != null) {
    return (
      _indent(indented, level) +
          _writeXmlElement(_xmlNameOfNamed(choice, chosen.type), chosen, indented, level),
      true
    );
  }
  if (e.kind == Asn1TypeKind.octetString && defined == null) {
    return (_compactHex(e.bytes), false);
  }
  if ((e.kind == Asn1TypeKind.octetString ||
          e.kind == Asn1TypeKind.any ||
          e.kind == Asn1TypeKind.openType) &&
      defined != null) {
    // OCTET STRING (CONTAINING Type), and an ANY or open type whose type was found: the value,
    // as an element.
    return (
      _indent(indented, level) +
          _writeXmlElement(_xmlNameOf(defined.type), defined, indented, level),
      true
    );
  }
  // No type to write it with: the BER encoding of the value, as hexadecimal digits.
  final node = _untypedNode(e);
  return (node == null ? '' : _compactHex(tree.encode([node], EncodingRules.ber)), false);
}

// ---------------------------------------------------------------
// From XML to the values encode takes.
// ---------------------------------------------------------------

Asn1ParseException _xmlError(_XmlElement at, String path, String message) =>
    Asn1ParseException('$path: $message (line ${at.line}, position ${at.position}).');

String _trimSpace(String text) {
  var start = 0;
  var end = text.length;
  while (start < end && _isWhiteSpace(text[start])) {
    start++;
  }
  while (end > start && _isWhiteSpace(text[end - 1])) {
    end--;
  }
  return text.substring(start, end);
}

/// The text of an element that holds no elements, without the white space around it.
String _xmlTextOf(_XmlElement element, String path, String what) {
  if (element.hasElements) {
    throw _xmlError(element, path, '$what expected, found elements');
  }
  return _trimSpace(element.value);
}

/// The single element inside an element, or null if it holds only text.
_XmlElement? _onlyChild(_XmlElement element, String path) {
  _XmlElement? only;
  for (final child in element.elements) {
    if (only != null) {
      throw _xmlError(child, path, 'one element expected, found more');
    }
    only = child;
  }
  if (only != null && element.children.any((c) => c is String && _trimSpace(c).isNotEmpty)) {
    throw _xmlError(element, path, 'an element or text expected, found both');
  }
  return only;
}

Uint8List _xmlHex(_XmlElement element, String path) {
  // The digits, without the white space among them: in one pass over the text.
  final text = _xmlTextOf(element, path, 'hexadecimal digits');
  final bytes = Uint8List(text.length ~/ 2);
  var digits = 0;
  var high = 0;
  var valid = true;
  for (var i = 0; i < text.length; i++) {
    final c = text.codeUnitAt(i);
    if ((c <= 0x20 || c >= 0x80) && _isWhiteSpace(text[i])) {
      continue;
    }
    final digit = _hexDigitValue(c);
    valid = valid && digit >= 0;
    if (digits.isEven) {
      high = digit;
    } else {
      bytes[digits >> 1] = (high << 4) | (digit & 0xf);
    }
    digits++;
  }
  if (digits.isOdd) {
    throw _xmlError(element, path, 'an even number of hexadecimal digits expected');
  }
  if (!valid) {
    throw _xmlError(element, path, 'hexadecimal digits expected');
  }
  return digits >> 1 == bytes.length ? bytes : bytes.sublist(0, digits >> 1);
}

int _digitsFrom(String text, int start) {
  var pos = start;
  while (_isDigitAt(text, pos)) {
    pos++;
  }
  return pos;
}

BigInt _xmlInteger(_XmlElement element, String text, String path) {
  // At most 4096 characters: parsing is not linear.
  final start = text.startsWith('-') || text.startsWith('+') ? 1 : 0;
  if (text.isEmpty ||
      text.length > _maxIntegerText ||
      start == text.length ||
      _digitsFrom(text, start) != text.length) {
    throw _xmlError(element, path, 'an integer expected');
  }
  return BigInt.parse(text);
}

/// A number as .NET reads one: a sign, digits with a point, an exponent. Null if it is not one.
double? _xmlNumber(String text) {
  if (text == 'Infinity' || text == '+Infinity') {
    return double.infinity;
  }
  if (text == '-Infinity') {
    return double.negativeInfinity;
  }
  var pos = text.startsWith('-') || text.startsWith('+') ? 1 : 0;
  final whole = _digitsFrom(text, pos);
  var digits = whole - pos;
  pos = whole;
  if (_xmlCharAt(text, pos) == '.') {
    final fraction = _digitsFrom(text, pos + 1);
    digits += fraction - pos - 1;
    pos = fraction;
  }
  if (digits == 0) {
    return null;
  }
  if (_xmlExponentEnd(text, pos) != text.length) {
    return null;
  }
  // Forms Dart doesn't take as they are: "+1", "1.", ".5".
  var plain = text.startsWith('+') ? text.substring(1) : text;
  plain = plain.replaceFirst(RegExp(r'\.(?=[eE]|$)'), '');
  return double.tryParse(plain);
}

/// The character at a position of a text; empty after the end.
String _xmlCharAt(String text, int index) => index < text.length ? text[index] : '';

/// Where the exponent of a number ends ("e", a sign, digits), if one starts at [pos]: [pos]
/// without one, -1 for one without digits.
int _xmlExponentEnd(String text, int pos) {
  final letter = _xmlCharAt(text, pos);
  if (letter != 'e' && letter != 'E') {
    return pos;
  }
  final sign = _xmlCharAt(text, pos + 1);
  final start = sign == '-' || sign == '+' ? pos + 2 : pos + 1;
  final end = _digitsFrom(text, start);
  return end == start ? -1 : end;
}

/// The component of a SEQUENCE or SET with the given element name, or null.
Asn1Component? _xmlComponentNamed(Asn1Type t, String name) =>
    t.components.find((c) => _xmlNameOfNamed(c.name, c.type) == name);

final class _XmlToValues {
  // The SEQUENCE and SET values being read, the innermost last, each with the components read
  // so far.
  final List<_BuildFrame> _reading = [];

  /// The value encode takes for the type, from the contents of its element.
  Object? read(_XmlElement element, Asn1Type position, String path, int depth) {
    if (depth > _maxTextDepth) {
      throw _xmlError(element, path, 'more than $_maxTextDepth levels of nesting');
    }
    final t = _textTypeBehind(position, path);
    switch (t?.kind) {
      case Asn1TypeKind.sequence || Asn1TypeKind.set:
        return _fields(element, t!, path, depth);
      case Asn1TypeKind.sequenceOf || Asn1TypeKind.setOf:
        return _items(element, t!.elementType!, path, depth);
      case Asn1TypeKind.choice:
        return _alternative(element, t!, path, depth);
      case Asn1TypeKind.boolean:
        return _boolean(element, path);
      case Asn1TypeKind.integer:
        // A number, or the name of a named number as an empty element.
        final named = _onlyChild(element, path);
        return named != null ? named.name : _xmlInteger(element, _trimSpace(element.value), path);
      case Asn1TypeKind.enumerated:
        return _enumerated(element, path);
      case Asn1TypeKind.asn1Null:
        return _null(element, path);
      case Asn1TypeKind.real:
        return _real(element, path);
      case Asn1TypeKind.bitString:
        return _bits(element, path);
      case Asn1TypeKind.octetString:
        final inside = element.hasElements ? _plainContained(position) : null;
        // OCTET STRING (CONTAINING Type): the value in it, as an element.
        return inside != null
            ? _ofFound(element, inside, position, path, depth, true)
            : _xmlHex(element, path);
      case Asn1TypeKind.objectIdentifier || Asn1TypeKind.relativeOid || Asn1TypeKind.time:
        return _xmlTextOf(element, path, 'text');
      case Asn1TypeKind.characterString:
        // Every character counts, white space included.
        if (element.hasElements) {
          throw _xmlError(element, path, 'text expected, found elements');
        }
        return element.value;
      default:
        // ANY, open types, types of modules not given: the BER encoding, as hexadecimal digits.
        return _xmlHex(element, path);
    }
  }

  /// The items of a SEQUENCE OF or SET OF: the elements inside its element.
  List<Object?> _items(_XmlElement element, Asn1Type elementType, String path, int depth) {
    final own = _itemIsItsOwnElement(elementType);
    final items = <Object?>[];
    for (final child in element.elements) {
      final itemPath = '$path[${items.length}]';
      items.add(own
          ? _item(child, elementType, itemPath, depth + 1)
          : read(child, elementType, itemPath, depth + 1));
    }
    return items;
  }

  /// A CHOICE: the element of its alternative.
  Object? _alternative(_XmlElement element, Asn1Type t, String path, int depth) {
    final chosen = _onlyChild(element, path);
    if (chosen == null) {
      throw _xmlError(element, path, 'the element of an alternative expected');
    }
    return _item(chosen, t, path, depth);
  }

  /// A BOOLEAN: `<true/>` and `<false/>`; the text "true" and "false" of later editions is read
  /// too.
  bool _boolean(_XmlElement element, String path) {
    final word = _onlyChild(element, path)?.name ?? _trimSpace(element.value);
    if (word == 'true' || word == '1') {
      return true;
    }
    if (word == 'false' || word == '0') {
      return false;
    }
    throw _xmlError(element, path, '<true/> or <false/> expected');
  }

  /// An ENUMERATED: the item as an empty element, or as text; a number for an item of a later
  /// version.
  Object _enumerated(_XmlElement element, String path) {
    final item = _onlyChild(element, path)?.name ?? _trimSpace(element.value);
    return item.isNotEmpty && (_isDigit(item[0]) || item.startsWith('-'))
        ? _xmlInteger(element, item, path)
        : item;
  }

  /// A NULL: an empty element; `<NULL/>` inside it is read too.
  Object? _null(_XmlElement element, String path) {
    if (_trimSpace(element.value).isNotEmpty || element.elements.any((c) => c.name != 'NULL')) {
      throw _xmlError(element, path, 'an empty element expected');
    }
    return null;
  }

  /// A REAL: a number, or the empty element of a special value.
  double _real(_XmlElement element, String path) {
    final real = _onlyChild(element, path)?.name ?? _trimSpace(element.value);
    switch (real) {
      case 'PLUS-INFINITY' || 'INF':
        return double.infinity;
      case 'MINUS-INFINITY' || '-INF':
        return double.negativeInfinity;
      case 'NOT-A-NUMBER' || 'NaN':
        return double.nan;
      case '-0':
        return -0.0;
    }
    final number = real.length <= 400 ? _xmlNumber(real) : null;
    if (number == null) {
      throw _xmlError(element, path, 'a number expected');
    }
    return number;
  }

  /// A BIT STRING: binary digits, or the names of the bits that are set.
  Object _bits(_XmlElement element, String path) {
    if (element.hasElements) {
      // Named bits, as empty elements: the bits that are set.
      return [for (final c in element.elements) c.name];
    }
    final text = element.value;
    final bits = StringBuffer();
    for (var i = 0; i < text.length; i++) {
      final c = text[i];
      if (_isWhiteSpace(c)) {
        continue;
      }
      if (c != '0' && c != '1') {
        throw _xmlError(element, path, 'binary digits expected');
      }
      bits.write(c);
    }
    final digits = bits.toString();
    final bytes = Uint8List((digits.length + 7) >> 3);
    for (var i = 0; i < digits.length; i++) {
      if (digits[i] == '1') {
        bytes[i >> 3] |= 0x80 >> (i % 8);
      }
    }
    return BitString(bytes, bytes.length * 8 - digits.length);
  }

  Map<String, Object?> _fields(_XmlElement element, Asn1Type t, String path, int depth) {
    final fields = <String, Object?>{};
    _reading.add(_BuildFrame(t, fields));
    final fromTable = <(Asn1Component, _XmlElement)>[];
    for (final child in element.elements) {
      final name = child.name;
      final component = _xmlComponentNamed(t, name);
      if (component == null) {
        // A component of a later version of an extensible type: nothing to read it with.
        if (t.isExtensible) {
          continue;
        }
        throw _xmlError(child, path, '<${_unquoted(name)}> is not a component of $t');
      }
      if (fields.containsKey(component.name) || fromTable.any((f) => f.$1 == component)) {
        throw _xmlError(child, path, '<$name> is repeated');
      }
      if (_tableOfComponent(component.type).open != null) {
        // Its type is said by another component: read after the others.
        fromTable.add((component, child));
        continue;
      }
      fields[component.name] = read(child, component.type, '$path.$name', depth + 1);
    }
    for (final (component, child) in fromTable) {
      fields[component.name] = _fromTable(component, child, path, depth);
    }
    _reading.removeLast();
    return fields;
  }

  /// The value of a component whose type is said by another component, read after the others.
  Object? _fromTable(Asn1Component component, _XmlElement child, String path, int depth) {
    final (:open, :shape) = _tableOfComponent(component.type);
    final found = _typeFromTable(open!, (reference) => _identifyIn(_reading, reference)).type;
    final childPath = '$path.${component.name}';
    if (shape != _TableShape.items) {
      return _ofFound(
          child, found, component.type, childPath, depth + 1, shape == _TableShape.contents);
    }
    if (found == null) {
      return _ofFound(child, null, component.type, childPath, depth + 1, false);
    }
    final elementType = component.type.resolve()!.elementType!;
    final items = <Object?>[];
    for (final item in child.elements) {
      items
          .add(_ofFound(item, found, elementType, '$childPath[${items.length}]', depth + 2, false));
    }
    return items;
  }

  /// A value whose type was found: the element inside, read with that type. Without a type, or
  /// with digits in place of an element, the hexadecimal digits of an encoding, as the position
  /// says.
  Object? _ofFound(_XmlElement element, Asn1Type? found, Asn1Type position, String path, int depth,
      bool contents) {
    final inner = found != null && element.hasElements ? _onlyChild(element, path) : null;
    if (found == null || inner == null) {
      return found != null && contents
          ? _xmlHex(element, path)
          : read(element, position, path, depth);
    }
    final node = _nodeFromText(found, read(inner, found, path, depth + 1), path, 'XML');
    return contents ? tree.encode([node], EncodingRules.der) : node;
  }

  /// A value that is its own element: an item of a SEQUENCE OF BOOLEAN, ENUMERATED, NULL or
  /// CHOICE, and the alternative of a CHOICE.
  Object? _item(_XmlElement element, Asn1Type itemType, String path, int depth) {
    final t = itemType.resolve();
    final name = element.name;
    switch (t?.kind) {
      case Asn1TypeKind.boolean:
        if (name == 'true') {
          return true;
        }
        if (name == 'false') {
          return false;
        }
        throw _xmlError(element, path, '<true/> or <false/> expected');
      case Asn1TypeKind.enumerated:
        return name;
      case Asn1TypeKind.asn1Null:
        if (name != 'NULL') {
          throw _xmlError(element, path, '<NULL/> expected');
        }
        return null;
      case Asn1TypeKind.choice:
        final alternative = t!.components.find((c) => _xmlNameOfNamed(c.name, c.type) == name);
        if (alternative == null) {
          throw _xmlError(element, path, '<${_unquoted(name)}> is not an alternative of $t');
        }
        return Asn1Choice(alternative.name,
            read(element, alternative.type, '$path.${alternative.name}', depth + 1));
      default:
        return read(element, itemType, path, depth);
    }
  }
}

// ---------------------------------------------------------------
// What Asn1Schema offers.
// ---------------------------------------------------------------

String _toXml(Asn1Element element, bool indented, bool decoded) =>
    _writeText(decoded, () => _writeXmlElement(_xmlNameOf(element.type), element, indented, 0));

Asn1Element _fromXml(Asn1Schema schema, String xml, Object type, DecodeOptions options) {
  final resolved = _typeOf(schema, type);
  final root = _parseXml(xml);
  final name = _xmlNameOf(resolved);
  if (root.name != name) {
    throw _xmlError(root, name, 'element <$name> expected, found <${_unquoted(root.name)}>');
  }
  final value = _XmlToValues().read(root, resolved, name, 1);
  return _elementFromText(schema, resolved, value, options, 'XML');
}
