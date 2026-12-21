import 'package:flutter_test/flutter_test.dart';
import 'package:mjolnir/main.dart';
import 'package:material_ui/material_ui.dart' as ui;

void main() {
  test('low battery is red below 20 percent', () {
    expect(batteryColor(19), ui.Colors.red);
    expect(batteryColor(20), isNull);
    expect(batteryColor(null), isNull);
  });
}
