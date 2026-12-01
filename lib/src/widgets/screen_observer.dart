import 'package:flutter/widgets.dart';

import '../client.dart';

/// Report every named route as a screen, for in-app messages that wait for one.
///
/// ```dart
/// MaterialApp(navigatorObservers: [EsendPulseScreenObserver()])
/// ```
///
/// Routes without a name are skipped; call `screenViewed` yourself for those,
/// with the same name the campaign uses.
class EsendPulseScreenObserver extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => _report(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) => _report(newRoute);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _report(previousRoute);

  void _report(Route<dynamic>? route) {
    if (route is! PageRoute) return;
    final name = route.settings.name;
    if (name != null && name.isNotEmpty) EsendPulse.maybeInstance?.screenViewed(name);
  }
}
