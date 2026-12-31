import '../core/files/cache_guard.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/files/transfer_cache.dart';
import '../features/demo/demo_loader.dart';
import '../features/web_panel/geoip_cache.dart';
import '../features/web_panel/retired_panel_cache.dart';
import 'connection_settings_store.dart';
import 'app_platform.dart';
import 'update_service.dart';
import 'web_panel_service.dart';

/// Reclaim HTTP caches without clearing cookies or persistent web storage.
class StartupCacheMaintenance {
  StartupCacheMaintenance({
    Future<void> Function()? cleanupApk,
    Future<void> Function()? cleanupTransfers,
    Future<void> Function()? cleanupDemo,
    Future<void> Function()? clearHttpCache,
    Future<void> Function()? cleanupPanel,
    Future<void> Function()? cleanupPanelData,
    Future<void> Function()? cleanupIpaStaging,
  })  : _cleanupApk = cleanupApk ?? UpdateService.instance.clearCachedApk,
        _cleanupTransfers = cleanupTransfers ?? TransferCache.clear,
        _cleanupDemo = cleanupDemo ?? DemoLoader.clearPartial,
        _clearCache = clearHttpCache ?? _clearHttpCache,
        _cleanupPanelData = cleanupPanelData ?? _clearPanelData,
        _cleanupPanel = cleanupPanel ?? WebPanelService.cleanupTemporaryFiles,
        _cleanupIpaStaging = cleanupIpaStaging ??
            UpdateService.instance.cleanupIpaTemporaryFiles;

  static final instance = StartupCacheMaintenance();
  static const _automaticWebCacheKey = 'automatic_web_cache_cleanup';
  static const _automaticTemporaryFilesKey = 'automatic_temporary_file_cleanup';

  final revision = ValueNotifier(0);
  final Future<void> Function() _cleanupTransfers;
  final Future<void> Function() _cleanupDemo;
  final Future<void> Function() _cleanupApk;
  Future<void>? _manual;
  Future<void>? _automatic;
  Future<void>? _transfers;
  final Future<void> Function() _clearCache;
  final Future<void> Function() _cleanupPanelData;
  final Future<void> Function() _cleanupPanel;
  final Future<void> Function() _cleanupIpaStaging;
  static const _versionKey = 'http_cache_cleaned_version';
  Future<void>? _webCacheCheck;
  Future<void>? _httpCleanup;

  Future<bool> automaticTemporaryFileCleanup() =>
      _enabled(_automaticTemporaryFilesKey);

  Future<void> setAutomaticWebCacheCleanup(bool enabled) =>
      _setEnabled(_automaticWebCacheKey, enabled);
  Future<void> setAutomaticTemporaryFileCleanup(bool enabled) =>
      _setEnabled(_automaticTemporaryFilesKey, enabled);

  static Future<bool> _enabled(String key) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(key) ?? true;
  }

  static Future<void> _setEnabled(String key, bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setBool(key, enabled)) {
      throw StateError('Unable to save the cache preference');
    }
  }

  Future<void> clearPanelHttpCache() {
    return _httpCleanup ??= _clearAndRecordHttpCache().whenComplete(() {
      _httpCleanup = null;
      if (_manual == null && _automatic == null) revision.value++;
    });
  }

  Future<void> _clearTransfers() => _transfers ??=
      Future.sync(_cleanupTransfers).whenComplete(() => _transfers = null);

  Future<void>? _draining;

  Future<void> clearManualCache() => _manual ??= _runManual().whenComplete(() {
        _manual = null;
        revision.value++;
      });

  Future<void> _runManual() async {
    // Native cleanup cannot be cancelled. Keep its lock after the UI deadline.
    final job = _draining ??= PartialCleanup.track(_clearAll).whenComplete(() {
      _draining = null;
      // A timed-out UI already refreshed while the native sweep was pending.
      if (_manual == null) revision.value++;
    });
    await job.timeout(const Duration(seconds: 20),
        onTimeout: () => throw PartialCleanup());
  }

  static Future<void> _clearPanelData() async {
    await Future.wait([
      GeoIpCache.instance.clear(),
      RetiredPanelCache.clear(),
      ConnectionSettingsStore.instance.clearOrphanPanelData(),
    ]);
  }

  Future<void> _clearAll() async {
    final actions = [
      clearPanelHttpCache,
      _cleanupPanel,
      _cleanupPanelData,
      _cleanupDemo,
      _clearTransfers,
      if (AppPlatform.isAndroid) _cleanupApk,
      if (AppPlatform.isIOS) _cleanupIpaStaging,
    ];
    // Launch every category even if a plugin fails synchronously.
    await Future.wait(actions.map((action) => Future.sync(action)));
  }

  Future<void> cleanFiles() {
    if (!AppPlatform.isMobile || _manual != null || _draining != null) {
      return Future.value();
    }
    return _automatic ??= _bestEffort(() async {
      if (await automaticTemporaryFileCleanup() && _manual == null) {
        await _bestEffort(_clearTransfers);
      }
    }).whenComplete(() {
      _automatic = null;
      if (_manual == null) revision.value++;
    });
  }

  Future<void> prepareWebView() {
    if (!AppPlatform.isMobile) return Future.value();
    return _webCacheCheck ??= _bestEffort(
      _checkVersions,
      timeout: const Duration(seconds: 2),
    ).whenComplete(() => _webCacheCheck = null);
  }

  Future<void> panelInstalled() async {
    if (!AppPlatform.isMobile) return;
    await _bestEffort(() async {
      // An earlier check may still be reading the pre-install version.
      await _webCacheCheck;
      await _checkVersions(panelUpdated: true);
    }, timeout: const Duration(seconds: 2));
  }

  static Future<String> _version() async {
    final info = await PackageInfo.fromPlatform();
    final panel = await WebPanelService.getInstalledVersion() ??
        WebPanelService.builtinVersion;
    return '${info.version}+${info.buildNumber}|$panel';
  }

  Future<void> _checkVersions({bool panelUpdated = false}) async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_automaticWebCacheKey) == false) return;
    final version = await _version();
    final previous = prefs.getString(_versionKey);
    if (previous == version) return;
    // First use and legacy app-only markers establish the panel baseline.
    if (!panelUpdated &&
        (previous == null || previous == version.split('|').first)) {
      await prefs.setString(_versionKey, version);
      return;
    }
    await clearPanelHttpCache();
  }

  Future<void> _clearAndRecordHttpCache() async {
    final version = await _version();
    await _clearCache();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_versionKey, version);
  }

  // The platform stores can group multiple loopback ports together. Neither
  // manual nor automatic cleanup may delete persistent data by host name.
  static Future<void> _clearHttpCache() {
    if (AppPlatform.isIOS) {
      // Do not include Fetch caches, offline data, databases or user preferences.
      return WebStorageManager.instance().removeDataModifiedSince(
        dataTypes: {
          WebsiteDataType.WKWebsiteDataTypeMemoryCache,
          WebsiteDataType.WKWebsiteDataTypeDiskCache,
        },
        date: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      );
    }
    return InAppWebViewController.clearAllCache(includeDiskFiles: true);
  }

  static Future<void> _bestEffort(Future<void> Function() action,
      {Duration? timeout}) async {
    try {
      final pending = action();
      await (timeout == null ? pending : pending.timeout(timeout));
    } catch (_) {
      // An unavailable plugin or cache must not block use of the application.
    }
  }
}
