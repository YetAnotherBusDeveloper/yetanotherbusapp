import 'package:flutter/widgets.dart';

/// Only call in a post-frame callback on a mounted, bounded pack subtree.
/// Child build errors are not caught by a try/catch around a parent's build.
bool packFrameHealthy(BuildContext context) {
  var healthy = true;
  void visit(Element child) {
    if (!healthy) return;
    if (child.widget is ErrorWidget) {
      healthy = false;
    } else {
      child.visitChildElements(visit);
    }
  }

  context.visitChildElements(visit);
  return healthy;
}
