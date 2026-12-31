import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:proxly/services/update_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('APK selection follows the running ABI, independent of asset order', () {
    final arm = UpdateInfo(tag: 'v27.4.0', apkUrl: 'arm', sha256: 'a' * 64);
    final x64 = UpdateInfo(tag: 'v27.4.0', apkUrl: 'x64', sha256: 'a' * 64);
    final universal =
        UpdateInfo(tag: 'v27.4.0', apkUrl: 'universal', sha256: 'a' * 64);
    final assets = {
      'Proxly-Android-x86_64-27.4.apk': x64,
      'Proxly-Android-27.4.apk': universal,
      'Proxly-Android-arm64-v8a-27.4.apk': arm,
    };
    expect(UpdateService.selectAndroidAsset(assets, '27.4', 'arm64-v8a'), arm);
    expect(
        UpdateService.selectAndroidAsset(assets, '27.4', 'x86_64',
            placeholder: true),
        x64);
    assets['Proxly-Android-arm64-v8a-27.4.apk'] =
        const UpdateInfo(tag: 'v27.4.0', apkUrl: 'arm');
    expect(UpdateService.selectAndroidAsset(assets, '27.4', 'arm64-v8a'),
        universal);
    assets.remove('Proxly-Android-arm64-v8a-27.4.apk');
    expect(UpdateService.selectAndroidAsset(assets, '27.4', 'arm64-v8a'),
        universal);
    assets.remove('Proxly-Android-27.4.apk');
    expect(
        UpdateService.selectAndroidAsset(assets, '27.4', 'arm64-v8a'), isNull);
    expect(
        UpdateService.selectAndroidAsset(
            {'app-release-unsigned.apk': arm}, '27.4', 'arm64-v8a'),
        isNull);
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
        appName: 'Proxly',
        packageName: 'top.canmoqiu.proxly',
        version: '27.3.2',
        buildNumber: '35',
        buildSignature: '');
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    UpdateService.instance.availableUpdate.value = null;
  });

  Map<String, Object> release(String tag,
          {String ext = 'apk', bool draft = false}) =>
      {
        'tag_name': tag,
        'draft': draft,
        'assets': [
          {
            'name': 'app.$ext',
            'digest': 'sha256:${'a' * 64}',
            'browser_download_url':
                'https://github.com/CanMoqiu/Proxly/releases/download/$tag/app.$ext'
          }
        ]
      };

  test('iOS ignores unrelated IPA assets even if there is only one', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    await http.runWithClient(() async {
      expect(
          await UpdateService.instance.checkForUpdate(silent: false), isNull);
    },
        () => MockClient((_) async =>
            http.Response(jsonEncode([release('v27.4.0', ext: 'ipa')]), 200)));
  });

  test('channels scan all pages by numeric version and isolate reminders',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final service = UpdateService.instance;
    expect(await service.channel(), UpdateChannel.stable);
    await service.setChannel(UpdateChannel.beta);
    var requests = 0;
    var stableOnly = false;
    await http.runWithClient(() async {
      final beta = await service.checkForUpdate(silent: true);
      expect(beta?.tag, 'v27.12.1');
      await service.skipVersion(beta!.tag);
      await service.setChannel(UpdateChannel.stable);
      expect(await service.channel(), UpdateChannel.stable);
      expect((await service.checkForUpdate(silent: true))?.tag, 'v27.10');
      await service.skipVersion('v27.10');
      await service.setChannel(UpdateChannel.beta);
      expect(await service.checkForUpdate(silent: true), isNull);
      expect(requests, 4);
      stableOnly = true;
      expect((await service.checkForUpdate(silent: false))?.tag, 'v27.10');
      expect(requests, 6);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('skipped_update_version_beta'), 'v27.12.1');
      expect(prefs.getString('skipped_update_version_stable'), 'v27.10');
    },
        () => MockClient((request) async {
              requests++;
              final first = request.url.queryParameters['page'] == '1';
              return http.Response(
                  jsonEncode(first
                      ? [
                          release('v27.9.0'),
                          release('v28.0.0', draft: true),
                          release('v30.0.0', ext: 'ipa'),
                          release('v29.0.1.2'),
                          release('bad'),
                          if (!stableOnly) release('v27.12.1'),
                        ]
                      : [release('v27.10'), release('v27.3.0')]),
                  200,
                  headers: first
                      ? {
                          'link':
                              '<https://api.github.com/repos/CanMoqiu/proxly/releases?page=2>; rel="next"'
                        }
                      : {});
            }));
  });

  test('late results cannot replace a new channel or suggest a downgrade',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final service = UpdateService.instance;
    await service.setChannel(UpdateChannel.beta);
    final started = Completer<void>();
    final old = Completer<http.Response>();
    await http.runWithClient(() async {
      final first = service.checkForUpdate(silent: true);
      await started.future;
      await service.setChannel(UpdateChannel.stable);
      expect(await service.checkForUpdate(silent: false), isNull);
      old.complete(http.Response(jsonEncode([release('v27.5.1')]), 200));
      expect(await first, isNull);
      expect(service.availableUpdate.value, isNull);
      expect(
          (await SharedPreferences.getInstance())
              .getInt('last_update_check_beta'),
          isNull);
    },
        () => MockClient((_) async {
              if (!started.isCompleted) {
                started.complete();
                return old.future;
              }
              return http.Response(
                  jsonEncode([release('v27.3.0'), release('v27.4.1')]), 200);
            }));
  });

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    test('$platform recognizes a placeholder tag with a matching release asset',
        () async {
      debugDefaultTargetPlatformOverride = platform;
      PackageInfo.setMockInitialValues(
        appName: 'Proxly',
        packageName: 'top.canmoqiu.proxly',
        version: '26.11.1',
        buildNumber: '40',
        buildSignature: '',
      );
      await UpdateService.instance.setChannel(UpdateChannel.beta);
      final isIOS = platform == TargetPlatform.iOS;
      final package = isIOS ? 'iOS' : 'Android';
      final extension = isIOS ? 'ipa' : 'apk';
      const placeholder = 'untagged-673133f04491053165ae';
      final url = 'https://github.com/CanMoqiu/Proxly/releases/download/'
          '$placeholder/Proxly-$package-26.11.2.$extension';
      var assetVersion = '26.11.1';
      await http.runWithClient(() async {
        final service = UpdateService.instance;
        expect(await service.checkForUpdate(silent: false), isNull);
        assetVersion = '26.11.2';
        final update = await service.checkForUpdate(silent: false);
        expect(update?.tag, 'v26.11.2');
        expect(isIOS ? update?.ipaUrl : update?.apkUrl, url);
        expect(update?.sha256, 'a' * 64);
        await service.skipVersion('v26.11.2');
        expect(service.availableUpdate.value, isNull);
        expect((await service.checkForUpdate(silent: false))?.tag, 'v26.11.2');
      },
          () => MockClient((_) async {
                return http.Response(
                    jsonEncode([
                      {
                        'tag_name': placeholder,
                        'name': 'Proxly 26.11.2（测试版）',
                        'assets': [
                          {
                            'name': 'Proxly-$package-$assetVersion.$extension',
                            'browser_download_url': url,
                            'digest': 'sha256:${'a' * 64}',
                          }
                        ],
                      }
                    ]),
                    200,
                    headers: {
                      'content-type': 'application/json; charset=utf-8'
                    });
              }));
    });

    test('$platform shares metadata checks, throttling, skip and opt-out',
        () async {
      debugDefaultTargetPlatformOverride = platform;
      var now = DateTime(2026, 12, 6);
      final service = UpdateService.forTesting(
        temporaryDirectory: () async => Directory.systemTemp,
        now: () => now,
      );
      addTearDown(service.availableUpdate.dispose);
      var requests = 0;
      await http.runWithClient(() async {
        final update = await service.checkForUpdate(silent: true);
        expect(update, isNotNull);
        expect(update!.tag, 'v27.4.0');
        final isIOS = platform == TargetPlatform.iOS;
        const download = 'https://github.com/CanMoqiu/proxly/releases/download/'
            'v27.4.0/app';
        expect(update.apkUrl, isIOS ? '' : '$download.apk');
        expect(update.ipaUrl, isIOS ? '$download.ipa' : '');
        expect(update.sha256, 'a' * 64);
        expect(service.availableUpdate.value, same(update));
        expect(await service.checkForUpdate(silent: true), isNull);
        expect(requests, 1);
        await service.skipVersion(update.tag);
        expect(service.availableUpdate.value, isNull);
        now = now.add(const Duration(days: 1));
        expect(await service.checkForUpdate(silent: true), isNull);
        expect(requests, 2);
        expect(service.availableUpdate.value, isNull);

        final manualUpdate = await service.checkForUpdate(silent: false);
        expect(manualUpdate?.tag, update.tag);
        expect(service.availableUpdate.value, same(manualUpdate));
        now = now.add(const Duration(days: 1));
        expect(await service.checkForUpdate(silent: true), isNull);
        expect(requests, 4);
        expect(service.availableUpdate.value, same(manualUpdate));

        await service.setAutomaticCheckEnabled(false);
        now = now.add(const Duration(days: 1));
        expect(await service.checkForUpdate(silent: true), isNull);
        expect(requests, 4);
      },
          () => MockClient((request) async {
                requests++;
                expect(request.url.host, 'api.github.com');
                expect(request.url.path, '/repos/CanMoqiu/proxly/releases');
                // An iOS-only release must still be detectable without an APK asset.
                final ext = platform == TargetPlatform.iOS ? 'ipa' : 'apk';
                return http.Response(
                    jsonEncode([
                      {
                        'tag_name': 'v27.4.0',
                        'body': 'Updates',
                        'assets': [
                          {
                            'name': ext == 'ipa'
                                ? 'Proxly-iOS-27.4.ipa'
                                : 'Proxly-mobile-27.4.apk',
                            'browser_download_url':
                                'https://github.com/CanMoqiu/proxly/releases/download/v27.4.0/app.$ext',
                            'digest': 'sha256:${'a' * 64}',
                          }
                        ],
                      }
                    ]),
                    200);
              }));
    });
  }

  test('automatic failures retry after five minutes while success lasts a day',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    var now = DateTime(2026, 12, 6);
    final service = UpdateService.forTesting(
      temporaryDirectory: () async => Directory.systemTemp,
      now: () => now,
    );
    addTearDown(service.availableUpdate.dispose);
    var requests = 0;
    await http.runWithClient(() async {
      expect(await service.checkForUpdate(silent: true), isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt('last_update_check_beta'), isNull);

      now = now.add(const Duration(minutes: 4, seconds: 59));
      expect(await service.checkForUpdate(silent: true), isNull);
      expect(requests, 1);
      await expectLater(
          service.checkForUpdate(silent: false), throwsFormatException);
      expect(requests, 2);

      now = now.add(const Duration(minutes: 4, seconds: 59));
      expect(await service.checkForUpdate(silent: true), isNull);
      expect(requests, 2);
      now = now.add(const Duration(seconds: 1));
      expect((await service.checkForUpdate(silent: true))?.tag, 'v27.4.0');
      expect(requests, 3);

      now = now.add(const Duration(hours: 23, minutes: 59, seconds: 59));
      expect(await service.checkForUpdate(silent: true), isNull);
      expect(requests, 3);
      now = now.add(const Duration(seconds: 1));
      expect(await service.checkForUpdate(silent: true), isNull);
      expect(requests, 4);
      expect(service.availableUpdate.value, isNull);
    },
        () => MockClient((_) async {
              requests++;
              return switch (requests) {
                1 => http.Response('', 503),
                2 => http.Response('{"tag_name":"malformed"}', 200),
                3 => http.Response(
                    '[{"tag_name":"v27.4.0","assets":[{"name":"Proxly-Android-27.4.apk",'
                    '"digest":"sha256:${'a' * 64}","browser_download_url":"https://github.com/CanMoqiu/Proxly/releases/download/v27.4.0/update.apk"}]}]',
                    200),
                _ => http.Response('[{"tag_name":"v27.3.2"}]', 200),
              };
            }));
  });
}
