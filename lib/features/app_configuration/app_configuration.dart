import 'dart:convert';
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';

import '../panels/group_icon_import.dart';
import '../panels/group_icons.dart';
import '../../l10n/app_locale.dart';
import '../../theme/appearance.dart';
import '../../services/clash_host_validator.dart';
import '../../services/connection_settings_store.dart';
import '../../services/connection_panel_preferences.dart';
import '../../services/zashboard_settings_import_service.dart';
import '../../services/update_service.dart';
import '../../services/version_comparator.dart';
import '../../services/dashboard_layout_store.dart';
import '../../services/openclash_restart_coordinator.dart';
import '../../services/optional_settings_visibility.dart';
import '../../services/router_tool.dart';

class AppConfiguration {
  final bool replaceIcons;
  int mergedIconCount = 0;
  int skippedIconCount = 0;
  AppConfiguration._(this._preferences, this._devices, this._panels,
      {this.replaceIcons = true});

  static const maxBytes = 5 * 1024 * 1024;
  static const _format = 'proxly-app-configuration';
  static const _defaults = <String, Object?>{
    'theme_mode': 'system',
    Appearance.preferenceKey: '${Appearance.defaultColor}:0:0:0:1',
    AppLocaleController.preferenceKey: 'en',
    'show_floating_ball': false,
    'show_console_button': false,
    'native_rules_show_now': true,
    'native_rules_show_latency': true,
    ConnectionPanelPreferences.useZashboardTabsKey: false,
    'automatic_update_check_enabled': true,
    'update_channel': 'stable',
    'skipped_update_version_stable': null,
    'skipped_update_version_beta': null,
    OptionalSettingsVisibility.preferenceKey: false,
    OpenClashRestartCoordinator.clearLogPreferenceKey: false,
    DashboardLayoutStore.preferenceKey: null,
  };

  final Map<String, Object?> _preferences;
  final List<ImportedDevice> _devices;
  final Map<String, Map<String, Map<String, String>>> _panels;

  ImportedDevice? get firstDevice => _devices.firstOrNull;
  bool get hasPanelSettings => _panels.values.any((panel) => panel.isNotEmpty);
  String? get themeMode => _preferences['theme_mode'] as String?;
  String? get encodedAppearance =>
      _preferences[Appearance.preferenceKey] as String?;
  bool? get useZashboardTabs =>
      _preferences[ConnectionPanelPreferences.useZashboardTabsKey] as bool?;

  int get iconCount => _panels.values
      .fold(0, (total, panel) => total + (panel['icons']?.length ?? 0));
  Future<bool> hasIconConflicts({String? firstId}) async {
    if (iconCount == 0) return false;
    final prefs = await SharedPreferences.getInstance();
    final profiles = await ConnectionSettingsStore.instance.loadDevices();
    for (final device in _devices) {
      final icons = _panels[device.name]?['icons'];
      if (icons == null) continue;
      final ids = firstId != null && device == firstDevice
          ? [firstId]
          : [
              for (final p in profiles)
                if (!p.isDemo &&
                    p.sshPort == device.sshPort &&
                    ClashHostValidator.normalizeAddress(p.host).toLowerCase() ==
                        device.host.toLowerCase())
                  p.id
            ];
      for (final id in ids) {
        final old = GroupIcons.read(prefs, id);
        if (icons.entries.any(
            (e) => old.containsKey(e.key) && old[e.key]!['icon'] != e.value)) {
          return true;
        }
      }
    }
    return false;
  }

  AppConfiguration keepingExistingIcons() =>
      AppConfiguration._(_preferences, _devices, _panels, replaceIcons: false);

