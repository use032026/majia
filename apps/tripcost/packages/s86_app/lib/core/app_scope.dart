import 'package:flutter/material.dart';
import 'app_state.dart';

class AppScope extends InheritedNotifier<AppState> {
  const AppScope({
    super.key,
    required AppState state,
    required super.child,
    this.pageRoutes,
  }) : super(notifier: state);

  final RouteObserver<PageRoute<dynamic>>? pageRoutes;

  static AppState of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, '页面必须放在 AppScope 内');
    return scope!.notifier!;
  }

  static RouteObserver<PageRoute<dynamic>>? pageRoutesOf(
    BuildContext context,
  ) => context.dependOnInheritedWidgetOfExactType<AppScope>()?.pageRoutes;

  @override
  bool updateShouldNotify(AppScope oldWidget) =>
      super.updateShouldNotify(oldWidget) || pageRoutes != oldWidget.pageRoutes;
}
