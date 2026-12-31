import 'foreground_web_notification_stub.dart'
    if (dart.library.js_interop) 'foreground_web_notification_web.dart';

Future<void> showForegroundWebNotification({
  required String title,
  required String body,
  required String routePath,
  required void Function() onOpen,
  String? expiresAt,
}) {
  return showForegroundWebNotificationImpl(
    title: title,
    body: body,
    routePath: routePath,
    onOpen: onOpen,
    expiresAt: expiresAt,
  );
}
