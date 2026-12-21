import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mjolnir/services/process_runner.dart';

void main() {
  test('caps output and keeps exit status', () async {
    final result = await runProcess('/bin/sh', [
      '-c',
      "printf 'hello'; printf 'problem' >&2; exit 3",
    ], timeout: const Duration(seconds: 2));
    expect(result.exitCode, 3);
    expect(result.stdout, 'hello');
    expect(result.stderr, 'problem');
  });

  test('kills a timed-out child instead of leaving it running', () async {
    int? pid;
    await expectLater(
      runProcess(
        '/bin/sh',
        ['-c', 'exec sleep 30'],
        timeout: const Duration(milliseconds: 300),
        onStarted: (value) => pid = value,
      ),
      throwsA(isA<TimeoutException>()),
    );
    expect(pid, isNotNull);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final alive = await Process.run('/bin/kill', ['-0', '$pid']);
    expect(alive.exitCode, isNot(0));
  });
}
