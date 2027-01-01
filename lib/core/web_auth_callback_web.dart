// ignore_for_file: deprecated_member_use, avoid_web_libraries_in_flutter

import 'dart:html' as html;

import 'package:http/browser_client.dart';
import 'package:http/http.dart' as http;

import 'app_routes.dart';

// The API and Flutter Web have separate origins. Only this one request needs
// to accept the API's HttpOnly cookie for Apple's cross-site POST callback.
void enableAppleLinkCookies(http.Client client) {
  if (client is BrowserClient) client.withCredentials = true;
}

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
