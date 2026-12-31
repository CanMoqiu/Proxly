import 'package:proxly/core/files/cache_guard.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:proxly/services/startup_cache_maintenance.dart';

class _Storage extends PlatformWebStorageManager {
  _Storage()
      : super.implementation(const PlatformWebStorageManagerCreationParams());
  Set<WebsiteDataType>? removed;
  DateTime? since;

  @override
  Future<void> removeDataModifiedSince(
      {required Set<WebsiteDataType> dataTypes, required DateTime date}) async {
    removed = dataTypes;
    since = date;
  }
}

class _WebPlatform extends InAppWebViewPlatform {
  final storage = _Storage();
  @override
  PlatformWebStorageManager createPlatformWebStorageManager(
          PlatformWebStorageManagerCreationParams params) =>
      storage;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({
      'http_cache_cleaned_version': '26.8.1+36',
    });
    PackageInfo.setMockInitialValues(
        appName: 'Proxly',
        packageName: 'top.canmoqiu.proxly',
        version: '26.8.2',
        buildNumber: '37',
        buildSignature: '');
  });
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('first use and old timestamps never cause a periodic purge', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    var calls = 0;
    for (final initial in [
      <String, Object>{},
      {'http_cache_cleaned_version': '26.8.2+37', 'http_cache_cleaned_at': 1},
    ]) {
      SharedPreferences.setMockInitialValues(initial);
      final maintenance = StartupCacheMaintenance(
        cleanupTransfers: () async {},
        clearHttpCache: () async {
          calls++;
        },
      );
      await maintenance.prepareWebView();
      await maintenance.cleanFiles();
      await maintenance.prepareWebView();
      expect(calls, 0);
    }
  });

  test('app, build and panel changes clear once, including in-process updates',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    var calls = 0;
    final maintenance = StartupCacheMaintenance(clearHttpCache: () async {
      calls++;
    });
    await maintenance.prepareWebView();
    await maintenance.prepareWebView();
    expect(calls, 1);
    PackageInfo.setMockInitialValues(
        appName: 'Proxly',
        packageName: 'top.canmoqiu.proxly',
        version: '26.8.2',
        buildNumber: '38',
        buildSignature: '');
    await maintenance.prepareWebView();
    expect(calls, 2);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('webpanel_version', 'v4.0.0');
    await maintenance.prepareWebView();
    await maintenance.prepareWebView();
    expect(calls, 3);
    await prefs.remove('webpanel_version');
    await maintenance.prepareWebView();
    expect(calls, 4);
  });

  test('install before first WebView clears once and preserves website state',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    SharedPreferences.setMockInitialValues({
      'webpanel_version': 'v4.0.0',
      'panel_previous_ports_proxy': <String>['51001'],
      'webpanel_localstorage': '{"theme":"dark"}',
    });
    var calls = 0;
    final maintenance = StartupCacheMaintenance(
      clearHttpCache: () async {
        calls++;
      },
    );
    await maintenance.panelInstalled();
    await maintenance.prepareWebView();
    expect(calls, 1);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('panel_previous_ports_proxy'), ['51001']);
    expect(prefs.getString('webpanel_localstorage'), '{"theme":"dark"}');
  });

  test('failed HTTP cleanup is retried without clearing user preferences',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('webpanel_localstorage', '{"theme":"dark"}');
    await StartupCacheMaintenance(
            clearHttpCache: () async => throw StateError('unavailable'))
        .prepareWebView();
    expect(prefs.getString('http_cache_cleaned_version'), '26.8.1+36');
    var retried = false;
    await StartupCacheMaintenance(clearHttpCache: () async {
      retried = true;
    }).prepareWebView();
    expect(retried, isTrue);
    expect(prefs.getString('webpanel_localstorage'), '{"theme":"dark"}');
  });

  test('iOS removes only HTTP caches and never invokes APK cleanup', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final previous = InAppWebViewPlatform.instance;
    final platform = _WebPlatform();
    InAppWebViewPlatform.instance = platform;
    if (previous != null) {
      addTearDown(() => InAppWebViewPlatform.instance = previous);
    }
    var apkCalls = 0;
    final maintenance = StartupCacheMaintenance(
        cleanupApk: () async {
          apkCalls++;
        },
        cleanupPanel: () async {});
    await maintenance.cleanFiles();
    await maintenance.prepareWebView();
    expect(apkCalls, 0);
    expect(platform.storage.removed, {
      WebsiteDataType.WKWebsiteDataTypeMemoryCache,
      WebsiteDataType.WKWebsiteDataTypeDiskCache,
    });
    expect(platform.storage.since?.millisecondsSinceEpoch, 0);
  });

  test('one Android cleanup failure does not skip the other cleanup', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    var cacheCalls = 0;
    final maintenance = StartupCacheMaintenance(
      cleanupTransfers: () async => throw StateError('unavailable'),
      cleanupPanel: () async {},
      clearHttpCache: () async {
        cacheCalls++;
      },
    );
    await maintenance.cleanFiles();
    expect(cacheCalls, 0);
    await maintenance.prepareWebView();
    expect(cacheCalls, 1);
  });

  test('both WebViews await the same cache check for the current launch',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final pending = Completer<void>();
    var cleared = 0;
    final maintenance = StartupCacheMaintenance(clearHttpCache: () {
      cleared++;
      return pending.future;
    });
    final proxy = maintenance.prepareWebView();
    final connections = maintenance.prepareWebView();
    expect(connections, same(proxy));
    pending.complete();
    await Future.wait([proxy, connections]);
    await maintenance.prepareWebView();
    expect(cleared, 1);
  });

  test(
      'manual HTTP cleanup shares active work and records the current versions',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final pending = Completer<void>();
    var calls = 0;
    final maintenance = StartupCacheMaintenance(
      clearHttpCache: () {
        calls++;
        return pending.future;
      },
    );
    final first = maintenance.clearPanelHttpCache();
    final second = maintenance.clearPanelHttpCache();
    expect(second, same(first));
    pending.complete();
    await first;
    await maintenance.prepareWebView();
    expect(calls, 1);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('http_cache_cleaned_version'),
        startsWith('26.8.2+37|'));
  });

  test('automatic file maintenance only removes transient transfers', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    var apkCalls = 0;
    var transferCalls = 0;
    var webCalls = 0;
    final maintenance = StartupCacheMaintenance(
      cleanupApk: () async {
        apkCalls++;
      },
      cleanupTransfers: () async {
        transferCalls++;
      },
      clearHttpCache: () async {
        webCalls++;
      },
    );
    await maintenance.setAutomaticWebCacheCleanup(false);
    await maintenance.setAutomaticTemporaryFileCleanup(false);
    await maintenance.cleanFiles();
    await maintenance.prepareWebView();
    expect([apkCalls, transferCalls, webCalls], [0, 0, 0]);
    await maintenance.clearPanelHttpCache();
    expect(webCalls, 1);
    await maintenance.setAutomaticTemporaryFileCleanup(true);
    await maintenance.cleanFiles();
    expect([apkCalls, transferCalls, webCalls], [0, 1, 1]);
  });

  test('busy caches are preserved and reported to the manual caller', () async {
    final guard = CacheGuard();
    await guard.use(() async {
      await expectLater(
          PartialCleanup.track(() => guard.clear(() async => fail('busy'))),
          throwsA(isA<PartialCleanup>()));
    });
  });

  testWidgets('manual timeout retains the cleanup lock until completion',
      (tester) async {
    final pending = Completer<void>();
    var calls = 0;
    final maintenance = StartupCacheMaintenance(
        cleanupPanelData: () async {
          calls++;
          await pending.future;
        },
        cleanupTransfers: () async {},
        cleanupDemo: () async {},
        cleanupPanel: () async {},
        cleanupApk: () async {},
        cleanupIpaStaging: () async {},
        clearHttpCache: () async {});
    final failure = expectLater(
        maintenance.clearManualCache(), throwsA(isA<PartialCleanup>()));
    await tester.pump(const Duration(seconds: 21));
    await failure;
    final retry = maintenance.clearManualCache();
    expect(calls, 1);
    pending.complete();
    await tester.pump();
    await retry;
  });

  testWidgets('late completion refreshes the estimate without a retry',
      (tester) async {
    final pending = Completer<void>();
    final maintenance = StartupCacheMaintenance(
        cleanupPanelData: () => pending.future,
        cleanupTransfers: () async {},
        cleanupDemo: () async {},
        cleanupPanel: () async {},
        cleanupApk: () async {},
        cleanupIpaStaging: () async {},
        clearHttpCache: () async {});
    final failure = expectLater(
        maintenance.clearManualCache(), throwsA(isA<PartialCleanup>()));
    await tester.pump(const Duration(seconds: 21));
    await failure;
    final before = maintenance.revision.value;
    pending.complete();
    await tester.pump();
    expect(maintenance.revision.value, before + 1);
  });

  test('manual and automatic jobs share work and recover after failure',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final pending = Completer<void>();
    final started = Completer<void>();
    var transfers = 0;
    var attempts = 0;
    var apks = 0;
    var demos = 0;
    var panelData = 0;
    final maintenance = StartupCacheMaintenance(
      cleanupTransfers: () async {
        if (++transfers == 1) started.complete();
        await pending.future;
      },
      cleanupPanel: () {
        if (++attempts == 1) throw StateError('panel');
        return Future.value();
      },
      cleanupApk: () async {
        apks++;
      },
      cleanupPanelData: () async {
        panelData++;
      },
      cleanupDemo: () async {
        demos++;
      },
      clearHttpCache: () async {},
    );
    final automatic = maintenance.cleanFiles();
    expect(maintenance.cleanFiles(), same(automatic));
    await started.future;
    expect([attempts, apks, demos, panelData], [0, 0, 0, 0]);
    final manual = maintenance.clearManualCache();
    expect(maintenance.clearManualCache(), same(manual));
    final failure = expectLater(manual, throwsStateError);
    pending.complete();
    await automatic;
    await failure;
    expect([transfers, attempts, apks, demos], [1, 1, 1, 1]);
    await maintenance.clearManualCache();
    expect([transfers, attempts, apks, demos, panelData], [2, 2, 2, 2, 2]);
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('$platform slow cache plugin cannot indefinitely block startup',
        (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      final pending = Completer<void>();
      var finished = false;
      final run = StartupCacheMaintenance(clearHttpCache: () => pending.future)
          .prepareWebView()
          .then((_) => finished = true);
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(finished, isTrue);
      pending.complete();
      await run;
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
