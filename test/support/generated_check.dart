// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

// What the types of test/generated do, as one text: the same wherever Dart runs.

import 'dart:typed_data';

import '../generated/schema_asn1.dart';

String generatedCheck() {
  final order = Order(
      number: 7,
      customer: 'Ada',
      state: OrderState.shipped,
      pay: OrderPayCard('1234'),
      lines: [Line(item: 'pen', quantity: 12)],
      placed: DateTime.utc(2026, 3, 4, 5, 6, 7),
      serial: BigInt.one << 100,
      weight: 1.5);
  final decoded = Order.decode(order.encode());
  final back = Order.fromXmlText(Order.fromJsonText(decoded.toJsonText()).toXmlText());
  final one = One.decode(
      Uint8List.fromList([0x30, 0x09, 0x06, 0x03, 0x2A, 0x03, 0x01, 0x0C, 0x02, 0x68, 0x69]));
  return '${back.encode().join(',')} ${back.toJsonText()} ${back.serial} ${back.placed} '
      '${one.valueDecoded!.text}';
}
