// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

part of 'tree.dart';

/// A list of nodes, which can't be changed: the nodes [decode] gives, and the inner nodes of a
/// node.
final class Nodes extends UnmodifiableListView<Node> {
  Nodes._(List<Node> items)
      : _items = items,
        super(items);

  /// Nodes from a list of them.
  factory Nodes.of(Iterable<Node> nodes) => Nodes._(List<Node>.of(nodes));

  final List<Node> _items;

  /// No nodes.
  static final Nodes empty = Nodes._(const <Node>[]);

  /// The nodes with a tag: of these, or with [recursive] of these and of all those inside them.
  Nodes search(Tag tag, {bool recursive = false}) =>
      _where((node) => node._tagClass == tag.tagClass && node._tagNumber == tag.number, recursive);

  /// The nodes with a tag number, of any class.
  Nodes searchNumber(int tagNumber, {bool recursive = false}) =>
      _where((node) => node._tagNumber == tagNumber, recursive);

  /// The nodes with these identifier octets.
  Nodes searchIdentifier(List<int> identifierOctets, {bool recursive = false}) => _where((node) {
        final octets = node.identifierOctets;
        return octets != null && sameBytes(octets, identifierOctets);
      }, recursive);

  Nodes _where(bool Function(Node node) wanted, bool recursive) {
    final found = <Node>[];
    for (final node in recursive ? descendants() : _items) {
      if (wanted(node)) {
        found.add(node);
      }
    }
    return Nodes._(found);
  }

  /// The first node with a tag, or null when there is none.
  Node? find(Tag tag, {bool recursive = false}) {
    for (final node in recursive ? descendants() : _items) {
      if (node._tagClass == tag.tagClass && node._tagNumber == tag.number) {
        return node;
      }
    }
    return null;
  }

  /// These nodes and all those inside them, each followed by its inner nodes.
  Iterable<Node> descendants() sync* {
    // Explicit stack: no recursion, whatever the depth.
    final lists = <List<Node>>[_items];
    final next = <int>[0];
    while (lists.isNotEmpty) {
      final items = lists.last;
      final index = next.last;
      if (index >= items.length) {
        lists.removeLast();
        next.removeLast();
        continue;
      }
      next[next.length - 1] = index + 1;
      final node = items[index];
      yield node;
      final inner = node.nodes;
      if (inner != null && inner._items.isNotEmpty) {
        lists.add(inner._items);
        next.add(0);
      }
    }
  }

  /// The node reached by taking the node at the first index, then among its inner nodes the one
  /// at the second, and so on; or null when there is no such node.
  Node? searchPath(List<int> path) {
    Node? node;
    Nodes? current = this;
    for (final index in path) {
      if (current == null || index < 0 || index >= current._items.length) {
        return null;
      }
      node = current._items[index];
      current = node.nodes;
    }
    return node;
  }

  /// These nodes encoded one after the other, with DER when no rules are given.
  Uint8List encode([EncodingRules rules = EncodingRules.der]) => _encodeAll(this, rules);
}
