import 'package:proxly/widgets/app_buttons.dart';
import 'package:proxly/widgets/adaptive_ui.dart';
import 'dart:async';
import 'package:proxly/l10n/app_locale.dart';
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:proxly/features/panels/group_icons.dart';
import 'package:proxly/features/panels/proxy_latency.dart';
import 'package:proxly/features/panels/proxy_provider_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:proxly/features/panels/native_proxies.dart';
import 'package:proxly/features/panels/native_connections.dart';
import 'package:proxly/services/clash_data_hub.dart';
import 'package:proxly/services/clash_service.dart';
import 'package:proxly/services/connection_panel_preferences.dart';
import 'package:proxly/services/connection_settings_store.dart';
import 'package:proxly/services/zashboard_settings_import_service.dart';
import 'package:proxly/theme/app_theme.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('group labels, shared icon mapping and latest core latency history',
      () async {
    expect(GroupIcons.label('🇭🇰 香港'), ('香港', '🇭🇰'));
    final map = GroupIcons.parse(jsonEncode({
      GroupIcons.key: jsonEncode([
        {'name': 'Tokyo', 'icon': 'https://example.com/x.png'}
      ])
    }));
    expect(map['Tokyo']?['icon'], 'https://example.com/x.png');
    final delays = ProxyLatency();
    void refresh(int ms) => delays.reconcile({
          'Berlin': {
            'history': [
              {'delay': 100},
              {'delay': ms}
            ]
          }
        }, providers: false);
    refresh(46);
    expect(delays['Berlin'], 46);
    refresh(0);
    expect(delays['Berlin'], 0);
    delays.reconcile({}, providers: false);
    expect(delays['Berlin'], isNull);
  });
  const config = ClashConfig(host: 'router.lan:9090', token: 'local');
  test('resolve selected outbound, exclude rejects and stop on cycles', () {
    final catalog = {
      'root': {'now': 'sub'},
      'sub': {'now': 'node'},
      'node': {'type': 'SS'},
      'deny': {'type': 'RejectDrop'},
      'cycle': {'now': 'cycle'}
    };
    expect(ProxyLatency.target(catalog, 'root'), 'node');
    expect(ProxyLatency.target(catalog, 'deny'), isNull);
    expect(ProxyLatency.target(catalog, 'cycle'), isNull);
  });
  testWidgets('missing and failed inline group images reserve no width',
      (tester) async {
    expect(GroupIcons.marker('No icon', overrides: const {}, catalog: const {}),
        isNull);
    expect(
        GroupIcons.marker('Unsupported', overrides: const {}, catalog: const {
          'Unsupported': {'icon': 'http://example.invalid/icon.png'},
        }),
        isNull);
    const failed = Key('failed-marker');
    const actual = Key('actual-marker');
    await tester.pumpWidget(MaterialApp(
      home: Center(
          child: Row(mainAxisSize: MainAxisSize.min, children: [
        KeyedSubtree(
            key: failed,
            child: GroupIcons.marker('Failed',
                overrides: const {},
                catalog: const {
                  'Failed': {'icon': 'data:image/png;base64,AA=='},
                })!),
        const Text('Failed'),
        KeyedSubtree(
            key: actual,
            child: GroupIcons.marker('🌐 Group',
                overrides: const {}, catalog: const {})!),
      ])),
    ));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byKey(failed)), Size.zero);
    expect(tester.getSize(find.byKey(actual)).width, greaterThan(0));
  });

  testWidgets('the node toolbar edits the current device group icon mapping',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    await AppLocaleController.instance.load();
    const secureChannel =
        MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(secureChannel, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(secureChannel, null));
    final device = ConnectionSettingsStore.instance.activeDevice?.id;
    final prefs = await SharedPreferences.getInstance();
    final storageKey = ZashboardSettingsImportService.storageKeyFor(device);
    await prefs.setString(
        storageKey,
        jsonEncode({
          'config/show-traffic': 'true',
          GroupIcons.key: jsonEncode([
            {
              'name': 'Other',
              'icon': 'https://example.invalid/other.png',
              'uuid': 'old-id'
            },
          ]),
        }));
    final api = ClashService.forTesting(
      config: config,
      client: MockClient((request) async => http.Response(
            request.url.path == '/proxies'
                ? '{"proxies":{"Alpha":{"type":"Selector","all":["DIRECT"],"now":"DIRECT"}}}'
                : '{"providers":{}}',
            200,
          )),
    );
    await tester.pumpWidget(MaterialApp(
      home: NativeProxies(
          active: true, service: api, loadProviderConfig: () async => []),
    ));
    await tester.pumpAndSettle();

    final trigger = find.byTooltip('Proxy group icons');
    expect(tester.getCenter(trigger).dx,
        greaterThan(tester.getCenter(find.byType(TextField)).dx));
    Future<void> chooseAlpha() async {
      await tester.tap(trigger);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Choose a proxy group'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(MenuItemButton, 'Alpha'));
      await tester.pumpAndSettle();
    }

    await chooseAlpha();
    expect(find.text('Import Zashboard settings'), findsOneWidget);
    final address = find.widgetWithText(TextField, 'Icon URL').first;
    await tester.enterText(address, 'http://example.invalid/x.png');
    await tester.pump();
    await tester.tap(find.byTooltip('Add group icon'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a valid HTTPS image URL.'), findsOneWidget);
    expect(GroupIcons.read(prefs, device).containsKey('Alpha'), isFalse);

    const icon = 'https://example.invalid/x.png';
    await tester.enterText(address, icon);
    await tester.pump();
    await tester.tap(find.byTooltip('Add group icon'));
    await tester.pumpAndSettle();
    final stored = GroupIcons.read(prefs, device);
    expect(stored['Alpha']?['icon'], icon);
    expect(stored['Alpha']?['uuid'], isA<String>());
    expect(stored['Other']?['uuid'], 'old-id');
    expect(jsonDecode(prefs.getString(storageKey)!)['config/show-traffic'],
        'true');

    expect(find.text('Proxy group icons'), findsOneWidget);
    final remove = find.byTooltip('Remove icon').last;
    await tester.ensureVisible(remove);
    await tester.tap(remove);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove icon'));
    await tester.pumpAndSettle();
    expect(GroupIcons.read(prefs, device).keys, ['Other']);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Subscriptions'));
    await tester.pumpAndSettle();
    expect(trigger, findsNothing);
  });

  testWidgets('group and member order, selection and group delay',
      (tester) async {
    tester.view.physicalSize = const Size(320, 620);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    String selected = 'Tokyo';
    final api = ClashService.forTesting(
        config: config,
        client: MockClient((request) async {
          expect(request.headers['Authorization'], 'Bearer local');
          final path = request.url.pathSegments;
          if (request.method == 'PUT') {
            expect(path, ['proxies', 'Z / A']);
            selected = jsonDecode(request.body)['name'];
            return http.Response('', 204);
          }
          if (path.last == 'delay') {
            expect(path.first, 'proxies');
            expect(request.url.queryParameters['timeout'], '2000');
            return http.Response(
                jsonEncode({'delay': path[1] == 'Tokyo' ? 82 : 46}), 200);
          }
          return http.Response(
              jsonEncode({
                'proxies': {
                  'Alpha': {
                    'type': 'Selector',
                    'all': ['Tokyo'],
                    'now': 'Tokyo'
                  },
                  'GLOBAL': {
                    'type': 'Selector',
                    'all': ['Z / A', 'Alpha'],
                    'now': 'Alpha'
                  },
                  'Z / A': {
                    'type': 'Selector',
                    'all': ['Tokyo', 'Berlin'],
                    'now': selected
                  },
                  'Tokyo': {'type': 'SS'},
                  'Berlin': {'type': 'VMess'}
                }
              }),
              200);
        }));
    await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light(),
        home: NativeProxies(active: true, service: api)));
    await tester.pumpAndSettle();
    expect(tester.getCenter(find.text('Z / A')).dy,
        lessThan(tester.getCenter(find.text('Alpha').first).dy));
    expect(find.text('Berlin'), findsNothing);
    expect(find.byIcon(Icons.bolt_rounded), findsNothing);
    expect(find.byIcon(Icons.rule_rounded), findsNothing);
    expect(find.byIcon(Icons.add_photo_alternate_outlined), findsNothing);
    expect(find.byIcon(Icons.inventory_2_outlined), findsNothing);
    expect(find.text('Selector'), findsNWidgets(3));
    expect(
        tester.getCenter(find.text('Selector').first).dx,
        lessThan(tester
            .getCenter(find.byIcon(Icons.chevron_right_rounded).first)
            .dx));
    final start = tester.getTopLeft(find.text('Alpha').first).dy;
    await tester.tap(find.text('Z / A'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 140));
    Finder node(String name) => find
        .byWidgetPredicate((w) => w is AdaptiveMarqueeText && w.text == name);
    Future<void> finish() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump();
    }

    final middle = tester.getTopLeft(find.text('Alpha').first).dy;
    await finish();
    expect(find.text('Selector'), findsNWidgets(2));
    expect(middle, greaterThan(start));
    expect(middle, lessThan(tester.getTopLeft(find.text('Alpha').first).dy));
    expect(find.byTooltip(tr('测速')), findsNWidgets(2));
    expect(tester.getCenter(node('Tokyo')).dx,
        lessThan(tester.getCenter(node('Berlin')).dx));
    await tester.tap(find.text('Z / A'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final reversing = tester.getTopLeft(find.text('Alpha').first).dy;
    await tester.tap(find.text('Z / A'));
    await tester.pump();
    expect(tester.getTopLeft(find.text('Alpha').first).dy,
        closeTo(reversing, 0.5));
    await finish();
    await tester.tap(node('Berlin'));
    await finish();
    expect(selected, 'Berlin');
    expect(node('Berlin'), findsOneWidget);
    await tester.tap(find.byTooltip(tr('整组测速')).first);
    await finish();
    expect(find.text('46 ms'), findsOneWidget);
    expect(
        find.textContaining(
            tr('测速完成，{success} 个成功，{failure} 个超时').split('{success}').first),
        findsOneWidget);
    await tester.tap(find.byIcon(Icons.my_location_rounded));
    await finish();
    await tester.tap(find.text('Alpha').first);
    await finish();
    expect(node('Tokyo'), findsNWidgets(2));
    await tester.tap(find.text('Z / A'));
    await finish();
    expect(node('Berlin'), findsNothing);
    expect(find.text('46 ms'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'berlin');
    await finish();
    expect(find.text('Z / A'), findsNothing);
    await tester.enterText(find.byType(TextField), 'Z / A');
    await finish();
    expect(find.text('Z / A'), findsNWidgets(2));
    expect(node('Berlin'), findsNothing);
    expect(node('Tokyo'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
      'old history never triggers probes and manual tests show progress',
      (tester) async {
    final batch = Completer<http.Response>(),
        single = Completer<http.Response>();
    var oldDelay = 28;
    var batches = 0;
    final api = ClashService.forTesting(
        config: config,
        client: MockClient((req) async {
          if (req.url.path.endsWith('/delay')) {
            if (req.url.pathSegments[1] == 'old') {
              expect(req.url.queryParameters['url'],
                  'https://www.gstatic.com/generate_204');
              batches++;
              return batch.future;
            }
            expect(req.url.queryParameters['url'],
                'https://connectivitycheck.platform.hicloud.com/generate_204');
            return single.future;
          }
          return http.Response(
              '{"proxies":{"old":{"type":"VMess","udp":true,"history":[{"time":"2000-01-01T00:00:00Z","delay":$oldDelay}]},"new":{"type":"Direct"},"Test":{"type":"Selector","all":["old","new"]}}}',
              200);
        }));
    await tester.pumpWidget(
        MaterialApp(home: NativeProxies(active: true, service: api)));
    await tester.pumpAndSettle();
    expect(batches, 0);
    await tester.tap(find.text('Test'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(minutes: 6));
    expect(batches, 0);
    expect(find.text(tr('搜索节点组')), findsOneWidget);
    expect(find.text('vmess / udp'), findsOneWidget);
    expect(tester.getCenter(find.text('vmess / udp')).dy,
        closeTo(tester.getCenter(find.text('28 ms')).dy, 1));
    await tester.tap(find.text('28 ms'));
    await tester.pump();
    expect(batches, 1);
    oldDelay = 49;
    batch.complete(http.Response('{"delay":49}', 200));
    await tester.pumpAndSettle();
    expect(find.text('49 ms'), findsOneWidget);
    await tester.tap(find.byTooltip(tr('测速')));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    single.complete(http.Response('{"delay":81}', 200));
    await tester.pumpAndSettle();
    expect(find.text('81 ms'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'missing');
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('Test'), findsNothing);
    await tester.tapAt(const Offset(180, 400));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<EditableText>(find.byType(EditableText))
            .focusNode
            .hasFocus,
        isFalse);
    expect(find.text('missing'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('subscription groups use provider membership and latency API',
      (tester) async {
    final updating = Completer<http.Response>();
    var requests = 0;
    final api = ClashService.forTesting(
        config: config,
        client: MockClient((request) async {
          final path = request.url.pathSegments;
          if (request.method == 'PUT') {
            expect(path, ['providers', 'proxies', 'Airport']);
            requests++;
            return updating.future;
          }
          if (path.last == 'healthcheck') {
            expect(path,
                ['providers', 'proxies', 'Airport', 'Tokyo', 'healthcheck']);
            return http.Response('{"delay":410}', 200);
          }
          if (path.first == 'providers') {
            return http.Response(
                '{"providers":{"default":{"vehicleType":"HTTP","proxies":[]},"Synthetic":{"vehicleType":"Compatible","proxies":[]},"Airport":{"vehicleType":"HTTP","updatedAt":"2026-12-20T08:15:00","subscriptionInfo":{"Upload":128,"Download":128,"Total":1024},"proxies":[{"name":"Tokyo","type":"SS"},{"name":"Osaka","type":"SS","alive":true,"history":[{"delay":123}]}]},"Private":{"vehicleType":"HTTP","proxies":[]}}}',
                200);
          }
          return http.Response('{"proxies":{}}', 200);
        }));
    await tester.pumpWidget(MaterialApp(
        home: NativeProxies(
            active: true,
            service: api,
            loadProviderConfig: () async => ProxyProviderConfig.parse(
                  'proxy-providers:\n  Private: {type: http, url: "https://sub.example/private"}\n  Airport: {type: http, url: "http://sub.example/airport"}',
                ))));
    await tester.pumpAndSettle();
    await tester.tap(find.text(tr('订阅')));
    await tester.pumpAndSettle();
    expect(find.text('default'), findsNothing);
    expect(find.text('Synthetic'), findsNothing);
    expect(find.text(tr('搜索订阅组')), findsOneWidget);
    expect(find.text('Airport'), findsOneWidget);
    expect(tester.getCenter(find.text('Private')).dy,
        lessThan(tester.getCenter(find.text('Airport')).dy));
    expect(find.text('HTTP'), findsNWidgets(2));
    expect(find.text('HTTPS'), findsNothing);
    final count = find.text('1/2');
    expect(
        tester.widget<Text>(count).semanticsLabel,
        tr('{available}/{total} 个节点可用')
            .replaceAll('{available}', '1')
            .replaceAll('{total}', '2'));
    expect(find.text('256B / 1.0KB'), findsOneWidget);
    expect(find.textContaining(tr('更新于 {time}').split('{time}').first),
        findsOneWidget);
    expect(
        tester
            .widget<LinearProgressIndicator>(
                find.byType(LinearProgressIndicator))
            .value,
        .25);
    expect(find.text('Tokyo'), findsNothing);
    final update = find.byTooltip(tr('更新订阅')).last;
    final speed = find.byTooltip(tr('整组测速'));
    final header = [
      find.text('Airport'),
      find.text('HTTP').last,
      count,
      speed,
      update,
    ].map(tester.getRect).toList();
    for (var i = 1; i < header.length; i++) {
      expect(header[i].left, greaterThanOrEqualTo(header[i - 1].right));
      expect(header[i].center.dy, closeTo(header.first.center.dy, 1));
    }
    // The gap includes the type badge's inner padding.
    expect(header[1].left - header[0].right, closeTo(13, 1));
    await tester.tap(update);
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.tap(update);
    expect(requests, 1);
    await tester.tap(find.text(tr('节点')));
    await tester.pump();
    expect(find.text(tr('搜索节点组')), findsOneWidget);
    await tester.tap(find.text(tr('订阅')));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(requests, 1);
    updating.complete(http.Response('', 204));
    await tester.pumpAndSettle();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Tokyo'), findsNothing);
    await tester.tap(find.text('Airport'));
    await tester.pumpAndSettle();
    expect(tester.getRect(update), header.last);
    expect(tester.getRect(speed), header[3]);
    expect(find.text('Tokyo'), findsOneWidget);
    expect(find.text('ss'), findsNWidgets(2));
    await tester.tap(find.byTooltip(tr('测速')));
    await tester.pumpAndSettle();
    expect(find.text('410 ms'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('long provider names scroll without shifting collapsed actions',
      (tester) async {
    tester.view.physicalSize = const Size(320, 620);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final locale = AppLocaleController.instance;
    final previous = locale.language;
    addTearDown(() => locale.setLanguage(previous));
    await locale.setLanguage(AppLanguage.simplifiedChinese);
    const title = 'Long subscription name that must scroll';
    final probe = Completer<http.Response>();
    var requests = 0;
    final api = ClashService.forTesting(
      config: config,
      client: MockClient((req) async {
        if (req.url.path.endsWith('/healthcheck')) {
          expect(req.url.pathSegments,
              ['providers', 'proxies', title, 'Tokyo', 'healthcheck']);
          requests++;
          return probe.future;
        }
        return http.Response(
            req.url.path == '/providers/proxies'
                ? '{"providers":{"$title":{"vehicleType":"HTTP","proxies":[{"name":"Tokyo","type":"SS"}]}}}'
                : '{"proxies":{}}',
            200);
      }),
    );
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.dark(),
      builder: (context, child) => MediaQuery(
        data:
            MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(1.5)),
        child: child!,
      ),
      home: NativeProxies(
          active: true, service: api, loadProviderConfig: () async => []),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('订阅'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 750));
    final name = find
        .byWidgetPredicate((w) => w is AdaptiveMarqueeText && w.text == title);
    final speed = find.byTooltip('整组测速');
    final update = find.byTooltip('更新订阅');
    final fixed = [find.text('HTTP'), find.text('0/1'), speed, update];
    final positions = fixed.map(tester.getRect).toList();
    expect(tester.getRect(name).right, lessThanOrEqualTo(positions.first.left));
    expect(tester.getSize(name).width, greaterThan(24));
    expect(positions.last.right, lessThanOrEqualTo(320));
    final initial = tester.getTopLeft(find.text(title).first);
    await tester.pump(const Duration(seconds: 2));
    expect(tester.getTopLeft(find.text(title).first).dx, lessThan(initial.dx));
    expect(fixed.map(tester.getRect), positions);
    await tester.tap(speed);
    await tester.pump();
    await tester.tap(speed);
    await tester.pump(const Duration(milliseconds: 300));
    expect(requests, 1);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('Tokyo'), findsNothing);
    probe.complete(http.Response('{"delay":72}', 200));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('1/1'), findsOneWidget);
    expect(find.text('Tokyo'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
      'titles switch during loading and reuse one catalog and YAML read',
      (tester) async {
    final catalog = Completer<http.Response>();
    final order = Completer<List<String>>();
    var reads = 0, providers = 0, configs = 0;
    final api = ClashService.forTesting(
      config: config,
      client: MockClient((request) async {
        if (request.url.path == '/providers/proxies') {
          providers++;
          return http.Response(
              '{"providers":{"First":{"proxies":[]},"Second":{"proxies":[]}}}',
              200);
        }
        reads++;
        return catalog.future;
      }),
    );
    Widget panel(bool active) => MaterialApp(
          home: NativeProxies(
            active: active,
            service: api,
            loadProviderConfig: () {
              configs++;
              return order.future;
            },
          ),
        );
    Future<void> switchTo(String label, String hint) async {
      await tester.tap(find.text(tr(label)));
      await tester.pump();
      expect(find.text(tr(hint)), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 32));
    }

    await tester.pumpWidget(panel(true));
    await tester.pump();
    expect(configs, 1);
    await switchTo('订阅', '搜索订阅组');
    await switchTo('节点', '搜索节点组');
    catalog.complete(http.Response('{"proxies":{"Group":{"all":[]}}}', 200));
    await tester.pumpAndSettle();
    expect(find.text('Group'), findsOneWidget);
    await switchTo('订阅', '搜索订阅组');
    expect(find.text('First'), findsNothing);
    expect(find.text('Second'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await switchTo('节点', '搜索节点组');
    await switchTo('订阅', '搜索订阅组');
    expect([reads, providers, configs], [1, 1, 1]);
    order.complete(['Second', 'First']);
    await tester.pumpAndSettle();
    expect(tester.getCenter(find.text('Second')).dy,
        lessThan(tester.getCenter(find.text('First')).dy));
    await switchTo('节点', '搜索节点组');
    await switchTo('订阅', '搜索订阅组');
    await tester.pumpAndSettle();
    expect([reads, providers, configs], [1, 1, 1]);
    await tester.pumpWidget(panel(false));
    await tester.pumpWidget(panel(true));
    await tester.pumpAndSettle();
    expect([reads, providers, configs], [2, 2, 2]);
  });
  testWidgets('provider failures retry on entry without blocking the nodes tab',
      (tester) async {
    var attempts = 0;
    final api = ClashService.forTesting(
      config: config,
      client: MockClient((request) async {
        if (request.url.path != '/providers/proxies') {
          return http.Response('{"proxies":{"Group":{"all":[]}}}', 200);
        }
        attempts++;
        if (attempts < 3) return http.Response('', 503);
        return http.Response('{"providers":{"Recovered":{"proxies":[]}}}', 200);
      }),
    );
    await tester.pumpWidget(MaterialApp(
        home: NativeProxies(
            active: true, service: api, loadProviderConfig: () async => [])));
    await tester.pumpAndSettle();
    expect(find.text('Group'), findsOneWidget);
    expect(find.text(tr('重试')), findsNothing);
    await tester.tap(find.text(tr('订阅')));
    await tester.pumpAndSettle();
    expect(find.text(tr('重试')), findsOneWidget);
    await tester.tap(find.text(tr('节点')));
    await tester.pumpAndSettle();
    expect(find.text('Group'), findsOneWidget);
    expect(find.text(tr('重试')), findsNothing);
    await tester.tap(find.text(tr('订阅')));
    await tester.pumpAndSettle();
    expect(find.text('Recovered'), findsOneWidget);
    expect(attempts, 3);
  });
  testWidgets(
      'title underline springs on tap, tracks drag and respects reduced motion',
      (tester) async {
    final api = ClashService.forTesting(
      config: config,
      client: MockClient(
          (_) async => http.Response('{"proxies":{},"providers":{}}', 200)),
    );
    final load = Completer<List<String>>();
    Widget app(bool reduced) => MaterialApp(
          theme: AppTheme.light(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
            child: child!,
          ),
          home: NativeProxies(
              active: true,
              service: api,
              loadProviderConfig: () => load.future),
        );
    await tester.pumpWidget(app(false));
    await tester.pumpAndSettle();
    final nodes = find.text(tr('节点'));
    final providers = find.text(tr('订阅'));
    final marker = find.byKey(const ValueKey('proxy-title-indicator'));
    final toolbar = find.ancestor(of: nodes, matching: find.byType(AppBar));
    final toolbarState = tester.state(toolbar);
    final toolbarBounds = tester.getRect(toolbar);
    final searchField =
        tester.state<EditableTextState>(find.byType(EditableText));
    final left = tester.getCenter(nodes).dx;
    final right = tester.getCenter(providers).dx;
    double x() => tester.getCenter(marker).dx;
    expect(x(), closeTo(left, .1));
    expect(tester.getTopLeft(marker).dy,
        greaterThan(tester.getBottomLeft(nodes).dy));
    expect(tester.widget<Text>(nodes).style?.fontSize,
        AppControlLayout.pageTitle.fontSize);
    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.tap(providers);
    await tester.pump();
    expect(find.text(tr('搜索节点组')), findsOneWidget);
    expect(searchField.widget.focusNode.hasFocus, isFalse);
    await tester.tap(providers);
    await tester.pump();
    expect(find.text(tr('搜索订阅组')), findsOneWidget);
    expect(tester.state(toolbar), same(toolbarState));
    expect(tester.getRect(toolbar), toolbarBounds);
    expect(tester.state<EditableTextState>(find.byType(EditableText)),
        same(searchField));
    final selectedTitle = tester.widget<Text>(providers);
    await tester.pump(const Duration(milliseconds: 60));
    expect(x(), inExclusiveRange(left, right));
    expect(tester.widget<Text>(providers), same(selectedTitle));
    await tester.pump(const Duration(milliseconds: 115));
    expect(x(), greaterThan(right));
    load.complete([]);
    await tester.pumpAndSettle();
    expect(x(), closeTo(right, .1));
    expect(find.text(tr('搜索订阅组')), findsOneWidget);
    final drag = await tester.startGesture(tester.getCenter(providers));
    await drag.moveBy(Offset((left - right) * .4, 0));
    await tester.pump();
    expect(x(), inExclusiveRange(left, right));
    await drag.moveTo(tester.getCenter(nodes));
    await drag.up();
    await tester.pumpAndSettle();
    expect(x(), closeTo(left, .1));
    expect(find.text(tr('搜索节点组')), findsOneWidget);
    await tester.pumpWidget(app(true));
    await tester.tap(providers);
    await tester.pump();
    expect(x(), closeTo(right, .1));
    await tester.pumpAndSettle();
  });
  testWidgets(
      'connection card uses per-connection byte deltas and pauses when hidden',
      (tester) async {
    tester.view.physicalSize = const Size(360, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      for (final tablet in [false, true])
        ConnectionPanelPreferences.storageKey(
                tablet, ConnectionSettingsStore.instance.activeDevice?.id):
            jsonEncode({
          'config/connection-card-lines':
              '[["chains","close"],["host","dlSpeed","ulSpeed"],["connectTime"]]',
          'config/proxy-chain-direction': 'reverse',
        }),
    });
    var calls = 0;
    var inner = false;
    final api = ClashService.forTesting(
        config: config,
        client: MockClient((request) async {
          calls++;
          return http.Response(
              jsonEncode({
                'connections': [
                  {
                    'id': 'id',
                    'metadata': {
                      if (inner) 'type': 'Inner' else 'sourceIP': '10.0.0.1',
                      'host': 'example.com'
                    },
                    'chains': ['Tokyo', 'Region', 'Proxy'],
                    'rule': 'Match',
                    'download': calls * 1024,
                    'start': DateTime.now()
                        .subtract(const Duration(days: 3, hours: 1))
                        .toIso8601String()
                  }
                ]
              }),
              200);
        }));
    final hub = ClashDataHub.forTesting(
        service: api, now: () => DateTime.utc(2026, 1, 1, 0, 0, calls));
    addTearDown(hub.dispose);
    Widget app(bool active) => MaterialApp(
        theme: AppTheme.dark(),
        home: NativeConnections(active: active, hub: hub));
    await tester.pumpWidget(app(true));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(calls, 2);
    expect(find.textContaining("1.0KB/s", findRichText: true), findsOneWidget);
    expect(find.text('example.com'), findsOneWidget);
    Finder chainText(String expected) => find.byWidgetPredicate((widget) =>
        widget is Text &&
        widget.textSpan?.toPlainText(includePlaceholders: false) == expected);
    final chain = chainText('Tokyo → Region → Proxy');
    expect(chain, findsOneWidget);
    final connectedChain = tester.widget<Text>(chain).textSpan as TextSpan;
    expect(connectedChain.children!.whereType<WidgetSpan>(), isEmpty);
    expect(tester.getTopLeft(chain).dy,
        lessThan(tester.getTopLeft(find.text('example.com')).dy));
    expect(find.text(tr('3天前')), findsOneWidget);
    expect(find.byTooltip(tr('连接设置')), findsNothing);
    await tester.tap(find.byTooltip(tr('显示简短代理链')));
    await tester.pumpAndSettle();
    expect(chainText('Proxy → Tokyo'), findsOneWidget);
    await tester.tap(find.text(tr('全部')));
    await tester.pumpAndSettle();
    expect(find.text('1/1'), findsOneWidget);
    await tester.tap(find.text(tr('已关闭')));
    await tester.pump();
    expect(find.text('example.com'), findsNothing);
    expect(find.text('0'), findsOneWidget);
    await tester.tap(find.text(tr('活跃')));
    await tester.pump();
    expect(find.text('example.com'), findsOneWidget);
    expect(find.text('10.0.0.1'), findsNothing);
    final titleBar =
        tester.widget<Scaffold>(find.byType(Scaffold)).appBar as AppBar;
    expect((titleBar.title as Text).data, tr('连接'));
    expect(titleBar.actions, isNull);
    expect(find.text(tr('连接时间')), findsOneWidget);
    await tester.tap(find.byTooltip(tr('排序')));
    await tester.pumpAndSettle();
    expect(
        find.byWidgetPredicate((widget) =>
            widget is SizedBox &&
            widget.width == 32 &&
            widget.child is Divider),
        findsNWidgets(2));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text(tr('搜索连接')), findsOneWidget);
    final searchCenter = tester.getCenter(find.byType(TextField));
    final sourceCenter = tester.getCenter(find.byTooltip(tr('来源 IP')));
    final pauseCenter = tester.getCenter(find.byTooltip(tr('暂停刷新连接')));
    expect(searchCenter.dy, greaterThan(sourceCenter.dy));
    expect(tester.getSize(find.byType(TextField)).width, greaterThan(300));
    expect(sourceCenter.dx, lessThan(pauseCenter.dx));
    expect(sourceCenter.dy, closeTo(pauseCenter.dy, 1));
    expect(tester.getCenter(find.text(tr('活跃'))).dy,
        closeTo(tester.getCenter(find.text('1')).dy, 0.5));
    await tester.enterText(find.byType(TextField), 'missing');
    await tester.pump();
    expect(find.text('example.com'), findsNothing);
    await tester.enterText(find.byType(TextField), 'match');
    await tester.pump();
    await tester.tap(find.text('example.com'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('app_sheet_drag_handle')), findsNothing);
    expect(
        tester
            .widget<EditableText>(find.byType(EditableText))
            .focusNode
            .hasFocus,
        isFalse);
    await tester.tap(find.text('example.com'));
    await tester.pumpAndSettle();
    expect(find.textContaining('10.0.0.1', findRichText: true), findsOneWidget);
    expect(find.textContaining('Match', findRichText: true), findsOneWidget);
    expect(find.byKey(const ValueKey('app_sheet_drag_handle')), findsOneWidget);
    await tester.tap(find.text(tr('详情')));
    await tester.pumpAndSettle();
    expect(
        find.byWidgetPredicate((widget) =>
            widget is SelectableText &&
            widget.data?.contains('"sourceIP": "10.0.0.1"') == true),
        findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<EditableText>(find.byType(EditableText))
            .focusNode
            .hasFocus,
        isFalse);
    final sourceWidth = tester.getSize(find.byTooltip(tr('来源 IP'))).width;
    inner = true;
    final beforePause = calls;
    await tester.tap(find.byTooltip(tr('暂停刷新连接')));
    await tester.pump(const Duration(seconds: 2));
    expect(calls, beforePause);
    await tester.tap(find.byTooltip(tr('继续刷新连接')));
    await tester.pump();
    expect(calls, beforePause + 1);
    await tester.pump();
    expect(find.text('Inner'), findsOneWidget);
    await tester.tap(find.byTooltip(tr('来源 IP')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, 'Inner'));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byTooltip(tr('来源 IP'))).width, sourceWidth);
    await tester.pumpWidget(app(false));
    await tester.pump(const Duration(seconds: 3));
    expect(calls, beforePause + 1);
  });
  testWidgets(
      'native lists fill the viewport and scroll clear of floating navigation',
      (tester) async {
    final api = ClashService.forTesting(
        config: config,
        client: MockClient((request) async {
          final connections = request.url.path == '/connections';
          return http.Response(
              jsonEncode(connections
                  ? {
                      'connections': [
                        for (var i = 0; i < 15; i++)
                          {
                            'id': 'id${i.toString().padLeft(2, '0')}',
                            'metadata': {'host': 'host$i'},
                            'start': '2026-01-01T00:00:00Z'
                          }
                      ]
                    }
                  : {
                      'proxies': {
                        for (var i = 0; i < 15; i++)
                          'group$i': {
                            'type': 'Selector',
                            'all': ['node']
                          }
                      }
                    }),
              200);
        }));
    final hub = ClashDataHub.forTesting(service: api);
    addTearDown(hub.dispose);
    for (final proxy in [true, false]) {
      await tester.pumpWidget(MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
              extendBody: true,
              bottomNavigationBar:
                  const SizedBox(key: ValueKey('bar'), height: 90),
              body: proxy
                  ? NativeProxies(active: true, service: api)
                  : NativeConnections(active: true, hub: hub))));
      await tester.pumpAndSettle();
      final list = find.byType(CustomScrollView);
      final bar = tester.getRect(find.byKey(const ValueKey('bar')));
      expect(tester.getRect(list).bottom, bar.bottom);
      final position = tester
          .state<ScrollableState>(find
              .descendant(of: list, matching: find.byType(Scrollable))
              .first)
          .position;
      // Lazy lists refine the estimated extent after laying out the tail.
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      final field = find.byType(TextField);
      expect(field.hitTestable(), findsNothing);
      final last =
          proxy ? find.text('group14') : find.byKey(const ValueKey('id14'));
      expect(tester.getRect(last).bottom, lessThan(bar.top));
      final fixed =
          proxy ? null : tester.getCenter(find.byTooltip(tr('来源 IP')));
      await tester.drag(list, const Offset(0, 90));
      await tester.pumpAndSettle();
      expect(position.pixels, greaterThan(0));
      expect(field.hitTestable(), findsOneWidget);
      if (!proxy) {
        expect(tester.getCenter(find.byTooltip(tr('来源 IP'))), fixed);
        await tester.enterText(field, 'host');
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        await tester.drag(list, const Offset(0, -170));
        await tester.pumpAndSettle();
        expect(field.hitTestable(), findsNothing);
        await tester.drag(list, const Offset(0, 90));
        await tester.pumpAndSettle();
        expect(field.hitTestable(), findsOneWidget);
        expect(tester.widget<TextField>(field).controller!.text, 'host');
      }
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'third-row connection search, stale source reset and closed scope actions',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var ip = '10.0.0.1';
    final api = ClashService.forTesting(
        config: config,
        client: MockClient((_) async => http.Response(
            jsonEncode({
              'connections': [
                {
                  'id': 'id',
                  'metadata': {
                    'host': 'example.com',
                    'sourceIP': ip,
                    'destinationGeoIP': ['ZZ'],
                    'destinationIPASN': 'AS123',
                    'inboundUser': 'nativeuser',
                    'sniffHost': 'sniff.test',
                    'remoteDestination': 'remote.test',
                    'destinationPort': 8443
                  }
                }
              ]
            }),
            200)));
    final hub = ClashDataHub.forTesting(service: api);
    addTearDown(hub.dispose);
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (ctx) => MediaQuery(
                data: MediaQuery.of(ctx)
                    .copyWith(textScaler: TextScaler.linear(1.6)),
                child: NativeConnections(active: true, hub: hub)))));
    await tester.pumpAndSettle();
    final search = find.byType(TextField);
    expect(tester.getTopLeft(search).dy,
        greaterThan(tester.getCenter(find.byTooltip(tr('来源 IP'))).dy));
    for (final q in [
      'AS123',
      'nativeuser',
      'sniff.test',
      'remote.test',
      '8443'
    ]) {
      await tester.enterText(search, q);
      await tester.pump();
      expect(tester.getSize(find.byType(EditableText)).width, greaterThan(150));
      expect(find.text('example.com'), findsOneWidget);
    }
    await tester.tap(find.byTooltip(tr('清空')));
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(tr('来源 IP')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, ip));
    await tester.pumpAndSettle();
    ip = '10.0.0.2';
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    await tester.tap(find.text(tr('清除筛选')));
    await tester.pumpAndSettle();
    expect(find.text('example.com'), findsOneWidget);
    await tester.tap(find.text(tr('已关闭')));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<AppIconButton>(find
                .ancestor(
                    of: find.byIcon(Icons.close_rounded),
                    matching: find.byType(AppIconButton))
                .first)
            .onPressed,
        isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
