import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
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

  testWidgets('native policy flags use the bundled atlas once on iOS',
      (tester) async {
    var reads = 0;
    final api = controller(MockClient((request) async {
      if (request.url.path != '/rules') return http.Response('', 404);
      reads++;
      return http.Response.bytes(
          utf8.encode(jsonEncode({
            'rules': [
              {'type': 'DOMAIN', 'proxy': 'route(🇨🇳 中国大陆)'},
              {'type': 'MATCH', 'proxy': '🇹🇼 台湾'}
            ]
          })),
          200);
    }));
    const atlasPath = 'assets/fonts/ProxlyFlags.png';
    final boundary = GlobalKey();
    await tester.pumpWidget(RepaintBoundary(
      key: boundary,
      child: MaterialApp(
        theme: ThemeData(platform: TargetPlatform.iOS),
        home: NativeRulesPage(service: api),
      ),
    ));
    await tester.pumpAndSettle();
    final context = tester.element(find.byType(NativeRulesPage));
    await tester
        .runAsync(() => precacheImage(const AssetImage(atlasPath), context));
    await tester.pumpAndSettle();
    for (final emoji in ['🇨🇳', '🇹🇼']) {
      final match = find.byKey(ValueKey(emoji));
      expect(match, findsOneWidget);
      final flag = tester.widget<Image>(match);
      expect((flag.image as AssetImage).assetName, atlasPath);
      expect(find.text(emoji), findsNothing);
    }
    final taiwan = tester.getRect(find.byKey(const ValueKey('🇹🇼')));
    await tester.runAsync(() async {
      final render =
          boundary.currentContext!.findRenderObject() as RenderRepaintBoundary;
      const scale = 3;
      final image = await render.toImage(pixelRatio: scale.toDouble());
      try {
        final pixels =
            (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!
                .buffer
                .asUint8List();
        final width = image.width;
        var red = 0;
        var blue = 0;
        for (var y = (taiwan.top * scale).ceil();
            y < taiwan.bottom * scale;
            y++) {
          for (var x = (taiwan.left * scale).ceil();
              x < taiwan.right * scale;
              x++) {
            final pixel = (y * width + x) * 4;
            if (pixels[pixel] > 150 &&
                pixels[pixel + 1] < 90 &&
                pixels[pixel + 2] < 100) {
              red++;
            }
            if (pixels[pixel] < 100 &&
                pixels[pixel + 1] < 100 &&
                pixels[pixel + 2] > 100) {
              blue++;
            }
          }
        }
        expect(red, greaterThan(20));
        expect(blue, greaterThan(10));
      } finally {
        image.dispose();
      }
    });
    expect(find.text('台湾', findRichText: true), findsOneWidget);
    expect(find.text('中国大陆', findRichText: true), findsOneWidget);
    expect(find.text('🇨🇳 中国大陆', findRichText: true), findsNothing);
    expect(find.byTooltip('Refresh rules'), findsNothing);
    expect(reads, 1);
  });

  testWidgets(
      'only provider cards have sync controls, independent of the title row',
      (tester) async {
    tester.view.physicalSize = const Size(360, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final writes = <String>[];
    var reads = 0;
    final api = controller(MockClient((request) async {
      if (request.method == 'PUT') {
        writes.add(request.url.path);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        return http.Response(
            '', request.url.path.endsWith('Other') ? 500 : 204);
      }
      if (request.url.path == '/rules') {
        reads++;
        return http.Response(
            '{"rules":[{"type":"RuleSet","payload":"A/B","proxy":"DIRECT"}]}',
            200);
      }
      if (request.url.path == '/providers/rules') {
        return http.Response(
            jsonEncode({
              'providers': {
                'A/B': {'vehicleType': 'HTTP', 'ruleCount': 42 + writes.length},
                'Other': {'vehicleType': 'HTTP'},
                'Local': {'vehicleType': 'Inline'}
              }
            }),
            200);
      }
      return http.Response('', 404);
    }));
    await tester.pumpWidget(MaterialApp(home: NativeRulesPage(service: api)));
    await tester.pumpAndSettle();
    expect(writes, isEmpty);
    final single = find.byTooltip('Update rule provider · A/B');
    expect(single, findsNothing);
    expect(find.byIcon(Icons.sync_rounded), findsNothing);
    expect(find.byIcon(Icons.refresh_rounded), findsNothing);
    await tester.tap(find.text('Rule providers').first);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.sync_rounded), findsNWidgets(2));
    expect(find.byIcon(Icons.refresh_rounded), findsNothing);
    expect(find.byTooltip('Update rule provider · Local'), findsNothing);
    final title = find.text('A/B');
    final count = find.textContaining('42');
    expect(tester.getTopLeft(count).dx - tester.getTopRight(title).dx,
        closeTo(8, .1));
    double gap(Finder name, String vehicle) =>
        tester.getTopLeft(find.text(vehicle).first).dy -
        tester.getBottomLeft(name).dy;
    expect(gap(title, 'HTTP'), closeTo(gap(find.text('Local'), 'Inline'), .1));
    expect(tester.getCenter(single).dy,
        greaterThan(tester.getBottomLeft(title).dy));
    await tester.tap(single);
    await tester.pump();
    await tester.tap(single);
    await tester.pumpAndSettle();
    expect(writes, ['/providers/rules/A%2FB']);
    expect(find.textContaining('43'), findsOneWidget);
    await tester.tap(find.byTooltip('Update rule provider · Other'));
    await tester.pumpAndSettle();
    expect(writes, ['/providers/rules/A%2FB', '/providers/rules/Other']);
    expect(reads, 3);
    expect(
        find.textContaining('Failed to update rule provider'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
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
