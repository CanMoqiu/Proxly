import 'package:proxly/features/panels/group_icons.dart';
import 'package:proxly/features/app_configuration/router_backup.dart';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:proxly/features/app_configuration/app_configuration_actions.dart';
import 'package:proxly/l10n/app_locale.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:proxly/features/app_configuration/app_configuration.dart';
import 'package:proxly/services/connection_settings_store.dart';
import 'package:proxly/services/dashboard_layout_store.dart';
import 'package:proxly/services/connection_panel_preferences.dart';
import 'package:proxly/services/zashboard_settings_import_service.dart';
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

  testWidgets(
      'router actions show the target, respect cancellation and require credentials',
      (tester) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('app_language', 'zh_CN');
    await AppLocaleController.instance.load();
    await store.saveDevice(
        name: 'Home',
        host: 'router.local:9090',
        token: '',
        sshPassword: '',
        sshPort: 22,
        routerTool: RouterTool.openClash);
    var imports = 0;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: AppConfigurationActions(onImport: (_) async {
      imports++;
    }))));
    await tester.tap(find.text('上传到软路由'));
    await tester.pumpAndSettle();
    expect(find.textContaining(RouterBackup.path), findsOneWidget);
    expect(find.textContaining('router.local'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.textContaining(RouterBackup.path), findsNothing);
    await tester.tap(find.text('从软路由导入'));
    await tester.pumpAndSettle();
    expect(find.text('请先在控制器设置中填写 SSH 密码'), findsOneWidget);
    expect(imports, 0);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  test(
      'router backup limits the stream before decoding and skips missing credentials',
      () async {
    const device = ConnectionSettings(
        host: 'router.local:9090', token: '', sshPassword: '');
    expect(await RouterBackup.readDuringSetup(device), isNull);
    expect(
        await RouterBackup.readBounded(Stream.fromIterable([
          [1, 2],
          [3]
        ])),
        [1, 2, 3]);
    await expectLater(
        RouterBackup.readBounded(Stream.fromIterable([
          Uint8List(AppConfiguration.maxBytes),
          [1]
        ])),
        throwsFormatException);
  });

  test(
      'router restore merges validated icons by name and keeps the current profile',
      () async {
    final device = await store.saveDevice(
        name: 'Home',
        host: 'router.local:9090',
        token: 'current',
        sshPassword: 'password',
        sshPort: 22,
        routerTool: RouterTool.nikki);
    final prefs = await SharedPreferences.getInstance();
    final key = ZashboardSettingsImportService.storageKeyFor(device.id);
    const svg =
        '<svg xmlns="http://www.w3.org/2000/svg" width="8" height="8"><circle cx="4" cy="4" r="3"/></svg>';
    final inline =
        'data:image/svg+xml;base64,${base64Encode(utf8.encode(svg))}';
    await prefs.setBool('native_rules_show_now', false);
    await prefs.setBool('native_rules_show_latency', false);
    await prefs.setString(
        key,
        jsonEncode({
          GroupIcons.key: jsonEncode([
            {
              'name': 'A',
              'icon': 'https://example.org/a.png',
              'uuid': 'private-id'
            },
            {'name': 'B', 'icon': inline},
            {'name': 'C', 'icon': 'https://user:private-pass@example.org/c.png'}
          ])
        }));
    final bytes = await AppConfiguration.export();
    expect(utf8.decode(bytes), isNot(contains('private')));
    await prefs.setBool('native_rules_show_now', true);
    await prefs.setBool('native_rules_show_latency', true);
    await prefs.setString(
        key,
        jsonEncode({
          GroupIcons.key: jsonEncode([
            {'name': 'A', 'icon': 'https://example.org/old', 'uuid': 'keep'},
            {'name': 'D', 'icon': 'https://example.org/d'}
          ])
        }));
    final backup = AppConfiguration.decode(bytes);
    await expectLater(
        backup.restoreAfterConnection(device.id, store.deviceGeneration - 1),
        throwsStateError);
    expect(prefs.getBool('native_rules_show_now'), isTrue);
    expect(await backup.hasIconConflicts(firstId: device.id), isTrue);
    final kept = backup.keepingExistingIcons();
    await kept.restoreAfterConnection(device.id, store.deviceGeneration);
    expect(GroupIcons.read(prefs, device.id)['A']!['icon'],
        'https://example.org/old');
    expect(kept.mergedIconCount, 1);
    await backup.restoreAfterConnection(device.id, store.deviceGeneration);
    expect(backup.mergedIconCount, 2);
    expect(await backup.hasIconConflicts(firstId: device.id), isFalse);
    final icons = GroupIcons.read(prefs, device.id);
    expect(icons.keys, unorderedEquals(['A', 'B', 'D']));
    expect(icons['A']!['uuid'], 'keep');
    expect(icons['A']!['icon'], 'https://example.org/a.png');
    expect(icons['B']!['icon'], inline);
    expect(prefs.getBool('native_rules_show_now'), isFalse);
    expect(prefs.getBool('native_rules_show_latency'), isFalse);
    expect((await store.load()).token, 'current');
  });

  test('multi-device import isolates icon lists and rejects unsafe URLs',
      () async {
    final backup = AppConfiguration.decode(_backup(devices: [
      for (final name in ['home', 'work'])
        {
          ..._device(name, '$name.local'),
          'panel': {
            'icons': {
              'Proxy': 'https://example.org/$name.svg',
              'Unsafe': 'https://example.org/a?token=secret',
              'Bad': 'data:image/png;base64,broken'
            }
          }
        }
    ]));
    await backup.apply().timeout(const Duration(seconds: 5));
    final prefs = await SharedPreferences.getInstance();
    final devices = await store.loadDevices();
    expect(devices, hasLength(2));
    for (final profile in devices) {
      final icons = GroupIcons.read(prefs, profile.id);
      expect(icons.keys, ['Proxy']);
      expect(
          icons['Proxy']!['icon'], 'https://example.org/${profile.name}.svg');
    }
  });

  test('native restore rejects oversized merged displays and rolls back',
      () async {
    final profile = await store.saveDevice(
        name: 'Home',
        host: 'router.local:9090',
        token: '',
        sshPassword: '',
        sshPort: 22,
        routerTool: RouterTool.nikki);
    final prefs = await SharedPreferences.getInstance();
    final key = ZashboardSettingsImportService.storageKeyFor(profile.id);
    final before = jsonEncode({
      for (int i = 0; i < 1999; i++) 'config/custom$i': 'a',
      GroupIcons.key: jsonEncode([
        {'name': 'G', 'icon': 'https://example.org/i.png'}
      ])
    });
    await prefs.setString(key, before);
    await prefs.setString('theme_mode', 'light');
    final backup = AppConfiguration.decode(_backup(preferences: {
      'theme_mode': 'dark'
    }, devices: [
      {
        ..._device('Home', 'router.local:9090'),
        'panel': {
          'display': {'config/emoji': 'true'}
        }
      }
    ]));
    await expectLater(backup.apply(), throwsFormatException);
    expect(prefs.getString(key), before);
    expect(prefs.getString('theme_mode'), 'light');
    expect(GroupIcons.read(prefs, profile.id), contains('G'));
  });

  test('damaged icon list does not block exporting other device settings',
      () async {
    final profile = await store.saveDevice(
        name: 'Home',
        host: 'router.local:9090',
        token: 'private-token',
        sshPassword: 'private-password',
        sshPort: 2222,
        routerTool: RouterTool.nikki);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        'webpanel_localstorage-${profile.id}',
        jsonEncode(
            {'config/icon-reflect-list': 'bad', 'config/emoji': 'true'}));
    final backup = utf8.decode(await AppConfiguration.export());
    expect(backup, contains('config/emoji'));
    expect(backup, isNot(contains('icon-reflect-list')));
  });

  test('round trips application preferences and devices without credentials',
      () async {
    SharedPreferences.setMockInitialValues({
      'theme_mode': 'dark',
      'appearance_v1': '00866B:1:1',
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
    expect(prefs.getString('appearance_v1'), '00866B:1:1');
    expect(prefs.getString('connections_tab_mode'), isNull);
    await layout.load();
    expect(layout.isVisible(DashboardCardId.traffic), isFalse);

    await AppConfiguration.decode(_backup(preferences: {
      DashboardLayoutStore.preferenceKey: null,
    })).apply();
    await layout.load();
    expect(layout.visible, DashboardCardId.values);
  });

  test(
      'restores update selections and safe panel settings by device, without web data',
      () async {
    final device = await store.saveDevice(
        name: 'Home',
        host: 'router.local',
        token: 'private',
        sshPassword: '',
        sshPort: 22,
        routerTool: RouterTool.nikki);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('update_channel', 'beta');
    await prefs.setString('skipped_update_version_beta', 'v26.14.1');
    await prefs.setString('skipped_update_version_stable', 'v26.14.0');
    await prefs.setBool('automatic_update_check_enabled', false);
    await prefs.setString(
        ZashboardSettingsImportService.storageKeyFor(device.id),
        jsonEncode({
          'config/proxy-sort-type': 'latencyasc',
          'config/proxy-card-size': 'large',
          'config/speedtest-url': 'https://example.org/private',
          'setup/api-list': 'private',
          'cache/log-search-history': 'private',
          'config/custom-css': 'private',
        }));
    await ConnectionPanelPreferences.instance.save(
        {'config/proxy-chain-direction': 'reverse'},
        tablet: false, deviceId: device.id);
    await ConnectionPanelPreferences.instance.save(
        {'config/connection-table-size': 'small'},
        tablet: true, deviceId: device.id);
    final bytes = await AppConfiguration.export();
    expect(utf8.decode(bytes), isNot(contains('private')));
    SharedPreferences.setMockInitialValues({});
    await AppConfiguration.decode(bytes).apply();
    final restored = await SharedPreferences.getInstance();
    expect(restored.getString('update_channel'), 'beta');
    expect(restored.getString('skipped_update_version_beta'), 'v26.14.1');
    expect(restored.getString('skipped_update_version_stable'), 'v26.14.0');
    expect(restored.getBool('automatic_update_check_enabled'), isFalse);
    final id = (await store.loadDevices()).single.id;
    expect(id, isNot(device.id));
    final display = ZashboardSettingsImportService.storageKeyFor(id);
    expect(jsonDecode(restored.getString(display)!), {
      'config/proxy-sort-type': 'latencyasc',
      'config/proxy-card-size': 'large'
    });
    expect(
        (await ConnectionPanelPreferences.instance
            .load(tablet: false, deviceId: id))['config/proxy-chain-direction'],
        'reverse');
    expect(
        (await ConnectionPanelPreferences.instance
            .load(tablet: true, deviceId: id))['config/connection-table-size'],
        'small');
    await restored.setString(display, '{"config/custom-theme-name":"keep"}');
    await AppConfiguration.decode(bytes).apply();
    expect(jsonDecode(restored.getString(display)!)['config/custom-theme-name'],
        'keep');
    expect(jsonDecode(restored.getString(display)!)['config/proxy-sort-type'],
        'latencyasc');
    await expectLater(RouterBackup.download(store.deviceGeneration),
        throwsA(isA<MissingRouterPassword>()));
    await expectLater(
        RouterBackup.download(store.deviceGeneration - 1), throwsStateError);
  });

  test('rejects malformed update preferences and drops untrusted panel values',
      () async {
    for (final item in [
      {'update_channel': 'nightly'},
      {'skipped_update_version_beta': 'secret'}
    ]) {
      expect(() => AppConfiguration.decode(_backup(preferences: item)),
          throwsFormatException);
    }
    final device = _device('Router', 'router.local:9090');
    device['panel'] = {
      'phone': {'config/connection-card-lines': '[["secret"]]'},
      'display': {'setup/api-list': 'private', 'config/log-level': 'secret'}
    };
    final imported = AppConfiguration.decode(_backup(devices: [device]));
    expect(imported.hasPanelSettings, isFalse);
    await imported.apply();
    expect(
        (await SharedPreferences.getInstance())
            .getKeys()
            .where((k) => k.startsWith('webpanel_')),
        isEmpty);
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
