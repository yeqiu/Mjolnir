import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Runs a process while draining both output pipes and guarantees that a
/// timed-out direct child is terminated instead of continuing in the background.
Future<ProcessResult> runProcess(
  String executable,
  List<String> arguments, {
  Duration? timeout,
  Map<String, String>? environment,
  bool includeParentEnvironment = true,
  String? workingDirectory,
  void Function(int pid)? onStarted,
}) async {
  final process = await Process.start(
    executable,
    arguments,
    environment: environment,
    includeParentEnvironment: includeParentEnvironment,
    workingDirectory: workingDirectory,
  );

  onStarted?.call(process.pid);

  final stdoutBuffer = StringBuffer();
  final stderrBuffer = StringBuffer();
  const decoder = Utf8Decoder(allowMalformed: true);
  final stdoutDone = process.stdout
      .transform(decoder)
      .listen(stdoutBuffer.write)
      .asFuture<void>();
  final stderrDone = process.stderr
      .transform(decoder)
      .listen(stderrBuffer.write)
      .asFuture<void>();

  var timedOut = false;
  int exitCode;
  if (timeout == null) {
    exitCode = await process.exitCode;
  } else {
    try {
      exitCode = await process.exitCode.timeout(timeout);
    } on TimeoutException {
      timedOut = true;
      process.kill(ProcessSignal.sigterm);
      try {
        exitCode = await process.exitCode.timeout(const Duration(seconds: 2));
      } on TimeoutException {
        process.kill(ProcessSignal.sigkill);
        exitCode = await process.exitCode.timeout(
          const Duration(seconds: 2),
          onTimeout: () => -1,
        );
      }
    }
  }

  // A terminated process closes its pipes. Bound this wait defensively so a
  // misbehaving child cannot keep the caller stuck forever after exit.
  await Future.wait([
    stdoutDone.timeout(const Duration(seconds: 2), onTimeout: () {}),
    stderrDone.timeout(const Duration(seconds: 2), onTimeout: () {}),
  ]);

  if (timedOut) {
    throw TimeoutException('进程执行超时：$executable', timeout);
  }
  return ProcessResult(
    process.pid,
    exitCode,
    stdoutBuffer.toString(),
    stderrBuffer.toString(),
  );
}
