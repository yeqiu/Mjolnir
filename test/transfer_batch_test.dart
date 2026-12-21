import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mjolnir/services/transfer_batch.dart';

void main() {
  test('file batch starts two workers and never exceeds the bound', () async {
    final pending = List.generate(4, (_) => Completer<void>());
    final started = <int>[];
    final batch = runTransferBatch([0, 1, 2, 3], (item) async {
      started.add(item);
      await pending[item].future;
    });
    expect(started, [0, 1]);
    pending[1].complete();
    await Future<void>.delayed(Duration.zero);
    expect(started, [0, 1, 2]);
    pending[0].complete();
    await Future<void>.delayed(Duration.zero);
    expect(started, [0, 1, 2, 3]);
    pending[2].complete();
    pending[3].complete();
    await batch;
  });
}
