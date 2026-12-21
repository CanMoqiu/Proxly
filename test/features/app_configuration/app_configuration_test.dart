import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:proxly/features/app_configuration/app_configuration.dart';
import 'package:proxly/services/connection_settings_store.dart';
import 'package:proxly/services/dashboard_layout_store.dart';
import 'package:proxly/services/router_tool.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final store = ConnectionSettingsStore.instance;
  final secrets = <String, String>{};
  int? writesBeforeFailure;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    secrets.clear();
    writesBeforeFailure = null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map;
      final key = args['key'] as String;
      switch (call.method) {
        case 'read':
          return secrets[key];
        case 'write':
          if (writesBeforeFailure case final remaining?) {
            if (remaining == 0) {
              throw PlatformException(code: 'storage unavailable');
            }
            writesBeforeFailure = remaining - 1;
          }
          secrets[key] = args['value'] as String;
        case 'delete':
          secrets.remove(key);
      }
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('round trips application preferences and devices without credentials',
      () async {
    SharedPreferences.setMockInitialValues({
      'theme_mode': 'dark',
      'connections_tab_mode': 'native',
      'unrelated_value': 'private-cache',
    });
    final layout = DashboardLayoutStore();
    addTearDown(layout.dispose);
    await layout.setVisible(DashboardCardId.traffic, false);
    final original = await store.saveDevice(
      name: 'Home',
      host: 'router.local:9090',
      token: 'private-token',
      sshPassword: 'private-password',
      sshPort: 2222,
      routerTool: RouterTool.nikki,
    );

    final bytes = await AppConfiguration.export();
    final json = utf8.decode(bytes);
    for (final secret in [
      'private-token',
      'private-password',
      'private-cache',
      'connections_tab_mode',
      original.id,
    ]) {
      expect(json, isNot(contains(secret)));
    }

    SharedPreferences.setMockInitialValues({});
    secrets.clear();
    await AppConfiguration.decode(bytes).apply();
    final restored = (await store.loadDevices()).single;
    final settings = await store.loadDevice(restored.id);
    expect(restored.id, isNot(original.id));
    expect(restored.name, 'Home');
    expect(restored.host, 'router.local:9090');
    expect(restored.sshPort, 2222);
    expect(restored.routerTool, RouterTool.nikki);
    expect(settings.token, isEmpty);
    expect(settings.sshPassword, isEmpty);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('theme_mode'), 'dark');
    expect(prefs.getString('connections_tab_mode'), isNull);
    await layout.load();
    expect(layout.isVisible(DashboardCardId.traffic), isFalse);

    await AppConfiguration.decode(_backup(preferences: {
      DashboardLayoutStore.preferenceKey: null,
    })).apply();
    await layout.load();
    expect(layout.visible, DashboardCardId.values);
  });

  test('merges devices without replacing the active profile or its secrets',
      () async {
    final original = await store.saveDevice(
      name: 'Home',
      host: 'router.local',
      token: 'keep-token',
      sshPassword: 'keep-password',
      sshPort: 22,
      routerTool: RouterTool.openClash,
    );
    final incoming = AppConfiguration.decode(_backup(devices: [
      _device('home', 'ROUTER.local:9090'),
      _device('Home (2)', 'backup.local:9090'),
    ]));
    final collision = AppConfiguration.decode(_backup(devices: [
      _device('Home', 'different.local:9090'),
      _device('Home (2)', 'backup.local:9090'),
    ]));
    await incoming.apply();
    await collision.apply();
    await collision.apply();
    expect(
      (await store.loadDevices()).map((device) => device.name),
      ['Home', 'Home (2)', 'Home (3)'],
    );
    expect(store.activeDevice?.id, original.id);
    final settings = await store.loadDevice(original.id);
    expect(settings.token, 'keep-token');
    expect(settings.sshPassword, 'keep-password');
    expect(settings.routerTool, RouterTool.openClash);
  });

  test('log cleanup is independent of legacy option visibility', () async {
    const key = 'clear_openclash_log_on_restart';
    const legacy = 'optional_settings_visible';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(legacy, true);
    for (final value in [false, true]) {
      await prefs.setBool(key, value);
      final backup = AppConfiguration.decode(await AppConfiguration.export());
      await prefs.remove(key);
      await backup.apply();
      expect(prefs.getBool(key), value);
    }
    await prefs.remove(key);
    await AppConfiguration.decode(_backup(preferences: {legacy: true})).apply();
    expect(prefs.getBool(key), false);
  });

  test('exports the current device first for setup', () async {
    final devices = AppConfiguration.decode(_backup(devices: [
      _device('Home', 'home.local:9090'),
      _device('Office', 'office.local:9090'),
    ]));
    await devices.apply();
    await store.switchDevice((await store.loadDevices()).last.id);

    final exported = AppConfiguration.decode(await AppConfiguration.export());
    expect(exported.firstDevice?.name, 'Office');
  });

  test('refuses invalid backups before changing preferences or devices',
      () async {
    expect(
      () => AppConfiguration.decode(_backup(version: 2)),
      throwsFormatException,
    );
    expect(
      () =>
          AppConfiguration.decode(_backup(devices: [_device('X', '8.8.8.8')])),
      throwsFormatException,
    );
    expect(
      () => AppConfiguration.decode(_backup(preferences: {'theme_mode': true})),
      throwsFormatException,
    );
    expect((await SharedPreferences.getInstance()).get('theme_mode'), isNull);
    expect(await store.loadDevices(), isEmpty);
  });

  test('restores preferences if secure storage cannot stage new devices',
      () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('theme_mode', 'light');
    writesBeforeFailure = 0;
    final configuration = AppConfiguration.decode(_backup(
      preferences: {'theme_mode': 'dark'},
      devices: [_device('Home', 'router.local:9090')],
    ));
    await expectLater(configuration.apply(), throwsA(isA<PlatformException>()));
    expect(prefs.getString('theme_mode'), 'light');
    expect(await store.loadDevices(), isEmpty);
  });

  test('setup keeps no active device if restoring a second profile fails',
      () async {
    final configuration = AppConfiguration.decode(_backup(devices: [
      _device('Home', 'home.local:9090'),
      _device('Office', 'office.local:9090'),
    ]));
    writesBeforeFailure = 1;
    await expectLater(
      configuration.restoreDuringSetup(
        name: 'Home',
        device: ConnectionSettings(
          deviceId: ConnectionSettingsStore.reserveInitialDeviceId(),
          host: 'home.local:9090',
          token: 'new-token',
          sshPassword: '',
        ),
        themeMode: 'light',
      ),
      throwsA(isA<PlatformException>()),
    );
    expect(await store.loadDevices(), isEmpty);
    expect(store.activeDevice, isNull);
    expect(secrets, isEmpty);
    expect((await SharedPreferences.getInstance()).get('theme_mode'), isNull);
  });
}

Uint8List _backup({
  int version = 1,
  Map<String, Object?> preferences = const {},
  List<Map<String, Object>> devices = const [],
}) =>
    Uint8List.fromList(utf8.encode(jsonEncode({
      'format': 'proxly-app-configuration',
      'version': version,
      'preferences': preferences,
      'devices': devices,
    })));

Map<String, Object> _device(String name, String host) => {
      'name': name,
      'host': host,
      'sshPort': 22,
      'routerTool': 'nikki',
    };
