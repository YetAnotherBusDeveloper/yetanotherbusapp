import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:taiwanbus_flutter/core/app_build_info.dart';
import 'package:taiwanbus_flutter/core/app_update_service.dart';
import 'package:taiwanbus_flutter/core/models.dart';

const currentSha = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const latestSha = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
const ipaName = 'YABus-nightly-$latestSha.ipa';
const ipaUrl =
    'https://github.com/YetAnotherBusDeveloper/yetanotherbusapp/'
    'releases/download/nightly-$latestSha/$ipaName';
const ipa = {
  'name': ipaName,
  'browser_download_url': ipaUrl,
  'state': 'uploaded',
  'size': 20769915,
};
const release = {
  'tag_name': 'nightly-$latestSha',
  'body': '<!-- YABUS_ROLLING_NIGHTLY -->',
  'draft': false,
  'prerelease': true,
  'assets': [ipa],
};

AppUpdateService service(Future<Object> Function() releases) =>
    AppUpdateService(
      buildInfo: const AppBuildInfo(
        version: '1.0.0',
        buildNumber: '1',
        gitSha: currentSha,
        defaultUpdateChannel: AppUpdateChannel.nightly,
      ),
      client: MockClient(
        (_) async => http.Response(jsonEncode(await releases()), 200),
      ),
    );
