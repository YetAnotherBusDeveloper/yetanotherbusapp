// ignore_for_file: deprecated_member_use, avoid_web_libraries_in_flutter

import 'dart:html' as html;

import 'app_routes.dart';

Map<String, String>? takeWebAuthCallbackPayload() {
  final uri = Uri.parse(html.window.location.href);
  final normalizedPath = uri.path.isEmpty ? '/' : uri.path;
  if (normalizedPath != AppRoutes.home &&
      normalizedPath != '/app' &&
      normalizedPath != AppRoutes.webHome) {
    return null;
  }

  final params = <String, String>{...uri.queryParameters};
  if (uri.fragment.isNotEmpty) {
    try {
      params.addAll(Uri.splitQueryString(uri.fragment));
    } catch (_) {
      return null;
    }
  }
  if (!params.containsKey('token') &&
      !params.containsKey('error') &&
      !params.containsKey('link_status')) {
    return null;
  }

  final home = normalizedPath == AppRoutes.home
      ? AppRoutes.home
      : AppRoutes.webHome;
  html.window.history.replaceState(null, 'YABus', home);
  return {'target': 'auth_callback', ...params};
}
