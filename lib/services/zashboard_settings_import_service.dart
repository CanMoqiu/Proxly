import '../features/panels/group_icons.dart';
import '../features/panels/group_icon_import.dart';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'connection_settings_store.dart';
import 'web_panel_scroll.dart';
import 'zashboard_config_validator.dart';

class ZashboardSettingsImportResult {
  final String json;
  final int acceptedCount;
  final int skippedCount;
  final int mergedIcons;
  final int skippedIcons;

  const ZashboardSettingsImportResult({
    required this.json,
    required this.acceptedCount,
    required this.skippedCount,
    this.mergedIcons = 0,
    this.skippedIcons = 0,
  });
}

class ZashboardSettingsImportService {
  ZashboardSettingsImportService._();

  static final instance = ZashboardSettingsImportService._();
  static const preferenceKey = 'webpanel_localstorage';

  static const Set<String> _authStateStorageKeys = {
    'setup/api-list',
    'setup/active-uuid',
  };
  static const Set<String> _managedStorageKeys = {
    WebPanelScroll.managedPreference,
    ownerKey,
    'config/auto-theme',
    'config/default-theme',
    'config/dark-theme',
    'config/language',
    'config/connection-display-style',
    'config/connection-sort-direction',
    'config/connection-sort-type',
    'config/connection-card-lines',
    'config/show-full-proxy-chain',
    'config/proxy-chain-direction',
    'config/use-connecticon-card',
    'config/auto-import-settings',
    'config/import-settings-url',
    'config/auto-upgrade',
    'config/auto-upgrade-core',
    'config/check-upgrade-core',
    'config/is-sidebar-collapsed',
    'config/number-of-charts-in-sidebar',
    'config/swipe-in-pages',
    'config/swipe-in-tabs',
    'config/two-columns',
    'config/settings-page-two-columns',
    'config/split-overview-page',
  };
  static const Set<String> _managedStorageKeyPrefixes = {
    'cache/',
    'config/table-',
    'config/connection-',
  };
  static final Object _redacted = Object();
  static final RegExp _sensitiveKeyPattern = RegExp(
    r'(secret|token|password|authorization)',
    caseSensitive: false,
  );
  static final RegExp _languageKeyPattern = RegExp(
    r'(^|[/._-])(lang|language|locale)$',
    caseSensitive: false,
  );
  static final RegExp _sensitiveValuePattern = RegExp(
    r'''["']?(secret|token|password|authorization)["']?\s*[:=]''',
    caseSensitive: false,
  );

  Future<String?> sanitizeSnapshot(String raw) async {
    return (await sanitizeEntries(raw))?.json;
  }

  Future<ZashboardSettingsImportResult?> sanitizeEntries(
    String raw, {
    Map<String, dynamic>? base,
  }) async {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return null;

    final token = (await ConnectionSettingsStore.instance.load()).token;
    return _sanitize(decoded, token, base: base);
  }

  static ZashboardSettingsImportResult _sanitize(Map decoded, String token,
      {Map<String, dynamic>? base}) {
    final sanitized = <String, String>{};
    if (base != null) {
      final existing = _sanitize(base, token);
      sanitized
          .addAll((jsonDecode(existing.json) as Map).cast<String, String>());
    }

    var acceptedCount = 0;
    var skippedCount = 0;
    for (final entry in decoded.entries) {
      final key = entry.key.toString();
      if (_isManagedStorageKey(key)) {
        skippedCount++;
        continue;
      }
      if (key == GroupIcons.key) {
        try {
          final items =
              entry.value is String ? jsonDecode(entry.value) : entry.value;
          if (items is! List) throw const FormatException();
        } on FormatException {
          skippedCount++;
          continue;
        }
      }
      final safeValue = _sanitizeStorageValue(entry.value, token);
      if (safeValue == null) {
        skippedCount++;
        continue;
      }
      sanitized[key] = safeValue;
      acceptedCount++;
    }

    return ZashboardSettingsImportResult(
      json: jsonEncode(sanitized),
      acceptedCount: acceptedCount,
      skippedCount: skippedCount,
    );
  }

  static String storageKeyFor(String? deviceId) =>
      deviceId == null || deviceId == 'legacy'
          ? preferenceKey
          : '$preferenceKey-$deviceId';

