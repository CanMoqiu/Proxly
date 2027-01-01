import 'package:proxly/services/connection_settings_store.dart';
import 'package:proxly/features/panels/group_icons.dart';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:proxly/services/zashboard_config_validator.dart';
import 'package:proxly/services/zashboard_settings_import_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const secureStorage =
      MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  final secureValues = <String, String>{};

  setUp(() {
    secureValues
      ..clear()
      ..['clash_token'] = 'controller-secret';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureStorage, (call) async {
      final arguments = Map<String, dynamic>.from(call.arguments as Map);
      final key = arguments['key'] as String?;
      switch (call.method) {
        case 'read':
          return secureValues[key];
        case 'write':
          secureValues[key!] = arguments['value'] as String;
          return null;
        case 'delete':
          secureValues.remove(key);
          return null;
        case 'deleteAll':
          secureValues.clear();
          return null;
      }
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureStorage, null);
  });

  test('file and core imports share managed and sensitive data filtering',
      () async {
    SharedPreferences.setMockInitialValues({
      ZashboardSettingsImportService.preferenceKey: jsonEncode({
        'config/existing': 'old',
        'config/language': 'en',
      }),
    });

    final result = await ZashboardSettingsImportService.instance
        .importSnapshot(jsonEncode({
      'config/existing': 'new',
      'config/custom-theme-name': 'midnight',
      'setup/api-list': '[{"password":"leak"}]',
      'config/language': 'zh-CN',
      'config/connection-display-style': 'table',
      'config/disable-pull-to-refresh': 'true',
      'config/number-of-charts-in-sidebar': '1',
      'config/is-sidebar-collapsed': 'true',
      'config/show-full-proxy-chain': 'true',
      'config/proxy-chain-direction': 'reverse',
      'config/swipe-in-pages': 'true',
      'config/swipe-in-tabs': 'true',
      'cache/auto-sync-settings-hash': 'hash',
      'config/private': 'controller-secret',
      'config/object': {'authorization': 'Bearer leaked'},
    }));

    expect(result, isNotNull);
    expect(result!.acceptedCount, 2);
    expect(result.skippedCount, 13);
    final prefs = await SharedPreferences.getInstance();
    final saved = jsonDecode(
      prefs.getString(ZashboardSettingsImportService.preferenceKey)!,
    ) as Map<String, dynamic>;
    expect(saved, {
      'config/existing': 'new',
      'config/custom-theme-name': 'midnight',
    });
  });

  test('an import with no safe entries leaves the previous snapshot intact',
      () async {
    const previous = '{"config/keep":"yes"}';
    SharedPreferences.setMockInitialValues({
      ZashboardSettingsImportService.preferenceKey: previous,
    });

    final result = await ZashboardSettingsImportService.instance
        .importSnapshot('{"config/language":"en"}');

    expect(result!.acceptedCount, 0);
    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getString(ZashboardSettingsImportService.preferenceKey),
      previous,
    );
  });

  test('rejects oversized and structurally invalid core snapshots', () async {
    SharedPreferences.setMockInitialValues({});
    final oversized = List.filled(
      ZashboardConfigValidator.maxBytes + 1,
      'x',
    ).join();

    await expectLater(
      ZashboardSettingsImportService.instance.importSnapshot(oversized),
      throwsFormatException,
    );
    expect(
      await ZashboardSettingsImportService.instance.importSnapshot('[]'),
      isNull,
    );
  });

  test('merge icons by name, protect existing values and ignore bad lists',
      () async {
    const key = ZashboardSettingsImportService.preferenceKey;
    Map<String, String> icon(String name, String id) =>
        {'name': name, 'icon': 'https://example.org/$id.png'};
    SharedPreferences.setMockInitialValues({
      key: jsonEncode({
        GroupIcons.key: jsonEncode([icon('A', 'old')])
      })
    });
    final prefs = await SharedPreferences.getInstance();
    Future<ZashboardSettingsImportResult?> apply(Object value,
            {bool replace = false}) =>
        ZashboardSettingsImportService.instance.importSnapshot(
            jsonEncode({GroupIcons.key: value}),
            confirmReplace: (_) async => replace);
    for (final value in [
      '[]',
      'broken',
      '{}',
      [
        {'name': 'B', 'icon': 'http://bad'}
      ]
    ]) {
      expect((await apply(value))!.acceptedCount, 0);
    }
    await apply([icon('A', 'new'), icon('B', 'new')]);
    expect(GroupIcons.read(prefs, null)['A']!['icon'], endsWith('old.png'));
    await apply([icon('A', 'new')], replace: true);
    expect(GroupIcons.read(prefs, null).keys, unorderedEquals(['A', 'B']));
    expect(GroupIcons.read(prefs, null)['A']!['icon'], endsWith('new.png'));
  });
  test('final snapshot must fit and edits during confirmation win', () async {
    const key = ZashboardSettingsImportService.preferenceKey;
    final full = jsonEncode({for (int i = 0; i < 2000; i++) 'config/$i': 'x'});
    SharedPreferences.setMockInitialValues({key: full});
    final prefs = await SharedPreferences.getInstance();
    final service = ZashboardSettingsImportService.instance;
    await expectLater(service.importSnapshot('{"config/new":"added"}'),
        throwsFormatException);
    expect(prefs.getString(key), full);
    String data(String v) => jsonEncode({
          GroupIcons.key: jsonEncode([
            {'name': 'A', 'icon': 'https://example.org/$v'}
          ])
        });
    await prefs.setString(key, data('old'));
    await expectLater(
        service.importSnapshot(data('new'), confirmReplace: (_) async {
          await prefs.setString(key, data('edited'));
          return true;
        }),
        throwsStateError);
    expect(prefs.getString(key), data('edited'));
  });

  test(
      'stale panel preserves native edits and removals while saving other changes',
      () {
    final result = ZashboardSettingsImportService.reconcile(
        '{"a":"old","b":"old"}',
        '{"a":"new"}',
        '{"a":"old","b":"old","c":"added"}');
    expect(jsonDecode(result), {'a': 'new', 'c': 'added'});
  });

  test(
      'rules and latency are shared per device and malformed icons are isolated',
      () async {
    final service = ZashboardSettingsImportService.instance;
    SharedPreferences.setMockInitialValues({'native_rules_show_now': true});
    final prefs = await SharedPreferences.getInstance();
    await service.importSnapshot(
        '{"config/display-now-node-in-rule":"false","config/low-latency":"120","config/medium-latency":"350"}',
        deviceId: 'A');
    final a = ZashboardSettingsImportService.display(prefs, 'A');
    expect(a[ZashboardSettingsImportService.showNow], 'false');
    expect(a[ZashboardSettingsImportService.low], '120');
    expect(a[ZashboardSettingsImportService.medium], '350');
    expect(
        ZashboardSettingsImportService.display(
            prefs, 'B')[ZashboardSettingsImportService.showNow],
        'true');
    expect(
        await service.sanitizeSnapshot(
            '{"config/icon-reflect-list":"bad","config/emoji":"true"}'),
        '{"config/emoji":"true"}');
  });

  test('simultaneous rule edits merge inside the write queue', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final generation = ConnectionSettingsStore.instance.deviceGeneration;
    const keys = [
      ZashboardSettingsImportService.showNow,
      ZashboardSettingsImportService.showDelay
    ];
    await Future.wait([
      for (final key in keys)
        ZashboardSettingsImportService.saveRule(
            prefs, 'A', generation, key, false)
    ]);
    final settings = ZashboardSettingsImportService.display(prefs, 'A');
    for (final key in keys) {
      expect(settings[key], 'false');
    }
  });
}
