import 'package:flutter/widgets.dart';

/// Pops [route] only while it is the top route. A second click on a dialog's
/// save button, while the first save still ran, used to pop the page under
/// the dialog and leave the window black.
bool closeIfCurrent<T>(NavigatorState nav, Route<dynamic>? route, [T? result]) {
  if (route == null || !nav.mounted) return false;
  if (!route.isCurrent) return false;
  nav.pop(result);
  return true;
}
