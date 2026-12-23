// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

part of 'tree.dart';

// What the other libraries of the package need of this one. Not part of the API: miniber.dart
// doesn't export these names.

/// The contents of an INTEGER.
Uint8List integerContents(BigInt value) => _integerContents(value);

/// The order of two encodings in a SET OF (X.690 11.6).
int compareEncodings(Uint8List a, Uint8List b) => _compareEncodings(a, b);

/// The order of two nodes in a SET (X.690 10.3).
int compareTags(Node a, Node b) => _compareTags(a, b);

/// What DER or CER ask of the contents of a node.
void checkContents(Node node, EncodingRules rules, Uint8List data, int baseOffset) =>
    _checkContents(node, rules, data, baseOffset);

/// The rules the options ask for, if any.
EncodingRules? rulesFromOptions(DecodeOptions options) => _rulesFromOptions(options);

/// The nodes in the contents of a node already read, within the limits of the whole: [depth] is
/// the nesting level of the nodes read, and [counter] holds the number of nodes read so far, and
/// then with those read here.
Nodes readContents(Uint8List data, int baseOffset, DecodeOptions options, int maxDepth,
        int maxNodes, int depth, List<int> counter) =>
    _readNodes(data, 0, data.length, baseOffset, options, maxDepth, maxNodes, depth, counter);

/// True if an error says that the data is beyond the nesting depth or the number of nodes of
/// the call.
bool isLimitExceeded(Object error) => error is _LimitExceeded;

/// The error of data beyond a limit of the call, with other words: it stays one.
Asn1ParseException limitExceeded(String message, Object cause) =>
    _LimitExceeded(message, cause: cause);

/// The largest number of digits of an arc of an OBJECT IDENTIFIER (those of 2^448 - 1).
const int maxOidArcDigits = _maxOidArcDigits;
