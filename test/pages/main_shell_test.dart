import 'package:proxly/widgets/app_buttons.dart';
import 'package:proxly/pages/connections_page.dart';
import 'package:proxly/pages/proxy_page.dart';
import 'package:proxly/pages/developer_options_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:proxly/app_route_observer.dart';
import 'package:proxly/l10n/app_locale.dart';
import 'package:proxly/features/panels/native_connections.dart';
import 'package:proxly/pages/main_shell.dart';
import 'package:proxly/services/clash_service.dart';
import 'package:proxly/services/connection_settings_store.dart';
import 'package:proxly/services/controller_connection_state.dart';
import 'package:proxly/services/router_detection_session.dart';
import 'package:proxly/services/router_tool.dart';
import 'package:proxly/features/panels/native_proxies.dart';
import 'package:proxly/pages/settings_page.dart';
import 'package:proxly/theme/app_theme.dart';
import 'package:proxly/widgets/adaptive_ui.dart';
import 'package:proxly/widgets/app_popup.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() {
    final secrets = <String, String>{};
    messenger.setMockMethodCallHandler(storage, (call) async {
      final arguments = call.arguments as Map;
      final key = arguments['key'] as String?;
      return switch (call.method) {
        'read' => secrets[key],
        'write' => secrets[key!] = arguments['value'] as String,
        'delete' => secrets.remove(key),
        _ => null,
      };
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(storage, null));

  testWidgets(
      'software recognition runs once at cold start and once per background return',
      (tester) async {
    SharedPreferences.setMockInitialValues(
        {'app_language': 'en', 'automatic_update_check_enabled': false});
    await AppLocaleController.instance.load();
    final session = _CountingSession();
    addTearDown(session.dispose);
    await tester.pumpWidget(AppLocaleScope(
        controller: AppLocaleController.instance,
        child: MaterialApp(
            navigatorObservers: [shellRouteObserver],
            home: MainShell(detectionSession: session))));
    await tester.pump();
    expect(session.calls, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(session.calls, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(session.calls, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(session.calls, 2);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(session.calls, 2);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('cold start and five-minute resume expire manual backend choices',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'app_language': 'en',
      'automatic_update_check_enabled': false,
    });
    await AppLocaleController.instance.load();
    final store = ConnectionSettingsStore.instance;
    await store.initializeProfiles();
    Future<void> selectBackend() => store.saveController(
          host: 'router.local:9090',
          token: '',
          sshPassword: '',
          routerTool: RouterTool.openClash,
          temporaryBackendSelection: true,
        );

    await selectBackend();
    final id = store.activeDevice!.id;
    expect(store.hasTemporaryBackendSelection(id), isTrue);

    var now = DateTime(2026);
    final session = _CountingSession();
    addTearDown(session.dispose);
    await tester.pumpWidget(AppLocaleScope(
      controller: AppLocaleController.instance,
      child: MaterialApp(
        navigatorObservers: [shellRouteObserver],
        home: MainShell(
          detectionSession: session,
          backgroundClock: () => now,
        ),
      ),
    ));
    await tester.pump();
    expect(session.calls, 1);
    expect(store.hasTemporaryBackendSelection(id), isFalse);
    tester
        .widget<BottomNavigationBar>(find.byType(BottomNavigationBar))
        .onTap!(3);
    await tester.pump();

    await selectBackend();
    await tester.pump();
    expect(store.hasTemporaryBackendSelection(id), isTrue);
    final beforeResume = session.calls;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    now = now.add(const Duration(minutes: 4, seconds: 59));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(session.calls, beforeResume + 1);
    expect(store.hasTemporaryBackendSelection(id), isTrue);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    now = now.add(const Duration(minutes: 4));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    now = now.add(const Duration(minutes: 1));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(session.calls, beforeResume + 2);
    expect(store.hasTemporaryBackendSelection(id), isFalse);
    expect((await store.load()).routerTool, RouterTool.openClash);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 4));
  },
      variant:
          TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));

  testWidgets('automatic updates check on cold launch and five-minute resume',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    await AppLocaleController.instance.load();
    PackageInfo.setMockInitialValues(
      appName: 'Proxly',
      packageName: 'top.canmoqiu.proxly',
      version: '26.13.0',
      buildNumber: '42',
      buildSignature: '',
    );
    final session = _CountingSession();
    addTearDown(session.dispose);
    var now = DateTime(2026, 12, 6);
    var requests = 0;

    Future<void> resumeAfter(Duration elapsed) async {
      final binding = tester.binding;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      now = now.add(elapsed - const Duration(seconds: 1));
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      now = now.add(const Duration(seconds: 1));
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
    }

    await http.runWithClient(() async {
      await tester.pumpWidget(AppLocaleScope(
        controller: AppLocaleController.instance,
        child: MaterialApp(
          navigatorObservers: [shellRouteObserver],
          home:
              MainShell(detectionSession: session, backgroundClock: () => now),
        ),
      ));
      await tester.pump(const Duration(seconds: 3));
      expect(requests, 1);

      await resumeAfter(const Duration(minutes: 5));
      expect(requests, 1);
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('last_update_check_stable');
      await resumeAfter(const Duration(minutes: 4, seconds: 59));
      expect(requests, 1);
      await resumeAfter(const Duration(minutes: 5));
      expect(requests, 2);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(requests, 2);
      await tester.pumpWidget(const SizedBox.shrink());
    },
        () => MockClient((request) async {
              if (request.url.host != 'api.github.com') {
                return http.Response('', 503);
              }
              requests++;
              expect(request.url.path, '/repos/CanMoqiu/proxly/releases');
              return http.Response('[{"tag_name":"v26.13.0"}]', 200);
            }));
  },
      variant:
          TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));

  testWidgets(
      'saving Nikki clears edited borders and opens native proxies from the Proxy tab',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'app_language': 'en',
      'automatic_update_check_enabled': false,
      'clash_host': 'router.local:9090',
    });
    await AppLocaleController.instance.load();
    final store = ConnectionSettingsStore.instance;
    await store.initializeProfiles();
    final session = _CountingSession();
    addTearDown(session.dispose);
    await tester.pumpWidget(AppLocaleScope(
      controller: AppLocaleController.instance,
      child: MaterialApp(
        navigatorObservers: [shellRouteObserver],
        theme: AppTheme.light(),
        home: MainShell(detectionSession: session),
      ),
    ));

    void selectTab(int index) => tester
        .widget<BottomNavigationBar>(find.byType(BottomNavigationBar))
        .onTap!(index);

    selectTab(3);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('settings_controller_expand')));
    await tester.pumpAndSettle();
    final address = find.byKey(const ValueKey('controller_address_field'));
    final port = find.byKey(const ValueKey('controller_port_field'));
    final token = find.byKey(const ValueKey('controller_secret_field'));
    final sshSecret = find.byKey(const ValueKey('ssh_secret_field'));
    TextField field(Finder finder) => tester.widget<TextField>(finder);
    Color? editOutline(Finder finder) =>
        field(finder).decoration!.enabledBorder?.borderSide.color;
    final orange = AppPalette.of(tester.element(address)).warning;
    final backend = find.byKey(const ValueKey('controller_backend_picker'));
    AppSelectionPicker backendButton() =>
        tester.widget<AppSelectionPicker>(backend);

    Future<void> chooseBackend(String option) async {
      await tester.ensureVisible(backend);
      await tester.pumpAndSettle();
      await tester.tap(backend);
      await tester.pumpAndSettle();
      final sheet = find.byWidgetPredicate((w) => w is AppOptionsSheet);
      for (final label in ['sing-box', 'PassWall']) {
        final choice = find.descendant(
          of: sheet,
          matching: find.widgetWithText(AppSheetOptionTile, label),
        );
        if (backendButton().label != label) {
          expect(tester.widget<AppSheetOptionTile>(choice).onTap, isNotNull);
        }
      }
      await tester.tap(find.descendant(of: sheet, matching: find.text(option)));
      await tester.pumpAndSettle();
    }

    expect(backendButton().borderColor, isNull);
    await chooseBackend('PassWall');
    expect(token, findsNothing);
    expect(sshSecret, findsOneWidget);
    await chooseBackend('sing-box');
    expect(token, findsOneWidget);
    expect(sshSecret, findsOneWidget);
    await chooseBackend('Nikki');
    expect(backendButton().borderColor, orange);
    expect(editOutline(address), isNull);
    await tester.enterText(address, 'saved-router.local');
    await tester.enterText(token, 'shared-controller-secret');
    await tester.pumpAndSettle();
    expect(editOutline(address), orange);
    expect(editOutline(port), isNull);
    final save = find.widgetWithText(FilledButton, 'Save');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect((await store.load()).host, 'saved-router.local:9090');
    final saved = await store.load();
    expect(saved.token, 'shared-controller-secret');
    expect(editOutline(address), isNull);
    expect(backendButton().label, 'Nikki');
    expect(backendButton().borderColor, isNull);
    expect(
        find.text(
            'Proxy backend switched temporarily. Detection resumes on the next cold start or after 5 minutes in the background.'),
        findsOneWidget);
    expect(find.text('Settings saved'), findsNothing);
    expect(store.hasTemporaryBackendSelection(store.activeDevice!.id), isTrue);

    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('Settings saved'), findsOneWidget);

    await chooseBackend('OpenClash');
    expect(backendButton().borderColor, orange);
    expect(field(token).controller!.text, 'shared-controller-secret');
    await tester.enterText(sshSecret, 'shared-ssh-secret');
    await chooseBackend('Nikki');
    await chooseBackend('OpenClash');
    expect(field(sshSecret).controller!.text, 'shared-ssh-secret');
    await tester.ensureVisible(address);
    await tester.enterText(address, 'discarded-router.local');
    await tester.enterText(port, '9098');
    await tester.pumpAndSettle();
    expect(editOutline(address), orange);
    expect(editOutline(port), orange);
    selectTab(0);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(field(address).controller!.text, 'discarded-router.local');
    selectTab(0);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(AppActionButton, 'Discard changes'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(
        tester
            .widget<BottomNavigationBar>(find.byType(BottomNavigationBar))
            .currentIndex,
        0);
    selectTab(3);
    await tester.pumpAndSettle();
    expect(field(address).controller!.text, 'saved-router.local');
    expect(field(port).controller!.text, '9090');
    expect(backendButton().label, 'Nikki');
    expect(backendButton().borderColor, isNull);
    expect(editOutline(address), isNull);
    expect(editOutline(port), isNull);
    expect((await store.load()).host, 'saved-router.local:9090');

    selectTab(1);
    await tester.pump();
    final proxy = tester.widget<NativeProxies>(find.byType(NativeProxies));
    expect(proxy.active, isTrue);
    expect((await store.load()).routerTool, RouterTool.nikki);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 7));
  });

  testWidgets('proxy warmup starts the web connections warmup immediately',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'automatic_update_check_enabled': false,
      'use_zashboard_tabs': true,
    });
    await ConnectionSettingsStore.instance.initializeProfiles();
    await ClashService.instance.loadConfig();
    final connection = ControllerConnectionState.instance;
    final session = _CountingSession();
    addTearDown(session.dispose);
    addTearDown(connection.reset);
    await tester.pumpWidget(AppLocaleScope(
      controller: AppLocaleController.instance,
      child: MaterialApp(
        navigatorObservers: [shellRouteObserver],
        home: MainShell(detectionSession: session),
      ),
    ));
    await tester.pump();

    final proxy = find.byType(ProxyPage, skipOffstage: false);
    final connections = find.byType(ConnectionsPage, skipOffstage: false);
    connection.reportStatus(connection.observe(), 200);
    await tester.pump(const Duration(milliseconds: 799));
    expect(proxy, findsNothing);
    expect(connections, findsNothing);
    await tester.pump(const Duration(milliseconds: 1));
    expect(proxy, findsOneWidget);
    expect(connections, findsNothing);

    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
    expect(connections, findsOneWidget);
    final bar =
        tester.widget<BottomNavigationBar>(find.byType(BottomNavigationBar));
    expect(bar.currentIndex, 0);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('online home does not preload inactive native tabs',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'automatic_update_check_enabled': false,
    });
    await ConnectionSettingsStore.instance.initializeProfiles();
    await ClashService.instance.loadConfig();
    final connection = ControllerConnectionState.instance;
    final session = _CountingSession();
    addTearDown(session.dispose);
    addTearDown(connection.reset);
    await tester.pumpWidget(AppLocaleScope(
      controller: AppLocaleController.instance,
      child: MaterialApp(
        navigatorObservers: [shellRouteObserver],
        home: MainShell(detectionSession: session),
      ),
    ));
    await tester.pump();

    final proxy = find.byType(NativeProxies, skipOffstage: false);
    final connections = find.byType(NativeConnections, skipOffstage: false);
    connection.reportStatus(connection.observe(), 200);
    await tester.pump(const Duration(seconds: 2));
    expect(proxy, findsNothing);
    expect(connections, findsNothing);
    final bar =
        tester.widget<BottomNavigationBar>(find.byType(BottomNavigationBar));
    expect(bar.currentIndex, 0);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('native connections mount on first visit despite the legacy mode',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'app_language': 'zh_CN',
      'automatic_update_check_enabled': false,
      'connections_tab_mode': 'native',
    });
    await AppLocaleController.instance.load();
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(AppLocaleScope(
      controller: AppLocaleController.instance,
      child: MaterialApp(
        navigatorKey: navigator,
        navigatorObservers: [shellRouteObserver],
        home: const MainShell(),
      ),
    ));
    await tester.pump();
    expect(find.byType(NativeProxies, skipOffstage: false), findsNothing);
    expect(find.byType(NativeConnections, skipOffstage: false), findsNothing);
    expect(find.byType(SettingsPage, skipOffstage: false), findsNothing);

    void select(int index) => tester
        .widget<BottomNavigationBar>(find.byType(BottomNavigationBar))
        .onTap!(index);
    select(2);
    await tester.pump();
    final page = find.byType(NativeConnections, skipOffstage: false);
    final state = tester.state(page);
    expect(tester.widget<NativeConnections>(page).active, isTrue);
    select(0);
    await tester.pump();
    expect(tester.state(page), same(state));
    expect(tester.widget<NativeConnections>(page).active, isFalse);
    expect(TickerMode.valuesOf(tester.element(page)).enabled, isFalse);
    select(2);
    await tester.pump();
    expect(tester.state(page), same(state));
    expect(tester.widget<NativeConnections>(page).active, isTrue);

    navigator.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('cover'))));
    await tester.pumpAndSettle();
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(tester.state(page), same(state));
    expect(tester.widget<NativeConnections>(page).active, isTrue);
    expect(find.byType(NativeProxies, skipOffstage: false), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
    expect(tester.takeException(), isNull);
  });

  testWidgets('advanced panel choice swaps both tabs and persists',
      (tester) async {
    SharedPreferences.setMockInitialValues(
        {'app_language': 'zh_CN', 'automatic_update_check_enabled': false});
    await AppLocaleController.instance.load();
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(AppLocaleScope(
        controller: AppLocaleController.instance,
        child: MaterialApp(
            theme: AppTheme.light(),
            navigatorKey: navigator,
            navigatorObservers: [shellRouteObserver],
            home: const MainShell())));
    await tester.pumpAndSettle();
    void select(int index) => tester
        .widget<BottomNavigationBar>(find.byType(BottomNavigationBar))
        .onTap!(index);
    Future<void> choose(String from, String to) async {
      select(3);
      await tester.pumpAndSettle();
      navigator.currentState!.push(MaterialPageRoute<void>(
          builder: (_) => const DeveloperOptionsPage()));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(from));
      await tester.tap(find.text(from));
      await tester.pumpAndSettle();
      await tester.tap(find.text(to).last);
      await tester.pumpAndSettle();
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      expect(
          (await SharedPreferences.getInstance()).getBool('use_zashboard_tabs'),
          to == 'Zashboard');
    }

    await choose('原生', 'Zashboard');
    select(1);
    await tester.pump();
    expect(find.byType(ProxyPage), findsOneWidget);
    select(2);
    await tester.pump();
    expect(find.byType(ConnectionsPage), findsOneWidget);
    await choose('Zashboard', '原生');
    expect(find.byType(ProxyPage, skipOffstage: false), findsNothing);
    expect(find.byType(ConnectionsPage, skipOffstage: false), findsNothing);
    select(1);
    await tester.pump();
    expect(find.byType(NativeProxies), findsOneWidget);
    select(2);
    await tester.pump();
    expect(find.byType(NativeConnections), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
  });

  for (final tool in [RouterTool.singBox, RouterTool.passWall]) {
    testWidgets('$tool hides both panel tabs and returns to Home on switch',
        (tester) async {
      SharedPreferences.setMockInitialValues({
        'app_language': 'en',
        'automatic_update_check_enabled': false,
        'show_console_button': true,
      });
      await AppLocaleController.instance.load();
      final store = ConnectionSettingsStore.instance;
      await store.initializeProfiles();
      Future<void> selectBackend(RouterTool tool) => store.saveController(
            host: 'router.local:9090',
            deviceName: 'Lab',
            token: '',
            sshPassword: '',
            routerTool: tool,
          );

      await selectBackend(RouterTool.nikki);
      final session = _CountingSession();
      addTearDown(session.dispose);
      await tester.pumpWidget(AppLocaleScope(
        controller: AppLocaleController.instance,
        child: MaterialApp(
          navigatorObservers: [shellRouteObserver],
          home: MainShell(detectionSession: session),
        ),
      ));
      BottomNavigationBar bar() =>
          tester.widget<BottomNavigationBar>(find.byType(BottomNavigationBar));
      expect(bar().items, hasLength(4));
      bar().onTap!(2);
      await tester.pump();
      expect(find.byType(NativeConnections), findsOneWidget);

      await selectBackend(tool);
      await tester.pump();
      expect(bar().items.map((item) => item.label), ['Home', 'Settings']);
      expect(bar().currentIndex, 0);
      expect(find.byType(NativeConnections, skipOffstage: false), findsNothing);
      expect(find.byType(NativeProxies, skipOffstage: false), findsNothing);
      expect(find.byTooltip('Console'), findsNothing);

      bar().onTap!(1);
      await tester.pump();
      expect(find.byType(SettingsPage), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 4));
    });
  }
}

class _CountingSession extends RouterDetectionSession {
  int calls = 0;
  @override
  Future<void> refresh() async {
    calls++;
  }
}