  static Future<Uint8List> export({void Function(int)? onSkippedIcons}) async {
    final prefs = await SharedPreferences.getInstance();
    final store = ConnectionSettingsStore.instance;
    final devices =
        (await store.loadDevices()).where((device) => !device.isDemo);
    final activeId = store.activeDevice?.id;
    final orderedDevices = [
      ...devices.where((device) => device.id == activeId),
      ...devices.where((device) => device.id != activeId),
    ];
    final json = {
      'format': _format,
      'version': 1,
      'preferences': {
        for (final entry in _defaults.entries)
          entry.key:
              entry.key == OpenClashRestartCoordinator.clearLogPreferenceKey
                  ? OpenClashRestartCoordinator.readManualLogCleanup(prefs)
                  : _readPreference(prefs, entry.key, entry.value),
      },
      'devices': [
        for (final device in orderedDevices)
          {
            'name': device.name,
            'host': ClashHostValidator.normalizeAddress(device.host),
            'sshPort': device.sshPort,
            'routerTool': device.routerTool.name,
            'panel': await _panelSettings(prefs, device.id, onSkippedIcons),
          },
      ],
    };
    final bytes = Uint8List.fromList(
      utf8.encode(const JsonEncoder.withIndent('  ').convert(json)),
    );
    if (bytes.length > maxBytes) throw StateError('File too large');
    return bytes;
  }

  // Only transfer presentation values. Never copy arbitrary WebView storage.
  static const _flags = {
    'config/disable-proxies-page-text-select',
    'config/display-all-features',
    'config/display-global-by-mode',
    'config/display-latency-in-rule',
    'config/display-now-node-in-rule',
    'config/group-proxies-by-provider',
    'config/hide-unavailable-proxies',
    'config/show-selected-for-now-node',
    'config/truncate-proxy-name',
    'config/use-smart-group-sort',
    'config/independent-latency-test',
    'config/dashboard-transparent',
    'config/show-statistics-when-sidebar-collapsed',
    'config/emoji',
    'config/quick-filter-enabled',
    'config/log-filter-enabled',
  };
  static const _numbers = {
    'config/blur-intensity',
    'config/low-latency',
    'config/medium-latency',
    'config/min-proxy-card-width',
    'config/proxy-group-icon-margin',
    'config/proxy-group-icon-size',
    'config/log-retention-limit',
  };
  static const _choices = {
    'config/log-level': {
      'trace',
      'debug',
      'info',
      'warning',
      'error',
      'fatal',
      'panic',
      'silent'
    },
    'config/proxy-sort-type': {
      'defaultsort',
      'nameasc',
      'namedesc',
      'latencyasc',
      'latencydesc'
    },
    'config/proxy-search-mode': {'global', 'group'},
    'config/proxy-provider-search-mode': {'global', 'group'},
    'config/proxy-card-size': {'small', 'large'},
    'config/rule-display-style': {'card', 'table'},
    'config/log-display-style': {'card', 'table'},
    'config/proxy-preview-type': {'auto', 'dots', 'bar'},
  };

  static Map<String, String> _displayValues(Map raw) {
    final result = <String, String>{};
    for (final entry in raw.entries) {
      final key = entry.key;
      final value = entry.value;
      if (key is! String || value is! String) continue;
      if ((_flags.contains(key) && (value == 'true' || value == 'false')) ||
          (_numbers.contains(key) && RegExp(r'^[0-9]{1,5}$').hasMatch(value)) ||
          (_choices[key]?.contains(value) ?? false)) {
        result[key] = value;
      }
    }
    return result;
  }

  static Map<String, String> _panelKeys(String id) => {
        'phone': ConnectionPanelPreferences.storageKey(false, id),
        'tablet': ConnectionPanelPreferences.storageKey(true, id),
        'display': ZashboardSettingsImportService.storageKeyFor(id),
      };

  static Map _storedMap(SharedPreferences prefs, String key) {
    final raw = prefs.get(key);
    if (raw is String) {
      try {
        final value = jsonDecode(raw);
        if (value is Map) return value;
      } on FormatException {
        // Ignore a damaged snapshot without losing other device preferences.
      }
    }
    return const {};
  }

