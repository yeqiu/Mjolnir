import 'package:flutter/widgets.dart';

/// Invalidates route-aware widgets whenever the Navigator stack changes.
/// Desktop drop targets listen to this so a modal dialog or menu cannot leave
/// the page underneath accepting files.
class AppRouteTracker extends NavigatorObserver {
  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  void _notify() => revision.value++;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _notify();

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _notify();

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _notify();

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) =>
      _notify();

  @override
  void didChangeTop(
    Route<dynamic> topRoute,
    Route<dynamic>? previousTopRoute,
  ) => _notify();
}

final appRouteTracker = AppRouteTracker();
