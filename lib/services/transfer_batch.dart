/// Processes a selection with bounded concurrency, without creating one ADB
/// process for every selected file at once. Each operation owns its error and
/// staging cleanup; callers report the aggregate result.
Future<void> runTransferBatch<T>(
  List<T> items,
  Future<void> Function(T) transfer, {
  int concurrency = 2,
}) async {
  assert(concurrency > 0);
  var next = 0;
  Future<void> worker() async {
    while (next < items.length) {
      final item = items[next++];
      await transfer(item);
    }
  }

  await Future.wait(
    List.generate(
      items.length < concurrency ? items.length : concurrency,
      (_) => worker(),
    ),
  );
}
