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
                    jsonEncode({
                      'tag_name': placeholder,
                      'name': 'Proxly 26.11.2（测试版）',
                      'assets': [
                        {
                          'name': 'Proxly-$package-$assetVersion.$extension',
                          'browser_download_url': url,
                          'digest': 'sha256:${'a' * 64}',
                        }
                      ],
                    }),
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
                expect(
                    request.url.path, '/repos/CanMoqiu/proxly/releases/latest');
                // An iOS-only release must still be detectable without an APK asset.
                final ext = platform == TargetPlatform.iOS ? 'ipa' : 'apk';
                return http.Response(
                    jsonEncode({
                      'tag_name': 'v27.4.0',
                      'body': 'Updates',
                      'assets': [
                        {
                          'name': 'Proxly-mobile-27.4.$ext',
                          'browser_download_url':
                              'https://github.com/CanMoqiu/proxly/releases/download/v27.4.0/app.$ext',
                          'digest': 'sha256:${'a' * 64}',
                        }
                      ],
                    }),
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
      expect(prefs.getInt('last_update_check'), isNull);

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
                    '{"tag_name":"v27.4.0","assets":[{"name":"Proxly-Android-27.4.apk",'
                    '"browser_download_url":"https://example.com/update.apk"}]}',
                    200),
                _ => http.Response('{"tag_name":"v27.3.2"}', 200),
              };
            }));
  });
}
