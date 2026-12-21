import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_platform.dart';
import 'update_service.dart';
import 'web_panel_service.dart';

/// Reclaim HTTP caches without clearing cookies or persistent web storage.
class StartupCacheMaintenance {
  StartupCacheMaintenance({
    Future<void> Function()? cleanupApk,
    Future<void> Function()? clearHttpCache,
    Future<void> Function()? cleanupPanel,
    Future<void> Function()? cleanupIpaStaging,
    DateTime? now,
  })  : _cleanupApk = cleanupApk ?? UpdateService.instance.cleanupInstalledApk,
        _clearCache = clearHttpCache ?? _clearHttpCache,
        _cleanupPanel = cleanupPanel ?? WebPanelService.cleanupTemporaryFiles,
        _cleanupIpaStaging = cleanupIpaStaging ??
            UpdateService.instance.cleanupIpaTemporaryFiles,
        _now = now;

  static final instance = StartupCacheMaintenance();
  static const _automaticWebCacheKey = 'automatic_web_cache_cleanup';
  static const _automaticTemporaryFilesKey = 'automatic_temporary_file_cleanup';

  final Future<void> Function() _cleanupApk;
  final Future<void> Function() _clearCache;
  final Future<void> Function() _cleanupPanel;
  final Future<void> Function() _cleanupIpaStaging;
  final DateTime? _now;
  Future<void>? _webCacheCheck;
  Future<void>? _httpCleanup;
  bool _webCacheChecked = false;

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
    return _httpCleanup ??=
        _clearAndRecordHttpCache().whenComplete(() => _httpCleanup = null);
  }

  Future<void> clearManualCache() => Future.wait<void>([
        clearPanelHttpCache(),
        _cleanupPanel(),
        if (AppPlatform.isIOS) _cleanupIpaStaging(),
      ]);

  Future<void> cleanFiles() async {
    if (!AppPlatform.supportsUpdateChecks) return;
    await Future.wait([
      if (AppPlatform.supportsApkUpdates) _bestEffort(_cleanupApk),
      _bestEffort(() async {
        if (!await automaticTemporaryFileCleanup()) return;
        await Future.wait([
          if (AppPlatform.isIOS) _bestEffort(_cleanupIpaStaging),
          _bestEffort(_cleanupPanel),
        ]);
      }),
    ]);
  }

  Future<void> prepareWebView() {
    if (_webCacheChecked || !AppPlatform.supportsUpdateChecks) {
      return Future.value();
    }
    return _webCacheCheck ??= _bestEffort(
      _clearDueHttpCache,
      timeout: const Duration(seconds: 2),
    ).whenComplete(() {
      _webCacheChecked = true;
      _webCacheCheck = null;
    });
  }

  Future<void> _clearDueHttpCache() async {
    final now = _now ?? DateTime.now();
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_automaticWebCacheKey) == false) return;
    final info = await PackageInfo.fromPlatform();
    final version = '${info.version}+${info.buildNumber}';
    final previous = prefs.getInt('http_cache_cleaned_at');
    final elapsed = previous == null
        ? null
        : now.difference(DateTime.fromMillisecondsSinceEpoch(previous));
    if (prefs.getString('http_cache_cleaned_version') == version &&
        elapsed != null &&
        !elapsed.isNegative &&
        elapsed < const Duration(days: 7)) {
      return;
    }
    await clearPanelHttpCache();
  }

  Future<void> _clearAndRecordHttpCache() async {
    final now = _now ?? DateTime.now();
    final prefs = await SharedPreferences.getInstance();
    final info = await PackageInfo.fromPlatform();
    await _clearCache();
    // Failed cleanup is retried next launch; preferences and cookies are untouched.
    await prefs.setInt('http_cache_cleaned_at', now.millisecondsSinceEpoch);
    await prefs.setString(
        'http_cache_cleaned_version', '${info.version}+${info.buildNumber}');
  }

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
