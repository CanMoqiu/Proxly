import 'dart:convert';
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';

import '../../l10n/app_locale.dart';
import '../../services/clash_host_validator.dart';
import '../../services/connection_settings_store.dart';
import '../../services/dashboard_layout_store.dart';
import '../../services/openclash_restart_coordinator.dart';
import '../../services/optional_settings_visibility.dart';
import '../../services/router_tool.dart';

class AppConfiguration {
  const AppConfiguration._(this._preferences, this._devices);

  static const maxBytes = 5 * 1024 * 1024;
  static const _format = 'proxly-app-configuration';
  static const _defaults = <String, Object?>{
    'theme_mode': 'system',
    AppLocaleController.preferenceKey: 'en',
    'show_floating_ball': false,
    'show_console_button': false,
    'automatic_update_check_enabled': true,
    OptionalSettingsVisibility.preferenceKey: false,
    OpenClashRestartCoordinator.clearLogPreferenceKey: false,
    DashboardLayoutStore.preferenceKey: null,
  };

  final Map<String, Object?> _preferences;
  final List<ImportedDevice> _devices;

  ImportedDevice? get firstDevice => _devices.firstOrNull;
  String? get themeMode => _preferences['theme_mode'] as String?;

  static Future<Uint8List> export() async {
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
            'host': device.host,
            'sshPort': device.sshPort,
            'routerTool': device.routerTool.name,
          },
      ],
    };
    final bytes = Uint8List.fromList(
      utf8.encode(const JsonEncoder.withIndent('  ').convert(json)),
    );
    if (bytes.length > maxBytes) throw StateError('File too large');
    return bytes;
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
    final devices = (json['devices'] as List).map(_readDevice).toList();
    if (devices.map((device) => device.name.toLowerCase()).toSet().length !=
        devices.length) {
      throw const FormatException('Duplicate device name');
    }
    if (preferences.isEmpty && devices.isEmpty) {
      throw const FormatException('Configuration is empty');
    }
    return AppConfiguration._(preferences, devices);
  }

  static bool _validPreference(String key, Object? value) => switch (key) {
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
      if (cards is! List || cards.any((card) => card is! String)) return false;
    }
    return true;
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
        () => ConnectionSettingsStore.instance.importDevices(_devices),
      );

  Future<void> restoreDuringSetup({
    required String name,
    required ConnectionSettings device,
    required String themeMode,
  }) =>
      _apply(
        {
          ..._preferences,
          'theme_mode': themeMode,
        },
        () => ConnectionSettingsStore.instance.importDevices(
          _devices.skip(1).toList(),
          initialDevice: (name: name, settings: device),
        ),
      );

  static Future<void> _apply(
    Map<String, Object?> preferences,
    Future<void> Function() saveDevices,
  ) async {
    final prefs = await SharedPreferences.getInstance();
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
      await saveDevices();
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
