import 'dart:js_interop';

import 'package:web/web.dart' as web;

Future<void> showForegroundWebNotificationImpl({
  required String title,
  required String body,
  required String routePath,
  required void Function() onOpen,
  String? expiresAt,
}) async {
  if (web.Notification.permission != 'granted') return;
  final options = web.NotificationOptions(
    body: body,
    icon: '/icons/Icon-192.png',
    tag: 'yabus-${routePath.hashCode}',
    data: {'link': routePath, 'expiresAt': expiresAt}.jsify(),
  );
  try {
    final notification = web.Notification(title, options);
    notification.onclick = ((web.Event event) {
      event.preventDefault();
      notification.close();
      web.window.focus();
      onOpen();
    }).toJS;
  } catch (_) {
    // Some mobile browsers only support persistent SW notifications.
    final worker = await web.window.navigator.serviceWorker
        .getRegistration('/firebase-cloud-messaging-push-scope')
        .toDart;
    await worker?.showNotification(title, options).toDart;
  }
}