  Future<ZashboardSettingsImportResult?> importSnapshot(String raw,
      {String? deviceId,
      int? expectedGeneration,
      Future<bool> Function(List<String>)? confirmReplace}) async {
    final store = ConnectionSettingsStore.instance;
    final generation = expectedGeneration ?? store.deviceGeneration;
    final storageKey = storageKeyFor(deviceId ?? store.activeDevice?.id);
    store.requireDeviceGeneration(generation);
    if (utf8.encode(raw).length > ZashboardConfigValidator.maxBytes) {
      throw const FormatException('配置文件超过 5 MB，无法导入');
    }
    dynamic decoded = jsonDecode(raw);
    if (decoded is String) {
      if (utf8.encode(decoded).length > ZashboardConfigValidator.maxBytes) {
        throw const FormatException('配置文件超过 5 MB，无法导入');
      }
      decoded = jsonDecode(decoded);
    }
    if (decoded is! Map) return null;
    ZashboardConfigValidator.validateStructure(decoded);
    final input = Map<String, dynamic>.from(decoded);
    final hasIcons = input.containsKey(GroupIcons.key);
    final iconData = input.remove(GroupIcons.key);
    final token = (await store.load()).token;

    final prefs = await SharedPreferences.getInstance();
    Map<String, dynamic>? currentSafe;
    final currentRaw = prefs.getString(storageKey);
    if (currentRaw != null && currentRaw.isNotEmpty) {
      try {
        final current = jsonDecode(currentRaw);
        if (current is Map<String, dynamic>) {
          currentSafe = current;
        }
      } catch (_) {
        // A damaged old snapshot must not prevent a clean import.
      }
    }

    final result = _sanitize(input, token, base: currentSafe);
    var snapshot = result.json;
    var merged = 0, skipped = 0;
    if (hasIcons) {
      final changes = <String, String>{};
      try {
        final icons = await GroupIconFiles.decodeZashboard(
            utf8.encode(jsonEncode({GroupIcons.key: iconData})));
        skipped = icons.skipped;
        for (final entry in icons.icons.entries) {
          if (isSafeDisplayValue(jsonEncode([entry.key, entry.value]), token)) {
            changes[entry.key] = entry.value;
          } else {
            skipped++;
          }
        }
      } on FormatException {
        skipped++;
      }
      if (changes.isNotEmpty) {
        final old = GroupIcons.read(prefs, deviceId ?? store.activeDevice?.id);
        final conflicts = changes.keys
            .where((name) =>
                old.containsKey(name) && old[name]!['icon'] != changes[name])
            .toList();
        if (conflicts.isNotEmpty &&
            !(await confirmReplace?.call(conflicts) ?? false)) {
          for (final name in conflicts) {
            changes.remove(name);
          }
          skipped += conflicts.length;
        }
        merged = changes.length;
        if (merged > 0) {
          snapshot = GroupIcons.mergedSnapshot(snapshot, changes, token: token);
        }
      }
    }
    final accepted = result.acceptedCount + (merged > 0 ? 1 : 0);
    if (accepted > 0) {
      await commit(prefs, storageKey, currentRaw, snapshot, generation);
    }
    return ZashboardSettingsImportResult(
        json: snapshot,
        acceptedCount: accepted,
        skippedCount: result.skippedCount + (hasIcons && merged == 0 ? 1 : 0),
        mergedIcons: merged,
        skippedIcons: skipped);
  }

  static Future<void> _writes = Future.value();

  static Future<void> commit(SharedPreferences prefs, String key,
      String? before, String next, int generation) {
    return _enqueue(() => _write(prefs, key, before, next, generation));
  }

  static Future<void> _enqueue(Future<void> Function() operation) {
    final pending = _writes.then((_) => operation());
    _writes = pending.catchError((Object _) {});
    return pending;
  }

  // A stale WebView can still contribute changes to untouched fields. When
  // both sides edited a field, the newer persisted value takes precedence.
  static String reconcile(String? loaded, String? current, String incoming) {
    if (loaded == current) return incoming;
    final base = jsonDecode(loaded ?? '{}') as Map;
    final live = jsonDecode(current ?? '{}') as Map;
    final result = jsonDecode(incoming) as Map;
    for (final key in {...base.keys, ...live.keys}) {
      if (base[key] == live[key]) continue;
      if (live.containsKey(key)) {
        result[key] = live[key];
      } else {
        result.remove(key);
      }
    }
    return jsonEncode(result);
  }

  static Future<void> _write(SharedPreferences prefs, String key,
      String? before, String next, int generation) async {
    ConnectionSettingsStore.instance.requireDeviceGeneration(generation);
    if (prefs.getString(key) != before) {
      throw StateError('Panel settings changed');
    }
    if (before == next) return;
    validateSnapshot(next);
    try {
      if (!await prefs.setString(key, next)) {
        throw StateError('Cannot save panel settings');
      }
    } catch (_) {
      // SharedPreferences changes its in-memory copy before the platform write.
      if (prefs.getString(key) == next) await prefs.reload();
      rethrow;
    }
  }

  static void validateSnapshot(String next) {
    if (utf8.encode(next).length > ZashboardConfigValidator.maxBytes) {
      throw const FormatException('配置文件超过 5 MB，无法导入');
    }
    ZashboardConfigValidator.validateStructure(jsonDecode(next) as Map);
  }

  static const showNow = 'config/display-now-node-in-rule';
  static const showDelay = 'config/display-latency-in-rule';
  static const low = 'config/low-latency';
  static const medium = 'config/medium-latency';
  static String forWebView(String raw, SharedPreferences prefs) {
    final data = jsonDecode(raw) as Map;
    data.addAll(_display(prefs, data));
    return base64Encode(utf8.encode(jsonEncode(data)));
  }

