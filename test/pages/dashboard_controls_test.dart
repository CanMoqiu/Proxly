import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:proxly/app_route_observer.dart';
import 'package:proxly/l10n/app_locale.dart';
import 'package:proxly/pages/clash_config_editor_page.dart';
import 'package:proxly/services/clash_config_file_service.dart';
import 'package:proxly/widgets/sliding_selector.dart';
import 'package:proxly/widgets/dashboard/dashboard_controls.dart';
import 'package:proxly/widgets/dashboard/home_app_bar.dart';
import 'package:proxly/widgets/dashboard/quick_settings_card.dart';
import 'package:proxly/services/openclash_quick_settings_service.dart';
import 'package:proxly/services/openclash_restart_coordinator.dart';
import 'package:proxly/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  void showAllCards(WidgetTester tester) {
    tester.view.physicalSize = const Size(420, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  testWidgets(
      'quick options share one track and highlight the selection by fill',
      (tester) async {
    showAllCards(tester);
    tester.view.physicalSize = const Size(600, 2400);
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    await AppLocaleController.instance.load();
    await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light(),
        home: _DashboardHarness(
            quickSettingsService: _FakeQuickSettingsService())));
    await tester.pumpAndSettle();
    expect(find.text('Fake-IP'), findsOneWidget);
    expect(find.text('Redir-Host'), findsOneWidget);
    expect(tester.getBottomLeft(find.text('Fake-IP')).dy,
        lessThan(tester.getTopLeft(find.text('Running mode')).dy));
    for (final group in ['base', 'run', 'proxy', 'area']) {
      final track = find.descendant(
          of: find.byKey(ValueKey('quick_setting_${group}_group')),
          matching: find.byType(SlidingSelector));
      final selector = tester.widget<SlidingSelector>(track);
      final bounds = tester.getRect(track);
      final indicator =
          find.byKey(ValueKey('quick_setting_${group}_indicator'));
      final rect = tester.getRect(indicator);
      expect(rect.width, closeTo(bounds.width / selector.count, .01));
      expect(rect.left,
          closeTo(bounds.left + selector.selected * rect.width, .01));
      final decoration =
          tester.widget<DecoratedBox>(indicator).decoration as BoxDecoration;
      expect(decoration.color, AppTheme.light().colorScheme.primaryContainer);
      expect((decoration.border! as Border).top.color,
          AppTheme.light().colorScheme.normalAction.fill);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('quick choices follow the finger and only apply on release',
      (tester) async {
    showAllCards(tester);
    tester.view.physicalSize = const Size(600, 2400);
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    await AppLocaleController.instance.load();
    final service = _FakeQuickSettingsService();
    await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light(),
        home: _DashboardHarness(quickSettingsService: service)));
    await tester.pumpAndSettle();
    final indicator =
        find.byKey(const ValueKey('quick_setting_proxy_indicator'));
    final start = tester.getCenter(indicator);
    final width = tester.getSize(indicator).width;
    final drag = await tester.startGesture(start);
    await drag.moveBy(const Offset(24, 0));
    await drag.moveTo(start + Offset(width * .65, 0));
    await tester.pumpAndSettle();
    expect(tester.getCenter(indicator).dx, closeTo(start.dx + width * .65, .1));
    expect(service.applyCount, 0);
    await drag.cancel();
    await tester.pumpAndSettle();
    expect(tester.getCenter(indicator), start);
    expect(service.applyCount, 0);
    final commit = await tester.startGesture(start);
    await commit.moveBy(const Offset(24, 0));
    await commit.moveTo(start + Offset(width, 0));
    await tester.pumpAndSettle();
    expect(service.applyCount, 0);
    await commit.up();
    await tester.pumpAndSettle();
    expect(service.applyCount, 1);
    expect(tester.getCenter(indicator).dx, closeTo(start.dx + width, .1));
  });

  testWidgets('parallel dashboard loads share one indicator until both finish',
      (tester) async {
    showAllCards(tester);
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    await AppLocaleController.instance.load();
    final service = _FakeQuickSettingsService()..loadGate = Completer<void>();
    final config = Completer<ClashActiveConfig>();
    await tester.pumpWidget(MaterialApp(
        home: _DashboardHarness(
      quickSettingsService: service,
      loadActiveConfig: () => config.future,
    )));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    config.complete(const ClashActiveConfig(
        file: ClashConfigFile(path: '/etc/openclash/config/active.yaml')));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    service.loadGate!.complete();
    await tester.pumpAndSettle();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    service.loadGate = Completer<void>();
    await tester.pump(const Duration(seconds: 5));
    expect(find.byType(CircularProgressIndicator), findsNothing);
    service.loadGate!.complete();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'offline startup stays quiet and recovery reloads YAML immediately',
      (tester) async {
    showAllCards(tester);
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    await AppLocaleController.instance.load();
    final service = _FakeQuickSettingsService()
      ..loadError = StateError('offline');
    var offline = true;
    var loads = 0;
    Future<ClashActiveConfig> load() async {
      loads++;
      if (offline) throw StateError('offline');
      return const ClashActiveConfig(
          file: ClashConfigFile(path: '/etc/openclash/config/recovered.yaml'));
    }

    Future<void> pump(int revision) async {
      await tester.pumpWidget(MaterialApp(
          home: _DashboardHarness(
        quickSettingsService: service,
        loadActiveConfig: load,
        recoveryRevision: revision,
      )));
      await tester.pump();
    }

    await pump(0);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byKey(const ValueKey('app_feedback_banner')), findsNothing);
    expect(find.textContaining('Current configuration unavailable'),
        findsOneWidget);
    offline = false;
    service.loadError = null;
    await pump(1);
    expect(loads, 2);
    expect(find.text('recovered.yaml'), findsOneWidget);
    expect(
        find.textContaining('Current configuration unavailable'), findsNothing);
    expect(
        find.textContaining('Quick settings could not refresh'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('recovery waits for stale reads and discards their failures',
      (tester) async {
    showAllCards(tester);
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    await AppLocaleController.instance.load();
    final service = _FakeQuickSettingsService();
    final stale = Completer<ClashActiveConfig>();
    var loads = 0;
    Future<ClashActiveConfig> load() {
      loads++;
      if (loads == 1) return stale.future;
      return Future.value(const ClashActiveConfig(
          file: ClashConfigFile(path: '/etc/openclash/config/new.yaml')));
    }

    Future<void> pump(int revision) async {
      await tester.pumpWidget(MaterialApp(
          home: _DashboardHarness(
        quickSettingsService: service,
        loadActiveConfig: load,
        recoveryRevision: revision,
      )));
      await tester.pump();
    }

    await pump(0);
    await pump(1);
    expect(loads, 1);
    stale.completeError(StateError('stale offline result'));
    await tester.pumpAndSettle();
    expect(loads, 2);
    expect(find.text('new.yaml'), findsOneWidget);
    expect(find.textContaining('stale offline result'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'inactive dashboard does not poll and slow refreshes cannot overlap',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    await AppLocaleController.instance.load();
    final service = _FakeQuickSettingsService();
    var configLoads = 0;
    final configGate = Completer<ClashActiveConfig>();
    Future<void> pump(bool active) async {
      await tester.pumpWidget(AppLocaleScope(
          controller: AppLocaleController.instance,
          child: MaterialApp(
              home: DashboardControls(
                  active: active,
                  quickSettingsService: service,
                  loadActiveConfig: () {
                    configLoads++;
                    return configGate.future;
                  },
                  builder: (_, cards) => Scaffold(
                      body: SingleChildScrollView(
                          child: cards.quickSettings))))));
      await tester.pump();
    }

    await pump(false);
    await tester.pump(const Duration(seconds: 15));
    expect(service.loadCount, 0);
    expect(configLoads, 0);
    service.loadGate = Completer<void>();
    await pump(true);
    await tester.pump(const Duration(seconds: 16));
    expect(service.loadCount, 1);
    expect(configLoads, 1);
    service.loadGate!.complete();
    configGate.complete(const ClashActiveConfig(file: null));
    await tester.pump();
    await pump(false);
    await tester.pump(const Duration(seconds: 16));
    expect(service.loadCount, 1);
    expect(configLoads, 1);
    await pump(true);
    final foregroundLoads = service.loadCount;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 16));
    expect(service.loadCount, foregroundLoads);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(service.loadCount, foregroundLoads + 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'current YAML opens the editor directly and activation uses a bottom sheet confirmation',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    await AppLocaleController.instance.load();
    const file = ClashConfigFile(path: '/etc/openclash/config/current.yaml');
    const other = ClashConfigFile(path: '/etc/openclash/config/other.yaml');
    var activations = 0;
    await tester.pumpWidget(AppLocaleScope(
        controller: AppLocaleController.instance,
        child: MaterialApp(
            home: DashboardControls(
                quickSettingsService: _FakeQuickSettingsService(),
                loadActiveConfig: () async =>
                    const ClashActiveConfig(file: file),
                listFiles: () async => [file, other],
                activateConfig: (_) async {
                  activations++;
                },
                editorBuilder: (selected) => ClashConfigEditorPage(
                    file: selected, readFile: (_) async => 'mode: rule'),
                builder: (_, cards) => Scaffold(body: cards.currentYaml)))));
    await tester.pumpAndSettle();
    expect(find.text('current.yaml'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('current_config_switch')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byType(BottomSheet), findsOneWidget);
    await tester.tap(find.text('other.yaml'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    // The confirmation opens after the sheet overlay has been removed.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Switch the active configuration?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('current.yaml'), findsOneWidget);
    expect(activations, 0);
    await tester.tap(find.byKey(const ValueKey('current_config_edit')));
    await tester.pumpAndSettle();
    expect(find.byType(ClashConfigEditorPage), findsOneWidget);
    expect(
        tester
            .widget<ClashConfigEditorPage>(find.byType(ClashConfigEditorPage))
            .file
            ?.path,
        file.path);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'configuration activation persists before restart and verifies the selected file',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    await AppLocaleController.instance.load();
    const original =
        ClashConfigFile(path: '/etc/openclash/config/original.yaml');
    const selected =
        ClashConfigFile(path: '/etc/openclash/config/selected.yaml');
    var active = original;
    final events = <String>[];
    final coordinator = OpenClashRestartCoordinator(
        restartCommand: (_) async {
          events.add('restart');
        },
        healthProbe: () async {},
        delay: (_) async {},
        initialWait: Duration.zero,
        requiredHealthyChecks: 1,
        terminalStateDuration: Duration.zero);
    addTearDown(coordinator.dispose);
    await tester.pumpWidget(AppLocaleScope(
        controller: AppLocaleController.instance,
        child: MaterialApp(
            home: DashboardControls(
                quickSettingsService: _FakeQuickSettingsService(),
                restartCoordinator: coordinator,
                listFiles: () async => [original, selected],
                loadActiveConfig: () async {
                  events.add('read:${active.name}');
                  return ClashActiveConfig(file: active);
                },
                activateConfig: (path) async {
                  events.add('activate:$path');
                  active = selected;
                },
                builder: (_, cards) => Scaffold(body: cards.currentYaml)))));
    await tester.pumpAndSettle();
    events.clear();
    await tester.tap(find.byKey(const ValueKey('current_config_switch')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.text('selected.yaml'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    // The confirmation opens after the sheet overlay has been removed.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(events, isEmpty);
    await tester.tap(find.text('Switch and restart'));
    await tester.pumpAndSettle();
    expect(events.take(2), ['activate:${selected.path}', 'restart']);
    expect(events.skip(2), contains('read:selected.yaml'));
    expect(find.text('selected.yaml'), findsOneWidget);
    expect(coordinator.isBusy, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('dashboard controls adapt to a narrow English layout',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    await AppLocaleController.instance.load();
    tester.view.physicalSize = const Size(320, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    for (final brightness in [Brightness.light, Brightness.dark]) {
      await tester.pumpWidget(
        AppLocaleScope(
          controller: AppLocaleController.instance,
          child: MaterialApp(
            key: ValueKey(brightness),
            theme: ThemeData(brightness: brightness),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(1.3),
              ),
              child: child!,
            ),
            home: const _DashboardHarness(autoLoad: false),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Home'), findsOneWidget);
      expect(find.text('Runtime actions'), findsOneWidget);
      expect(find.text('Quick settings'), findsOneWidget);
      expect(find.text('Clear DNS cache'), findsOneWidget);
      expect(find.text('Close connections'), findsOneWidget);
      expect(find.byTooltip('Refresh quick settings'), findsNothing);
      expect(
          find.byKey(const ValueKey('quick_setting_sniffer')), findsOneWidget);
      expect(find.byKey(const ValueKey('quick_setting_dns_proxy')),
          findsOneWidget);
      expect(
        find.byKey(const ValueKey('quick_setting_stream_unlock')),
        findsOneWidget,
      );

      final maintenanceY = tester.getTopLeft(find.text('Runtime actions')).dy;
      final quickSettingsY = tester.getTopLeft(find.text('Quick settings')).dy;
      expect(maintenanceY, lessThan(quickSettingsY));
      await tester.scrollUntilVisible(
        find.text('Edit configuration'),
        350,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Current configuration'), findsOneWidget);
      expect(find.text('Edit configuration'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
      'control cards align action sizes and spacing while retaining theme colors',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    await AppLocaleController.instance.load();
    tester.view.physicalSize = const Size(400, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      AppLocaleScope(
        controller: AppLocaleController.instance,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const _DashboardHarness(autoLoad: false),
        ),
      ),
    );

    final maintenanceY = tester.getTopLeft(find.text('Runtime actions')).dy;
    final quickSettingsY = tester.getTopLeft(find.text('Quick settings')).dy;
    final activeConfigY =
        tester.getTopLeft(find.text('Current configuration')).dy;
    final restartY =
        tester.getTopLeft(find.byKey(const ValueKey('maintenance_restart'))).dy;
    final dnsY = tester
        .getTopLeft(find.byKey(const ValueKey('maintenance_flush_dns')))
        .dy;
    final closeConnectionsY = tester
        .getTopLeft(
          find.byKey(const ValueKey('maintenance_close_connections')),
        )
        .dy;
    expect(restartY, lessThan(dnsY));
    expect(closeConnectionsY, dnsY);
    final restartButton = tester.widget<FilledButton>(
      find.descendant(
        of: find.byKey(const ValueKey('maintenance_restart')),
        matching: find.byWidgetPredicate((widget) => widget is FilledButton),
      ),
    );
    expect(
      restartButton.style?.backgroundColor?.resolve(<WidgetState>{}),
      Colors.orange,
    );
    expect(
      restartButton.style?.foregroundColor?.resolve(<WidgetState>{}),
      Colors.white,
    );
    for (final key in <String>[
      'maintenance_flush_dns',
      'maintenance_close_connections',
      'current_config_switch',
    ]) {
      final button = tester.widget<FilledButton>(
        find.descendant(
          of: find.byKey(ValueKey(key)),
          matching: find.byWidgetPredicate((widget) => widget is FilledButton),
        ),
      );
      expect(
        button.style?.backgroundColor?.resolve({}) ??
            AppTheme.light()
                .filledButtonTheme
                .style!
                .backgroundColor!
                .resolve({}),
        AppTheme.light().colorScheme.normalAction.fill,
        reason: key,
      );
    }
    for (final keys in [
      ['maintenance_flush_dns', 'maintenance_close_connections'],
      ['current_config_switch', 'current_config_edit'],
    ]) {
      final left = tester.getRect(find.byKey(ValueKey(keys.first)));
      final right = tester.getRect(find.byKey(ValueKey(keys.last)));
      expect(left.top, right.top);
      expect(left.size, right.size);
      expect(left.height, 48);
      expect(right.left - left.right, 8);
    }
    final restart =
        tester.getRect(find.byKey(const ValueKey('maintenance_restart')));
    final dns =
        tester.getRect(find.byKey(const ValueKey('maintenance_flush_dns')));
    expect(restart.height, 48);
    expect(dns.top - restart.bottom, 8);
    final quickButtons = find.descendant(
        of: find.byType(OpenClashQuickSettingsCard),
        matching: find.byType(SlidingSelector));
    for (final element in quickButtons.evaluate()) {
      expect(tester.getSize(find.byWidget(element.widget)).height, 48);
    }
    expect(maintenanceY, lessThan(quickSettingsY));
    expect(quickSettingsY, lessThan(activeConfigY));
  });

  testWidgets('control center uses ordinary scroll without pull refresh',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    await AppLocaleController.instance.load();

    await tester.pumpWidget(
      AppLocaleScope(
        controller: AppLocaleController.instance,
        child: const MaterialApp(
          home: _DashboardHarness(autoLoad: false),
        ),
      ),
    );
    await tester.pump();

    expect(
      find.byWidgetPredicate(
        (widget) => widget.runtimeType.toString() == 'AdaptivePullRefresh',
      ),
      findsNothing,
    );
    expect(find.byType(RefreshIndicator), findsNothing);

    final listView = tester.widget<ListView>(find.byType(ListView).first);
    expect(listView.physics, isA<ClampingScrollPhysics>());
  });

  testWidgets(
      'manual restart explains the target, interruption, and log cleanup',
      (tester) async {
    showAllCards(tester);
    SharedPreferences.setMockInitialValues({
      'app_language': 'en',
      'clash_host': 'router.local:9090',
      'router_tool': 'openClash',
      'optional_settings_visible': true,
    });
    final messenger = tester.binding.defaultBinaryMessenger;
    const secureStorage =
        MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    messenger.setMockMethodCallHandler(secureStorage, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(secureStorage, null));
    await AppLocaleController.instance.load();
    await tester.pumpWidget(const MaterialApp(
      home: _DashboardHarness(autoLoad: false),
    ));
    final restart = find.byKey(const ValueKey('maintenance_restart'));
    await tester.ensureVisible(restart);
    await tester.tap(restart);
    await tester.pumpAndSettle();
    expect(find.text('Restart the proxy service?'), findsOneWidget);
    expect(find.text('@router.local'), findsOneWidget);
    expect(
        find.text(
            'Proxy connections will briefly disconnect during the restart.'),
        findsOneWidget);
    expect(find.text('The proxy runtime log will be cleared first.'),
        findsOneWidget);
    expect(find.text('Router SSH password'), findsOneWidget);
    expect(
        find.text(
            'The password you enter will be saved in Proxly’s device settings.'),
        findsOneWidget);
    await tester.tap(find.text('Restart now'));
    await tester.pumpAndSettle();
    expect(find.text('Enter the router SSH password'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Restart the proxy service?'), findsNothing);
  });

  testWidgets('maintenance actions require confirmation', (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    await AppLocaleController.instance.load();

    await tester.pumpWidget(
      AppLocaleScope(
        controller: AppLocaleController.instance,
        child: const MaterialApp(
          home: _DashboardHarness(autoLoad: false),
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('maintenance_flush_dns')));
    await tester.pumpAndSettle();
    expect(find.text('Clear DNS cache?'), findsOneWidget);
    expect(
      find.text('This clears the DNS cache. Continue?'),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Clear DNS cache?'), findsNothing);

    await tester
        .tap(find.byKey(const ValueKey('maintenance_close_connections')));
    await tester.pumpAndSettle();
    expect(find.text('Close all connections?'), findsOneWidget);
    expect(find.textContaining('Some apps may reconnect automatically'),
        findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Close all connections?'), findsNothing);

    final fakeIp = find.byKey(const ValueKey('maintenance_flush_fake_ip'));
    await tester.ensureVisible(fakeIp);
    await tester.tap(fakeIp);
    await tester.pumpAndSettle();
    expect(find.text('Clear the Fake IP cache?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  });

  testWidgets('quick setting changes apply immediately without restart',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    await AppLocaleController.instance.load();
    final service = _FakeQuickSettingsService();
    var restartCount = 0;
    final coordinator = OpenClashRestartCoordinator(
      restartCommand: (_) async => restartCount++,
      healthProbe: () async {},
      delay: (_) async {},
      initialWait: Duration.zero,
      requiredHealthyChecks: 1,
      terminalStateDuration: Duration.zero,
    );
    addTearDown(coordinator.dispose);

    await tester.pumpWidget(
      AppLocaleScope(
        controller: AppLocaleController.instance,
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => _DashboardHarness(
                      quickSettingsService: service,
                      restartCoordinator: coordinator,
                    ),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(
        const ValueKey('quick_setting_proxy_OpenClashProxyMode.global')));
    await tester.pump();
    await tester.tap(
      find.byKey(
        const ValueKey(
          'quick_setting_proxy_OpenClashProxyMode.global',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(service.applyCount, 1);
    expect(restartCount, 0);

    Navigator.of(tester.element(find.byType(_DashboardHarness))).pop();
    await tester.pumpAndSettle();
    expect(find.text('open'), findsOneWidget);
    expect(find.text('Apply quick settings?'), findsNothing);
    expect(service.applyCount, 1);
    expect(restartCount, 0);
  });

  testWidgets('all quick settings can enter applying state', (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    await AppLocaleController.instance.load();

    final targets = <({
      String name,
      OpenClashQuickSettingKey key,
      Finder Function() finder,
    })>[
      (
        name: 'base mode',
        key: OpenClashQuickSettingKey.baseMode,
        finder: () => find.byKey(
              const ValueKey('quick_setting_base_OpenClashBaseMode.redirHost'),
            ),
      ),
      (
        name: 'run variant',
        key: OpenClashQuickSettingKey.runVariant,
        finder: () => find.byKey(
              const ValueKey('quick_setting_run_OpenClashRunVariant.tun'),
            ),
      ),
      (
        name: 'proxy mode',
        key: OpenClashQuickSettingKey.proxyMode,
        finder: () => find.byKey(
              const ValueKey(
                'quick_setting_proxy_OpenClashProxyMode.global',
              ),
            ),
      ),
      (
        name: 'area bypass',
        key: OpenClashQuickSettingKey.areaBypass,
        finder: () => find.byKey(
              const ValueKey(
                'quick_setting_area_OpenClashAreaBypass.overseas',
              ),
            ),
      ),
      (
        name: 'sniffer',
        key: OpenClashQuickSettingKey.sniffer,
        finder: () => find.descendant(
              of: find.byKey(const ValueKey('quick_setting_sniffer')),
              matching: find.byType(Switch),
            ),
      ),
      (
        name: 'DNS proxy',
        key: OpenClashQuickSettingKey.dnsProxy,
        finder: () => find.descendant(
              of: find.byKey(const ValueKey('quick_setting_dns_proxy')),
              matching: find.byType(Switch),
            ),
      ),
      (
        name: 'stream unlock',
        key: OpenClashQuickSettingKey.streamUnlock,
        finder: () => find.descendant(
              of: find.byKey(const ValueKey('quick_setting_stream_unlock')),
              matching: find.byType(Switch),
            ),
      ),
    ];

    for (final target in targets) {
      final service = _FakeQuickSettingsService()..gate = Completer<void>();
      await tester.pumpWidget(
        AppLocaleScope(
          controller: AppLocaleController.instance,
          child: MaterialApp(
            home: _DashboardHarness(quickSettingsService: service),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final control = target.finder();
      await tester.ensureVisible(control);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(control, warnIfMissed: false);
      await tester.pump();

      expect(service.applyCount, 1, reason: target.name);
      expect(service.lastKey, target.key, reason: target.name);
      expect(
        find.byKey(
          const ValueKey('dashboard_activity_indicator'),
        ),
        findsOneWidget,
        reason: target.name,
      );
      expect(
        find.byKey(const ValueKey('quick_setting_loading_indicator')),
        findsNothing,
        reason: target.name,
      );

      service.gate!.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    }
  });

  testWidgets('quick setting controls stay locked during an apply operation',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    await AppLocaleController.instance.load();
    final service = _FakeQuickSettingsService()..gate = Completer<void>();

    await tester.pumpWidget(
      AppLocaleScope(
        controller: AppLocaleController.instance,
        child: MaterialApp(
          home: _DashboardHarness(quickSettingsService: service),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(
        const ValueKey('quick_setting_proxy_OpenClashProxyMode.global')));
    await tester.pump();
    await tester.tap(
      find.byKey(
        const ValueKey('quick_setting_proxy_OpenClashProxyMode.global'),
      ),
    );
    await tester.pump();
    expect(service.applyCount, 1);
    expect(find.text('Applying setting...'), findsNothing);
    expect(
      find.byKey(
        const ValueKey('dashboard_activity_indicator'),
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('quick_setting_loading_indicator')),
      findsNothing,
    );

    await tester.tap(
      find.byKey(
        const ValueKey('quick_setting_area_OpenClashAreaBypass.overseas'),
      ),
      warnIfMissed: false,
    );
    await tester.pump();
    expect(service.applyCount, 1);

    service.gate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Proxy mode updated'), findsNothing);
    expect(
      find.byKey(
        const ValueKey('dashboard_activity_indicator'),
      ),
      findsNothing,
    );
  });

  testWidgets('auto sync refreshes while visible and pauses when covered',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    await AppLocaleController.instance.load();
    final service = _FakeQuickSettingsService();

    await tester.pumpWidget(
      AppLocaleScope(
        controller: AppLocaleController.instance,
        child: MaterialApp(
          navigatorObservers: [shellRouteObserver],
          theme: AppTheme.light(),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => _DashboardHarness(
                      quickSettingsService: service,
                    ),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(service.loadCount, 1);

    await tester.pump(const Duration(seconds: 15));
    await tester.pump();
    expect(service.loadCount, 2);

    unawaited(
      Navigator.of(tester.element(find.byType(_DashboardHarness))).push(
        MaterialPageRoute(
          builder: (_) => const Scaffold(body: Text('covered')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final coveredLoadCount = service.loadCount;
    await tester.pump(const Duration(seconds: 6));
    await tester.pump();
    expect(service.loadCount, coveredLoadCount);

    Navigator.of(tester.element(find.text('covered'))).pop();
    await tester.pumpAndSettle();
    expect(service.loadCount, greaterThan(coveredLoadCount));

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('silent auto sync does not block quick setting taps',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    await AppLocaleController.instance.load();
    final service = _FakeQuickSettingsService()..captureLoadSnapshot = true;

    await tester.pumpWidget(
      AppLocaleScope(
        controller: AppLocaleController.instance,
        child: MaterialApp(
          navigatorObservers: [shellRouteObserver],
          home: _DashboardHarness(quickSettingsService: service),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(service.loadCount, 1);

    service.loadGate = Completer<void>();
    await tester.pump(const Duration(seconds: 15));
    await tester.pump();
    expect(service.loadCount, 2);

    await tester.ensureVisible(find.byKey(
        const ValueKey('quick_setting_proxy_OpenClashProxyMode.global')));
    await tester.pump();
    await tester.tap(
      find.byKey(
        const ValueKey('quick_setting_proxy_OpenClashProxyMode.global'),
      ),
    );
    await tester.pump();
    expect(service.applyCount, 1);

    service.loadGate!.complete();
    await tester.pumpAndSettle();
    expect(service._settings.proxyMode, OpenClashProxyMode.global);
    expect(service.applyCount, 1);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('silent auto sync failures do not show feedback banners',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    await AppLocaleController.instance.load();
    final service = _FakeQuickSettingsService();

    await tester.pumpWidget(
      AppLocaleScope(
        controller: AppLocaleController.instance,
        child: MaterialApp(
          navigatorObservers: [shellRouteObserver],
          home: _DashboardHarness(quickSettingsService: service),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(service.loadCount, 1);

    service.loadError = Exception('boom');
    await tester.pump(const Duration(seconds: 15));
    await tester.pump();

    expect(service.loadCount, 2);
    expect(find.byKey(const ValueKey('app_feedback_banner')), findsNothing);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('quick setting failures use the transient feedback banner',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    await AppLocaleController.instance.load();
    final service = _FakeQuickSettingsService()
      ..failureCode = 'controller_unauthorized'
      ..failureDetail = 'HTTP 401: invalid token';

    await tester.pumpWidget(
      AppLocaleScope(
        controller: AppLocaleController.instance,
        child: MaterialApp(
          home: _DashboardHarness(quickSettingsService: service),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(
        const ValueKey('quick_setting_proxy_OpenClashProxyMode.global')));
    await tester.pump();
    await tester.tap(
      find.byKey(
        const ValueKey('quick_setting_proxy_OpenClashProxyMode.global'),
      ),
    );
    await tester.pump();

    expect(
      find.byKey(const ValueKey('app_feedback_banner')),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.error_outline_rounded), findsOneWidget);
    expect(find.textContaining('HTTP 401: invalid token'), findsOneWidget);
    expect(find.text('Applying setting...'), findsNothing);
  });

  testWidgets('saved run mode failure offers a restart retry', (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'zh_CN'});
    await AppLocaleController.instance.load();
    final service = _FakeQuickSettingsService()
      ..failureCode = 'restart_failed'
      ..failureDetail = '重启或等待 OpenClash 上线：连接超时'
      ..failureChangesPersisted = true
      ..failureCanRetry = true;

    await tester.pumpWidget(
      AppLocaleScope(
        controller: AppLocaleController.instance,
        child: MaterialApp(
          home: _DashboardHarness(quickSettingsService: service),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(
        const ValueKey('quick_setting_run_OpenClashRunVariant.tun'),
      ),
    );
    await tester.pump();

    expect(
      find.textContaining('设置已保存，但代理服务未恢复正常'),
      findsOneWidget,
    );
    expect(find.textContaining('可使用重启按钮重试'), findsOneWidget);
  });

  testWidgets('reopened control center keeps showing a running restart',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    await AppLocaleController.instance.load();
    final gate = Completer<void>();
    final coordinator = OpenClashRestartCoordinator(
      restartCommand: (_) => gate.future,
      healthProbe: () async {},
      delay: (_) async {},
      initialWait: Duration.zero,
      requiredHealthyChecks: 1,
      terminalStateDuration: Duration.zero,
    );
    addTearDown(coordinator.dispose);
    final restart = coordinator.restart();

    await tester.pumpWidget(
      AppLocaleScope(
        controller: AppLocaleController.instance,
        child: MaterialApp(
          home: _DashboardHarness(
            autoLoad: false,
            restartCoordinator: coordinator,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Restarting proxy service...'), findsOneWidget);
    expect(
      find.byKey(
        const ValueKey('dashboard_activity_indicator'),
      ),
      findsOneWidget,
    );
    final restartButton = find.descendant(
      of: find.byKey(const ValueKey('maintenance_restart')),
      matching: find.byType(FilledButton),
    );
    expect(
      find.descendant(
        of: restartButton,
        matching: find.byType(CircularProgressIndicator),
      ),
      findsNothing,
    );

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    await tester.pumpWidget(
      AppLocaleScope(
        controller: AppLocaleController.instance,
        child: MaterialApp(
          home: _DashboardHarness(
            autoLoad: false,
            restartCoordinator: coordinator,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Restarting proxy service...'), findsOneWidget);

    gate.complete();
    await restart;
  });
}

class _FakeQuickSettingsService extends OpenClashQuickSettingsService {
  _FakeQuickSettingsService() : super(commandRunner: (_) async => '');

  int applyCount = 0;
  int loadCount = 0;
  OpenClashQuickSettingKey? lastKey;
  OpenClashQuickSettings? lastDesired;
  Completer<void>? gate;
  Completer<void>? loadGate;
  bool captureLoadSnapshot = false;
  Object? loadError;
  String? failureCode;
  String? failureDetail;
  bool failureChangesPersisted = false;
  bool failureCanRetry = false;
  OpenClashQuickSettings _settings = _initialSettings;

  @override
  Future<OpenClashQuickSettings> load(
      {bool preferLiveProxyMode = true,
      OpenClashCommandRunner? readRunner}) async {
    loadCount++;
    final error = loadError;
    if (error != null) throw error;
    final snapshot = _settings;
    await loadGate?.future;
    return captureLoadSnapshot ? snapshot : _settings;
  }

  @override
  Future<OpenClashQuickSettingApplyResult> applyChange({
    required OpenClashQuickSettings original,
    required OpenClashQuickSettings desired,
    required OpenClashQuickSettingKey key,
  }) async {
    applyCount++;
    lastKey = key;
    lastDesired = desired;
    await gate?.future;
    if (failureCode != null) {
      return OpenClashQuickSettingApplyResult.failure(
        settings: original,
        errorCode: failureCode!,
        errorDetail: failureDetail,
        failureStage: failureChangesPersisted ? '重启 OpenClash' : null,
        rollbackAttempted: true,
        rollbackSucceeded: true,
        changesPersisted: failureChangesPersisted,
        canRetry: failureCanRetry,
      );
    }
    _settings = desired;
    return OpenClashQuickSettingApplyResult.success(desired);
  }

  static const _initialSettings = OpenClashQuickSettings(
    baseMode: OpenClashBaseMode.fakeIp,
    runVariant: OpenClashRunVariant.compatibility,
    proxyMode: OpenClashProxyMode.rule,
    areaBypass: OpenClashAreaBypass.disabled,
    snifferEnabled: false,
    dnsProxyEnabled: false,
    streamUnlockEnabled: false,
    routerSelfProxyEnabled: true,
    streamUnlockSupported: true,
    rawRunMode: 'fake-ip',
  );
}

class _DashboardHarness extends StatelessWidget {
  final bool autoLoad;
  final OpenClashQuickSettingsService? quickSettingsService;
  final OpenClashRestartCoordinator? restartCoordinator;
  final Future<ClashActiveConfig> Function()? loadActiveConfig;
  final int recoveryRevision;
  const _DashboardHarness(
      {this.autoLoad = true,
      this.loadActiveConfig,
      this.recoveryRevision = 0,
      this.quickSettingsService,
      this.restartCoordinator});
  @override
  Widget build(BuildContext context) => AppLocaleScope(
      controller: AppLocaleController.instance,
      child: DashboardControls(
        autoLoad: autoLoad,
        loadActiveConfig:
            loadActiveConfig ?? () async => const ClashActiveConfig(file: null),
        recoveryRevision: recoveryRevision,
        quickSettingsService: quickSettingsService,
        restartCoordinator: restartCoordinator,
        builder: (context, cards) => Scaffold(
          appBar: HomeAppBar(
            showConsoleButton: false,
            backgroundColor: Colors.white,
            foregroundColor: Colors.black,
            dividerColor: Colors.black12,
            onConsolePressed: () {},
            activityLabel: cards.activityLabel,
          ),
          body: ListView(
              physics: const ClampingScrollPhysics(),
              padding: const EdgeInsets.all(16),
              children: [
                cards.operations,
                const SizedBox(height: 12),
                cards.quickSettings,
                const SizedBox(height: 12),
                cards.currentYaml,
              ]),
        ),
      ));
}