  static Future<Map<String, Map<String, String>>> _panelSettings(
      SharedPreferences prefs, String id, void Function(int)? skipped) async {
    final stored = {
      for (final e in _panelKeys(id).entries) e.key: _storedMap(prefs, e.value)
    };
    final panel = _safePanel(stored);
    final icons = stored['display']?[GroupIcons.key];
    if (icons != null) {
      final settings = await ConnectionSettingsStore.instance.loadDevice(id);
      final Map<String, String> values;
      try {
        values = await _validatedIcons(icons, skipped: skipped);
      } on FormatException {
        skipped?.call(1);
        // A damaged optional mapping must not block the rest of the backup.
        return panel;
      }
      final count = values.length;
      values.removeWhere((name, value) =>
          !ZashboardSettingsImportService.isSafeDisplayValue(
              jsonEncode([name, value]), settings.token) ||
          (settings.sshPassword.isNotEmpty &&
              (name.contains(settings.sshPassword) ||
                  value.contains(settings.sshPassword))));
      skipped?.call(count - values.length);
      if (values.isNotEmpty) panel['icons'] = values;
    }
    return panel;
  }

  static Future<Map<String, String>> _validatedIcons(Object icons,
      {void Function(int)? skipped}) async {
    final data = utf8.encode(jsonEncode({GroupIcons.key: icons}));
    final result = await GroupIconFiles.decodeZashboard(data);
    final safe = Map.of(result.icons)
      ..removeWhere((_, value) {
        if (value.startsWith('data:')) return false;
        final uri = Uri.parse(value);
        return uri.queryParameters.keys.any((key) => RegExp(
                r'token|secret|password|signature|auth|api[_-]?key',
                caseSensitive: false)
            .hasMatch(key));
      });
    skipped?.call(result.skipped + result.icons.length - safe.length);
    return safe;
  }

  static Map<String, Map<String, String>> _safePanel(Object? data) {
    if (data == null) return {};
    if (data is! Map) throw const FormatException('Invalid panel');
    final result = <String, Map<String, String>>{};
    if (data['icons'] case final Map icons) {
      final values = <String, String>{
        for (final entry in icons.entries)
          if (entry.key is String && entry.value is String)
            entry.key: entry.value
      };
      if (values.isNotEmpty) result['icons'] = values;
    }
    for (final type in ['phone', 'tablet', 'display']) {
      final raw = data[type];
      if (raw == null) continue;
      if (raw is! Map) throw const FormatException('Invalid panel section');
      final values = type == 'display'
          ? _displayValues(raw)
          : ConnectionPanelPreferences.sanitize(raw);
      if (values.isNotEmpty) result[type] = values;
    }
    return result;
  }

  static Object? _readPreference(
    SharedPreferences prefs,
    String key,
    Object? defaultValue,
  ) {
    final value = prefs.get(key);
    return value != null && _validPreference(key, value) ? value : defaultValue;
  }

  factory AppConfiguration.decode(Uint8List bytes) {
    if (bytes.length > maxBytes) throw const FormatException('File too large');
    final json = jsonDecode(utf8.decode(bytes));
    if (json is! Map<String, dynamic> ||
        json['format'] != _format ||
        json['version'] != 1 ||
        json['preferences'] is! Map<String, dynamic> ||
        json['devices'] is! List) {
      throw const FormatException('Unsupported configuration');
    }
    final preferences = <String, Object?>{};
    final values = json['preferences'] as Map<String, dynamic>;
    for (final key in _defaults.keys) {
      if (!values.containsKey(key)) continue;
      final value = values[key];
      if (!_validPreference(key, value)) {
        throw const FormatException('Invalid preference');
      }
      preferences[key] = value;
    }
    final devices = <ImportedDevice>[];
    final panels = <String, Map<String, Map<String, String>>>{};
    for (final entry in json['devices'] as List) {
      final device = _readDevice(entry);
      devices.add(device);
      panels[device.name] = _safePanel(entry['panel']);
    }
    if (devices.map((device) => device.name.toLowerCase()).toSet().length !=
        devices.length) {
      throw const FormatException('Duplicate device name');
    }
    if (preferences.isEmpty && devices.isEmpty) {
      throw const FormatException('Configuration is empty');
    }
    return AppConfiguration._(preferences, devices, panels);
  }