  static Map<String, String> display(SharedPreferences prefs, String? id) {
    Map values = const {};
    try {
      final data = jsonDecode(prefs.getString(storageKeyFor(id)) ?? '{}');
      if (data is Map) values = data;
    } on FormatException {/* fall back to the app defaults */}
    return _display(prefs, values);
  }

  static Map<String, String> _display(SharedPreferences prefs, Map values) {
    String flag(String key, String fallback) =>
        const ['true', 'false'].contains(values[key])
            ? values[key] as String
            : (prefs.getBool(fallback) ?? true).toString();
    final a = int.tryParse(values[low]?.toString() ?? '') ?? 400;
    final b = int.tryParse(values[medium]?.toString() ?? '') ?? 800;
    final valid = a >= 0 && a < b && b <= 99999;
    return {
      showNow: flag(showNow, 'native_rules_show_now'),
      showDelay: flag(showDelay, 'native_rules_show_latency'),
      low: valid ? a.toString() : '400',
      medium: valid ? b.toString() : '800'
    };
  }

  static Future<bool> saveRule(SharedPreferences prefs, String? id,
      int generation, String key, bool value) async {
    final storage = storageKeyFor(id);
    await _enqueue(() async {
      final before = prefs.getString(storage);
      final data = jsonDecode(before ?? '{}') as Map;
      data[key] = value.toString();
      await _write(prefs, storage, before, jsonEncode(data), generation);
    });
    if (id == null) {
      return prefs.setBool(
          key == showNow
              ? 'native_rules_show_now'
              : 'native_rules_show_latency',
          value);
    }
    return true;
  }

  static const ownerKey = '__proxly_panel_owner_v1';

  // Both WebViews reuse their loopback origins across devices. Never persist
  // the origin marker as part of the device snapshot.
  static String cleanup(String? deviceId, {String? pendingKey}) {
    final startup = pendingKey != null;
    return '''
      const marker = ${jsonEncode(ownerKey)};
      const owner = ${jsonEncode(storageKeyFor(deviceId))};
      const switched = localStorage.getItem(marker) !== owner;
      const managed = new Set(${jsonEncode([
          ..._authStateStorageKeys,
          ..._managedStorageKeys
        ])});
      const prefixes = ${jsonEncode(_managedStorageKeyPrefixes.toList())};
      function isManagedKey(key) {
        return managed.has(key) || prefixes.some(prefix=>key.startsWith(prefix)) ||
          /${_sensitiveKeyPattern.pattern}/i.test(key) || /${_languageKeyPattern.pattern.replaceAll('/', r'\/')}/i.test(key);
      }
      if(switched && $startup){
        sessionStorage.removeItem(${jsonEncode(pendingKey)});
        window.__proxlyCoreImportPending=false;
      }
      for(let i=localStorage.length-1;i>=0;i--){
        const key=localStorage.key(i);
        if(key===marker) continue;
        if(switched || (isManagedKey(key) &&
          ($startup || !(key.startsWith('config/connection-') ||
           key==='config/show-full-proxy-chain'||key==='config/proxy-chain-direction'||
           key===${jsonEncode(WebPanelScroll.managedPreference)})))) localStorage.removeItem(key);
      }
      localStorage.setItem(marker,owner);
    ''';
  }

  static bool _isManagedStorageKey(String key) {
    return _authStateStorageKeys.contains(key) ||
        _sensitiveKeyPattern.hasMatch(key) ||
        _languageKeyPattern.hasMatch(key) ||
        _managedStorageKeys.contains(key) ||
        _managedStorageKeyPrefixes.any(key.startsWith);
  }

  static bool _containsSensitiveJsonValue(dynamic value, String token) {
    if (value is Map) {
      for (final entry in value.entries) {
        if (_sensitiveKeyPattern.hasMatch(entry.key.toString()) ||
            _containsSensitiveJsonValue(entry.value, token)) {
          return true;
        }
      }
      return false;
    }
    if (value is List) {
      return value.any((item) => _containsSensitiveJsonValue(item, token));
    }
    if (value is String) {
      return (token.isNotEmpty && value.contains(token)) ||
          _sensitiveValuePattern.hasMatch(value);
    }
    return false;
  }

  // Callers already inside a serialized profile write must not reload the store.
  static bool isSafeDisplayValue(String value, String token) =>
      _sanitizeStorageString(value, token) != null;

  static String? _sanitizeStorageValue(dynamic value, String token) {
    if (value is String) return _sanitizeStorageString(value, token);
    final safeValue =
        _containsSensitiveJsonValue(value, token) ? _redacted : value;
    if (identical(safeValue, _redacted)) return null;
    return _sanitizeStorageString(jsonEncode(safeValue), token);
  }

  static String? _sanitizeStorageString(String value, String token) {
    if ((token.isNotEmpty && value.contains(token)) ||
        _sensitiveValuePattern.hasMatch(value)) {
      return null;
    }
    try {
      final decoded = jsonDecode(value);
      if (_containsSensitiveJsonValue(decoded, token)) return null;
    } catch (_) {
      // Plain string values are valid Zashboard localStorage entries.
    }
    return value;
  }
}
