import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:taiwanbus_flutter/core/app_build_info.dart';
import 'package:taiwanbus_flutter/core/app_update_installer.dart';
import 'package:taiwanbus_flutter/core/app_update_service.dart';
import 'package:taiwanbus_flutter/core/models.dart';

import 'support/ios_nightly_fixture.dart' as ios;

void main() {
  List<Map<String, String>> nightlyAssets(String sha, String downloadUrl) => [
    {'name': 'YABus-nightly-$sha.apk', 'browser_download_url': downloadUrl},
    {
      'name': 'YABus-nightly-$sha-windows-x64-setup.exe',
      'browser_download_url': downloadUrl,
    },
    {
      'name': 'YABus-nightly-$sha-linux-amd64.deb',
      'browser_download_url': downloadUrl,
    },
    {
      'name': 'YABus-nightly-$sha-macos.dmg',
      'browser_download_url': downloadUrl,
    },
  ];

  group('iOS Nightly', () {
    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
    });

    Future<AppUpdateCheckResult> check(Object releases) => ios
        .service(() async => releases)
        .checkForUpdates(AppUpdateChannel.nightly);

    test(
      'skips unrelated prereleases before the official rolling entry',
      () async {
        const legacySha = 'cccccccccccccccccccccccccccccccccccccccc';
        final legacy = {
          ...ios.release,
          'tag_name': 'nightly-$legacySha',
          'body': 'legacy',
          'assets': nightlyAssets(legacySha, 'https://example.com/legacy.apk'),
        };
        for (final unrelated in [
          legacy,
          {...ios.release, 'draft': true},
          {...ios.release, 'body': null},
          {...ios.release, 'body': 1},
        ]) {
          expect((await check([unrelated])).hasUpdate, isFalse);
          final result = await check([unrelated, ios.release]);
          expect(result.update?.downloadUrl, ios.ipaUrl);
        }
        // Do not try another release when the selected rolling entry lacks an IPA.
        final missing = await check([
          {...legacy, 'body': ios.release['body']},
          ios.release,
        ]);
        expect(missing.status, AppUpdateStatus.unavailable);

        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        final android = await check([legacy, ios.release]);
        expect(android.update?.latestVersionLabel, legacySha);
      },
    );

    test(
      'hands off the exact official IPA, encoded once, never an APK',
      () async {
        final result = await check([
          {
            ...ios.release,
            'assets': [
              ...nightlyAssets(ios.latestSha, 'https://example.com'),
              ios.ipa,
            ],
          },
        ]);
        expect(result.update?.downloadUrl, ios.ipaUrl);
        expect(result.update?.packageFormat, AppUpdatePackageFormat.ipa);
        final uri = result.update?.lcSignImportUri;
        expect(
          uri.toString(),
          'loadcontroller://import?url=${Uri.encodeComponent(ios.ipaUrl)}',
        );
        expect(uri?.queryParameters, {'url': ios.ipaUrl});
        for (final platform in [
          TargetPlatform.iOS,
          TargetPlatform.android,
          TargetPlatform.macOS,
          TargetPlatform.windows,
          TargetPlatform.linux,
        ]) {
          debugDefaultTargetPlatformOverride = platform;
          final install = await createAppUpdateInstaller().installUpdate(
            result.update!,
          );
          expect(install.status, AppUpdateInstallStatus.unsupported);
          if (platform == TargetPlatform.iOS) continue;
          expect(result.update?.lcSignImportUri, isNull);
          expect((await check([ios.release])).hasUpdate, isFalse);
          final mixed = await check([
            {
              ...ios.release,
              'assets': [
                ios.ipa,
                ...nightlyAssets(ios.latestSha, 'https://example.com/other'),
              ],
            },
          ]);
          expect(mixed.update?.downloadUrl, 'https://example.com/other');
          expect(mixed.update?.lcSignImportUri, isNull);
        }
      },
    );

    test(
      'fails closed on missing, stale, duplicate, or unfinished assets',
      () async {
        for (final assets in [
          [],
          nightlyAssets(ios.latestSha, 'https://example.com/android.apk'),
          [ios.ipa, ios.ipa],
          [
            {...ios.ipa, 'state': 'starter'},
          ],
          [
            {...ios.ipa, 'size': 0},
          ],
          [
            {...ios.ipa, 'size': '1234'},
          ],
          [
            {...ios.ipa, 'name': 'YABus-nightly-${ios.currentSha}.ipa'},
          ],
          [
            {...ios.ipa, 'name': '${ios.ipaName}.zip'},
          ],
          for (final url in [
            '',
            ios.ipaUrl.replaceFirst('https:', 'http:'),
            ios.ipaUrl.replaceFirst('github.com', 'github.com.example.net'),
            ios.ipaUrl.replaceFirst('github.com', 'github.com@other.invalid'),
            ios.ipaUrl.replaceFirst('YetAnotherBusDeveloper', 'someone-else'),
            ios.ipaUrl.replaceFirst(ios.latestSha, ios.currentSha),
            '${ios.ipaUrl}?url=https://other.invalid',
            '${ios.ipaUrl}#redirect',
            'loadcontroller://import?url=${ios.ipaUrl}',
          ])
            [
              {...ios.ipa, 'browser_download_url': url},
            ],
        ]) {
          final result = await check([
            {...ios.release, 'assets': assets},
            ios.release, // Never fall through to an older matching entry.
          ]);
          expect(result.status, AppUpdateStatus.unavailable, reason: '$assets');
          expect(result.update, isNull);
        }
      },
    );

    test(
      'requires the live rolling release and handles bad API responses',
      () async {
        for (final data in [
          [
            {...ios.release, 'draft': true},
          ],
          [
            {...ios.release, 'body': 'unrelated prerelease'},
          ],
          [
            {...ios.release, 'prerelease': false},
          ],
          [
            {...ios.release, 'tag_name': 'nightly-bbbbbbb'},
          ],
          [
            {...ios.release, 'assets': 'missing'},
          ],
          {'message': 'not a release'},
        ]) {
          expect((await check(data)).status, AppUpdateStatus.unavailable);
        }
        final current = await check([
          {...ios.release, 'tag_name': 'nightly-${ios.currentSha}'},
        ]);
        expect(current.status, AppUpdateStatus.upToDate);
        expect(current.update, isNull);
      },
    );
  });

  test(
    'nightly compares normalized full SHAs and uses its release asset',
    () async {
      const currentSha = 'abcdef0123456789abcdef0123456789abcdef01';
      const latestSha = '1234567890abcdef1234567890abcdef12345678';
      const artifactUrl =
          'https://github.com/YetAnotherBusDeveloper/yetanotherbusapp/releases/download/nightly-$latestSha/YABus-nightly-$latestSha.apk';
      final service = AppUpdateService(
        buildInfo: const AppBuildInfo(
          version: '1.0.0',
          buildNumber: '1',
          gitSha: ' ABCDEF0123456789ABCDEF0123456789ABCDEF01 ',
          defaultUpdateChannel: AppUpdateChannel.nightly,
        ),
        client: MockClient((request) async {
          expect(
            request.url.path,
            '/repos/YetAnotherBusDeveloper/yetanotherbusapp/releases',
          );
          expect(request.url.queryParameters['per_page'], '30');
          expect(request.headers['cache-control'], 'no-cache');
          expect(request.headers['pragma'], 'no-cache');
          return http.Response(
            jsonEncode([
              {
                'tag_name': 'nightly-$latestSha',
                'prerelease': true,
                'body':
                    '''
<!-- YABUS_ROLLING_NIGHTLY -->

Nightly build for commit `$latestSha`.
''',
                'assets': [
                  ...nightlyAssets(
                    '1111111111111111111111111111111111111111',
                    'https://example.com/stale.apk',
                  ),
                  ...nightlyAssets(latestSha, artifactUrl),
                ],
              },
              {
                'tag_name': 'v1.0.0',
                'prerelease': false,
                'assets': [
                  {
                    'name': 'unrelated-artifact',
                    'browser_download_url': 'https://example.com/unrelated.zip',
                  },
                ],
              },
            ]),
            200,
          );
        }),
      );

      final result = await service.checkForUpdates(AppUpdateChannel.nightly);

      expect(result.hasUpdate, isTrue);
      expect(result.update?.currentVersionLabel, currentSha);
      expect(result.update?.latestVersionLabel, latestSha);
      expect(result.update?.currentDisplayLabel, 'abcdef0');
      expect(result.update?.latestDisplayLabel, '1234567');
      expect(result.update?.title, 'Nightly 更新');
      expect(result.update?.summary, 'Nightly 建置 1234567 已可下載。');
      expect(result.update?.notes, isNull);
      expect(result.update?.downloadUrl, artifactUrl);
      expect(
        result.update?.detailsUrl,
        'https://github.com/YetAnotherBusDeveloper/yetanotherbusapp/compare/$currentSha...$latestSha',
      );
    },
  );

  test(
    'nightly check reports up to date when normalized full release tag matches',
    () async {
      const sha = 'abcdef0123456789abcdef0123456789abcdef01';
      final service = AppUpdateService(
        buildInfo: const AppBuildInfo(
          version: '1.0.0',
          buildNumber: '1',
          gitSha: ' ABCDEF0123456789ABCDEF0123456789ABCDEF01 ',
          defaultUpdateChannel: AppUpdateChannel.nightly,
        ),
        client: MockClient((request) async {
          expect(
            request.url.path,
            '/repos/YetAnotherBusDeveloper/yetanotherbusapp/releases',
          );
          return http.Response(
            jsonEncode([
              {
                'tag_name': 'nightly-$sha',
                'prerelease': true,
                'assets': const [],
              },
            ]),
            200,
          );
        }),
      );

      final result = await service.checkForUpdates(AppUpdateChannel.nightly);

      expect(result.status, AppUpdateStatus.upToDate);
      expect(result.hasUpdate, isFalse);
    },
  );

  test('nightly ignores pre-releases without a full commit tag', () async {
    final service = AppUpdateService(
      buildInfo: const AppBuildInfo(
        version: '1.0.0',
        buildNumber: '1',
        gitSha: 'abcdef0123456789abcdef0123456789abcdef01',
        defaultUpdateChannel: AppUpdateChannel.nightly,
      ),
      client: MockClient((request) async {
        return http.Response(
          jsonEncode([
            {
              'tag_name': 'nightly-main',
              'prerelease': true,
              'assets': const [],
            },
          ]),
          200,
        );
      }),
    );

    final result = await service.checkForUpdates(AppUpdateChannel.nightly);

    expect(result.status, AppUpdateStatus.unavailable);
  });

  test('nightly rejects assets that belong to another commit', () async {
    const currentSha = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    const latestSha = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
    final service = AppUpdateService(
      buildInfo: const AppBuildInfo(
        version: '1.0.0',
        buildNumber: '1',
        gitSha: currentSha,
        defaultUpdateChannel: AppUpdateChannel.nightly,
      ),
      client: MockClient((request) async {
        return http.Response(
          jsonEncode([
            {
              'tag_name': 'nightly-$latestSha',
              'prerelease': true,
              'assets': nightlyAssets(
                currentSha,
                'https://example.com/stale.apk',
              ),
            },
          ]),
          200,
        );
      }),
    );

    final result = await service.checkForUpdates(AppUpdateChannel.nightly);

    expect(result.status, AppUpdateStatus.unavailable);
    expect(result.hasUpdate, isFalse);
    expect(result.update, isNull);
  });

  test('nightly rejects missing or blank platform assets', () async {
    const currentSha = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    const latestSha = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
    final invalidAssetSets = <List<Map<String, String>>>[
      const [],
      nightlyAssets(latestSha, ''),
    ];

    for (final assets in invalidAssetSets) {
      final service = AppUpdateService(
        buildInfo: const AppBuildInfo(
          version: '1.0.0',
          buildNumber: '1',
          gitSha: currentSha,
          defaultUpdateChannel: AppUpdateChannel.nightly,
        ),
        client: MockClient((request) async {
          return http.Response(
            jsonEncode([
              {
                'tag_name': 'nightly-$latestSha',
                'prerelease': true,
                'assets': assets,
              },
            ]),
            200,
          );
        }),
      );

      final result = await service.checkForUpdates(AppUpdateChannel.nightly);

      expect(result.status, AppUpdateStatus.unavailable);
      expect(result.hasUpdate, isFalse);
      expect(result.update, isNull);
    }
  });

  test('release check strips generated download table from notes', () async {
    final service = AppUpdateService(
      buildInfo: const AppBuildInfo(
        version: '1.0.0',
        buildNumber: '1',
        gitSha: 'abc1234',
        defaultUpdateChannel: AppUpdateChannel.release,
      ),
      client: MockClient((request) async {
        expect(request.url.path, contains('/releases/latest'));
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'tag_name': '1.1.0',
              'html_url':
                  'https://github.com/YetAnotherBusDeveloper/yetanotherbusapp/releases/tag/1.1.0',
              'body': '''
## YABus 1.1.0

修正背景乘車提醒更新流程。

<!-- YABUS_RELEASE_DOWNLOAD_TABLE_START -->

## Downloads

| Platform | Package | Download |
| --- | --- | --- |
| Android | APK | [download](https://example.com/app.apk) |

<!-- YABUS_RELEASE_DOWNLOAD_TABLE_END -->
''',
              'assets': [
                {
                  'name': 'YABus-1.1.0.apk',
                  'browser_download_url': 'https://example.com/YABus-1.1.0.apk',
                },
              ],
            }),
          ),
          200,
        );
      }),
    );

    final result = await service.checkForUpdates(AppUpdateChannel.release);

    expect(result.hasUpdate, isTrue);
    expect(result.update?.summary, 'YABus 1.1.0');
    expect(result.update?.currentDisplayLabel, '1.0.0');
    expect(result.update?.latestDisplayLabel, '1.1.0');
    expect(result.update?.notes, contains('修正背景乘車提醒更新流程。'));
    expect(result.update?.notes, isNot(contains('## Downloads')));
    expect(
      result.update?.notes,
      isNot(contains('YABUS_RELEASE_DOWNLOAD_TABLE_START')),
    );
  });
}