  static bool _validPreference(String key, Object? value) => switch (key) {
        Appearance.preferenceKey => Appearance.valid(value),
        'update_channel' =>
          UpdateChannel.values.any((item) => item.name == value),
        'skipped_update_version_stable' ||
        'skipped_update_version_beta' =>
          value == null ||
              value is String &&
                  value.length <= 64 &&
                  NumericVersion.tryParse(value) != null,
        'theme_mode' => const {'light', 'dark', 'system'}.contains(value),
        AppLocaleController.preferenceKey =>
          const {'zh_CN', 'en'}.contains(value),
        DashboardLayoutStore.preferenceKey =>
          value == null || value is String && _validDashboardLayout(value),
        _ => value is bool,
      };

  static bool _validDashboardLayout(String raw) {
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return false;
    }
    if (decoded is! Map || !const {1, 2, 3}.contains(decoded['version'])) {
      return false;
    }
    final fields = ['order', 'hidden', if (decoded['version'] == 3) 'ordered'];
    for (final key in fields) {
      final cards = decoded[key];
      if (cards is! List ||
          cards.any(
              (card) => !DashboardCardId.values.any((id) => id.name == card))) {
        return false;
      }
    }
    return decoded.keys
        .every((key) => key == 'version' || fields.contains(key));
  }

  static ImportedDevice _readDevice(Object? entry) {
    if (entry
        case {
          'name': final String name,
          'host': final String host,
          'sshPort': final int port,
          'routerTool': final String tool,
        }) {
      final endpoint = ClashHostValidator.fromFields(host, '');
      final label = name.trim();
      if (label.isNotEmpty &&
          endpoint.error == null &&
          ConnectionSettings.parseSshPort('$port') != null &&
          RouterTool.values.any((item) => item.name == tool)) {
        return (
          name: label,
          host: endpoint.address,
          sshPort: port,
          routerTool: RouterTool.parse(tool),
        );
      }
    }
    throw const FormatException('Invalid device');
  }

  Future<void> apply() => _apply(
        _preferences,
        (stage) => ConnectionSettingsStore.instance
            .importDevices(_devices, stagePreferences: stage),
      );

  // Router uploads always put the source device first. Map its panel to
  // the newly connected profile without rewriting its identity or credentials.
  Future<void> restoreAfterConnection(String deviceId, int generation) =>
      _apply(_preferences, (stage) async {
        final store = ConnectionSettingsStore.instance;
        void checkDevice() {
          store.requireDeviceGeneration(generation);
          if (store.activeDevice?.id != deviceId) {
            throw StateError('Device changed');
          }
        }

        checkDevice();
        final current = {if (firstDevice != null) firstDevice!.name: deviceId};
        if (_devices.length <= 1) {
          await stage(current);
          checkDevice();
          return;
        }
        await store.importDevices(_devices.skip(1).toList(),
            expectedGeneration: generation,
            stagePreferences: (ids) => stage({...ids, ...current}));
      });

  Future<void> restoreDuringSetup({
    required String name,
    required ConnectionSettings device,
    required String themeMode,
    Appearance? appearance,
    bool? useZashboardTabs,
  }) =>
      _apply(
        {
          ..._preferences,
          'theme_mode': themeMode,
          if (appearance != null) Appearance.preferenceKey: appearance.encoded,
          if (useZashboardTabs != null)
            ConnectionPanelPreferences.useZashboardTabsKey: useZashboardTabs,
        },
        (stage) => ConnectionSettingsStore.instance.importDevices(
          _devices.skip(1).toList(),
          stagePreferences: (ids) => stage({
            ...ids,
            if (_devices.isNotEmpty && device.deviceId != null)
              _devices.first.name: device.deviceId!,
          }),
          initialDevice: (name: name, settings: device),
        ),
      );

  Future<void> _apply(
    Map<String, Object?> preferences,
    Future<void> Function(Future<void> Function(Map<String, String>) stage)
        saveDevices,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    // importDevices serializes writes. Validate images and load credentials
    // before entering that queue, including for multi-device restores.
    var mergedIcons = 0, skipped = 0;
    final validated = <String, Map<String, String>>{};
    for (final panel in _panels.entries) {
      final icons = panel.value['icons'];
      if (icons == null) continue;
      validated[panel.key] = await _validatedIcons([
        for (final icon in icons.entries) {'name': icon.key, 'icon': icon.value}
      ], skipped: (n) => skipped += n);
    }
    final token = validated.isEmpty
        ? ''
        : (await ConnectionSettingsStore.instance.load()).token;
    final previous = <String, Object?>{};
    try {
      // A legacy visibility flag must never enable cleanup on import.
      final cleanupKey = OpenClashRestartCoordinator.clearLogPreferenceKey;
      if (preferences.containsKey(OptionalSettingsVisibility.preferenceKey) &&
          !preferences.containsKey(cleanupKey) &&
          !prefs.containsKey(cleanupKey)) {
        previous[cleanupKey] = null;
        await _write(prefs, cleanupKey, false);
      }
      for (final entry in preferences.entries) {
        final saved = prefs.get(entry.key);
        if (saved == entry.value) continue;
        previous[entry.key] = saved;
        await _write(prefs, entry.key, entry.value);
      }
      await saveDevices((ids) async {
        for (final device in ids.entries) {
          final panel = _panels[device.key];
          if (panel == null || panel.isEmpty) continue;
          final keys = _panelKeys(device.value);
          for (final section in panel.entries) {
            if (section.key == 'icons') {
              final icons = Map.of(validated[device.key]!);
              if (!replaceIcons) {
                final existing = GroupIcons.read(prefs, device.value);
                icons.removeWhere((name, _) => existing.containsKey(name));
              }
              if (icons.isEmpty) continue;
              mergedIcons += icons.length;
              final key = keys['display']!;
              final raw = prefs.getString(key);
              final updated =
                  GroupIcons.mergedSnapshot(raw, icons, token: token);
              previous.putIfAbsent(key, () => raw);
              await _write(prefs, key, updated);
              continue;
            }
            final key = keys[section.key]!;
            final merged = {..._storedMap(prefs, key), ...section.value};
            previous.putIfAbsent(key, () => prefs.get(key));
            final encoded = jsonEncode(merged);
            if (section.key == 'display') {
              ZashboardSettingsImportService.validateSnapshot(encoded);
            }
            await _write(prefs, key, encoded);
          }
        }
      });
      if (previous.keys.any((key) =>
          key == 'update_channel' ||
          key.startsWith('skipped_update_version_') ||
          key == 'automatic_update_check_enabled')) {
        UpdateService.instance.invalidateUpdateCheck();
      }
      if (preferences.containsKey(Appearance.preferenceKey)) {
        await Appearance.restore(prefs);
      }
      mergedIconCount = mergedIcons;
      skippedIconCount = skipped;
    } catch (_) {
      for (final entry in previous.entries) {
        try {
          await _write(prefs, entry.key, entry.value);
        } catch (_) {
          // Continue restoring the other preferences after a storage failure.
        }
      }
      rethrow;
    }
  }

  static Future<void> _write(
    SharedPreferences prefs,
    String key,
    Object? value,
  ) async {
    final saved = await switch (value) {
      null => prefs.remove(key),
      bool flag => prefs.setBool(key, flag),
      String text => prefs.setString(key, text),
      _ => throw const FormatException('Invalid preference type'),
    };
    if (!saved) throw StateError('Could not save the configuration');
  }
}
