import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:proxly/features/panels/native_rules_page.dart';
import 'package:proxly/l10n/app_locale.dart';
import 'package:proxly/services/clash_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    await AppLocaleController.instance.load();
  });

  ClashService controller(MockClient client) => ClashService.forTesting(
        config: const ClashConfig(host: '192.168.1.1:9090', token: ''),
        client: client,
      );

  testWidgets(
      'rules show a short chain, keep cards read-only and remember display toggles',
      (tester) async {
    tester.view.physicalSize = const Size(360, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = controller(MockClient((request) async {
      expect(request.method, 'GET');
      final response = switch (request.url.path) {
        '/rules' => {
            'rules': [
              {
                'type': 'DOMAIN',
                'payload': 'z.example',
                'proxy': 'route(Work)'
              },
              {'type': 'IP-CIDR', 'payload': '10.0.0.0/8', 'proxy': 'DIRECT'},
              {'type': 'DOMAIN', 'payload': 'a.example', 'proxy': 'Work'},
            ]
          },
        '/proxies' => {
            'proxies': {
              'Work': {
                'type': 'Selector',
                'all': ['Nested', 'Test B'],
                'now': 'Nested'
              },
              'Nested': {
                'type': 'Selector',
                'all': ['Test A'],
                'now': 'Test A',
              },
              'Test A': {
                'type': 'Shadowsocks',
                'history': [
                  {'delay': 62}
                ]
              },
            }
          },
        '/providers/rules' => {
            'providers': {
              'Local list': {
                'behavior': 'domain',
                'ruleCount': 42,
                'vehicleType': 'HTTP'
              },
            }
          },
        _ => throw StateError('Unexpected request'),
      };
      return http.Response(jsonEncode(response), 200);
    }));
    await tester.pumpWidget(MaterialApp(home: NativeRulesPage(service: api)));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('z.example')).dy,
        lessThan(tester.getTopLeft(find.text('a.example')).dy));
    expect(find.byIcon(Icons.hub_outlined), findsNothing);

    expect(find.text('62 ms'), findsNWidgets(2));
    expect(find.text('Nested'), findsNothing);
    expect(find.text('Test A'), findsNWidgets(2));
    await tester.tap(find.text('z.example'));
    await tester.pumpAndSettle();
    expect(find.text('Test B'), findsNothing);
    await tester.tap(find.byTooltip('Rule settings'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Rule style'), findsNothing);
    expect(find.byType(Switch), findsNWidgets(2));
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(
        (await SharedPreferences.getInstance())
            .getBool('native_rules_show_now'),
        isFalse);
    expect(find.text('Test A'), findsNothing);
    await tester.enterText(find.byType(TextField), 'DOMAIN ^a[.]');
    await tester.pumpAndSettle();
    expect(find.text('z.example'), findsNothing);
    expect(find.text('a.example', findRichText: true), findsOneWidget);
    expect(find.text('3'), findsWidgets);
    await tester.tap(find.byTooltip('Clear'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Rule providers').first);
    await tester.pumpAndSettle();
    expect(find.text('Local list'), findsNothing);
    await tester.tap(find.text('Rule providers').first);
    await tester.pumpAndSettle();
    expect(find.text('Local list'), findsOneWidget);
    expect(find.textContaining('42'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'missing');
    await tester.pumpAndSettle();
    expect(find.text('No matching rule providers'), findsOneWidget);
  });

  testWidgets('a controller without provider support still shows rules',
      (tester) async {
    final api = controller(MockClient((request) async {
      if (request.url.path != '/rules') return http.Response('', 404);
      return http.Response(
          '{"rules":[{"type":"MATCH","payload":"","proxy":"DIRECT"}]}', 200);
    }));
    await tester.pumpWidget(MaterialApp(home: NativeRulesPage(service: api)));
    await tester.pumpAndSettle();
    expect(find.text('MATCH'), findsOneWidget);
    expect(find.text('Rule providers'), findsNothing);
    expect(find.text('Could not load rule providers'), findsNothing);
  });
}
