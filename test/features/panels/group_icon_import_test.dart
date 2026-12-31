import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:proxly/features/panels/group_icon_import.dart';
import 'package:proxly/features/panels/group_icons.dart';
import 'package:proxly/services/connection_settings_store.dart';
import 'package:proxly/services/zashboard_settings_import_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  const svg = '<svg xmlns="http://www.w3.org/2000/svg" width="32" height="16">'
      '<rect width="32" height="16" fill="blue"/></svg>';

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    messenger.setMockMethodCallHandler(channel, (_) async => null);
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('imports only group names and icon references and merges by exact name',
      () async {
    final store = ConnectionSettingsStore.instance;
    final prefs = await SharedPreferences.getInstance();
    final device = store.activeDevice?.id;
    final storageKey = ZashboardSettingsImportService.storageKeyFor(device);
    final untouched = {
      'config/language': 'zh-CN',
      'custom/value': '{"enabled":true}',
    };
    await prefs.setString(
        storageKey,
        jsonEncode({
          ...untouched,
          GroupIcons.key: jsonEncode([
            {
              'name': '🌐 Group',
              'icon': 'https://example.org/old.png',
              'uuid': 'keep-id'
            },
            {
              'name': 'Untouched',
              'icon': 'https://example.org/untouched.png',
              'uuid': 'other-id'
            },
          ]),
        }));

    final result = await GroupIconFiles.decodeZashboard(utf8.encode(jsonEncode({
      'config/language': 'en-US',
      'custom/value': 'ignore',
      'setup/api-list': '[{"secret":"not-imported"}]',
      GroupIcons.key: jsonEncode([
        {
          'name': '🌐 Group',
          'icon': 'https://example.org/new.svg',
          'uuid': 'ignore-id',
          'extra': 'discard'
        },
        {'name': 'Other', 'icon': 'http://example.org/bad.png'},
        {'name': 'Other', 'icon': 'https://user:pass@example.org/bad.png'},
      ]),
    })));
    expect(result.skipped, 2);
    expect(result.icons, {'🌐 Group': 'https://example.org/new.svg'});
    final saved = await GroupIcons.mergeOverrides(
      device: device,
      generation: store.deviceGeneration,
      changes: result.icons,
    );
    expect(saved['🌐 Group'], {
      'name': '🌐 Group',
      'icon': 'https://example.org/new.svg',
      'uuid': 'keep-id',
    });
    expect(saved['Untouched']?['uuid'], 'other-id');
    final root = jsonDecode(prefs.getString(storageKey)!) as Map;
    root.remove(GroupIcons.key);
    expect(root, untouched);
  });

  test('keeps vector SVG data regardless of the Zashboard encoding', () async {
    final result = await GroupIconFiles.decodeZashboard(utf8.encode(jsonEncode({
      GroupIcons.key: [
        {'name': 'Raw', 'icon': 'data:image/svg+xml,$svg'},
        {
          'name': 'Escaped',
          'icon': 'data:image/svg+xml,${Uri.encodeComponent(svg)}'
        },
        {
          'name': 'Base64',
          'icon': 'data:image/svg+xml;base64,${base64Encode(utf8.encode(svg))}'
        },
      ],
    })));
    expect(result.skipped, 0);
    expect(result.icons.keys, ['Raw', 'Escaped', 'Base64']);
    for (final icon in result.icons.values) {
      final data = UriData.parse(icon);
      expect(data.mimeType, 'image/svg+xml');
      expect(data.isBase64, isTrue);
      expect(utf8.decode(data.contentAsBytes()), svg);
    }
  });

  test('rejects JavaScript and returns no icons for unrelated JSON', () async {
    await expectLater(
      GroupIconFiles.decodeZashboard(
          Uint8List.fromList('const settings = {};'.codeUnits)),
      throwsFormatException,
    );
    final result = await GroupIconFiles.decodeZashboard(
        utf8.encode('{"config/language":"en-US"}'));
    expect(result.icons, isEmpty);
  });
}
