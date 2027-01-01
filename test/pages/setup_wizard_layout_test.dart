import 'package:proxly/services/controller_connection_state.dart';
import 'package:proxly/pages/main_shell.dart';
import 'package:proxly/features/app_configuration/app_configuration.dart';
import 'dart:async';
import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter/services.dart';
import 'package:proxly/app_navigator.dart';
import 'package:proxly/features/appearance/appearance_page.dart';
import 'package:proxly/main.dart';
import 'package:proxly/widgets/app_buttons.dart';
import 'package:proxly/features/onboarding/setup_theme_preview.dart';
import 'package:proxly/services/connection_settings_store.dart';
import 'package:proxly/services/optional_settings_visibility.dart';
import 'package:proxly/services/router_detection_service.dart';
import 'package:proxly/services/router_tool.dart';
import 'package:proxly/services/ssh_host_trust_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:proxly/l10n/app_locale.dart';
import 'package:proxly/pages/setup_wizard_page.dart';
import 'package:proxly/pages/device_management_page.dart';
import 'package:proxly/pages/settings_page.dart';
import 'package:proxly/theme/app_theme.dart';
import 'package:proxly/theme/appearance.dart';
import 'package:proxly/services/connection_panel_preferences.dart';
import 'package:proxly/widgets/adaptive_ui.dart';
import 'package:proxly/widgets/controller_form_fields.dart';
import 'package:proxly/widgets/keyboard_focus_reveal.dart';
import 'package:proxly/widgets/app_popup.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _legalCheckbox = find.byKey(const ValueKey('setup_legal_consent'));

Future<void> _acceptAndStartSetup(WidgetTester tester) async {
  await tester.tap(_legalCheckbox);
  await tester.pump();
  await tester.tap(find.text('Get started'));
  await tester.pumpAndSettle();
}

Future<void> _goToConnection(WidgetTester tester) async {
  await _acceptAndStartSetup(tester);
  await tester.tap(find.text('Continue'));
  await tester.pumpAndSettle();
}

Future<void> _openLegalDocument(
  WidgetTester tester,
  Finder link,
  String asset,
) async {
  await tester.runAsync(() async {
    await tester.tap(link);
    await tester.pump();
    await rootBundle.loadString(asset);
  });
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('unchecked consent can be declined or accepted from the dialog',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    await AppLocaleController.instance.load();
    await tester.pumpWidget(AppLocaleScope(
      controller: AppLocaleController.instance,
      child:
          MaterialApp(theme: AppTheme.light(), home: const SetupWizardPage()),
    ));

    final start = find.text('Get started');
    final dialog = find.byType(AppDialog);
    final preferences = find.byKey(const ValueKey('setup_preferences_scroll'));
    final config = find.byKey(const ValueKey('setup_config_scroll'));
    expect(tester.widget<Checkbox>(_legalCheckbox).value, isFalse);
    expect(tester.getBottomLeft(_legalCheckbox).dy,
        lessThan(tester.getTopLeft(start).dy));

    await tester.tap(start);
    await tester.pumpAndSettle();
    expect(dialog, findsOneWidget);
    expect(preferences.hitTestable(), findsNothing);
    expect(config.hitTestable(), findsNothing);
    await tester.tap(find.text('Disagree'));
    await tester.pumpAndSettle();
    expect(start.hitTestable(), findsOneWidget);
    expect(tester.widget<Checkbox>(_legalCheckbox).value, isFalse);

    await tester.tap(start);
    await tester.pumpAndSettle();
    final privacy = find.descendant(
      of: dialog,
      matching: find.byKey(const ValueKey('setup_legal_privacy')),
    );
    await _openLegalDocument(
        tester, privacy, 'assets/onboarding/privacy.en.md');
    expect(tester.widget<Markdown>(find.byType(Markdown)).data,
        contains('How the app uses information'));
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Agree and continue'));
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
    expect(preferences.hitTestable(), findsOneWidget);
    expect(config.hitTestable(), findsNothing);
    expect(find.text('Import app configuration'), findsOneWidget);
    expect(find.text('Export app configuration'), findsNothing);
    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(tester.widget<Checkbox>(_legalCheckbox).value, isTrue);
  });

  for (final (language, assetSuffix, labels, sections) in [
    (
      'zh_CN',
      'zh',
      ['《使用须知》', '《免责声明》', '《隐私政策》'],
      ['用途与使用规则', '中国大陆网络法律风险声明', '应用如何使用信息'],
    ),
    (
      'en',
      'en',
      ['Terms of Use', 'Disclaimer', 'Privacy Policy'],
      ['Purpose and use', 'provided as is', 'How the app uses information'],
    ),
  ]) {
    testWidgets('welcome opens each bundled legal document in $language',
        (tester) async {
      SharedPreferences.setMockInitialValues({'app_language': language});
      await AppLocaleController.instance.load();
      await tester.pumpWidget(AppLocaleScope(
        controller: AppLocaleController.instance,
        child:
            MaterialApp(theme: AppTheme.dark(), home: const SetupWizardPage()),
      ));

      for (final (index, name) in ['terms', 'disclaimer', 'privacy'].indexed) {
        final link = find.widgetWithText(TextButton, labels[index]);
        final linkStyle = tester.widget<TextButton>(link).style!;
        expect(linkStyle.splashFactory, isA<AppRippleFactory>());
        expect(linkStyle.overlayColor!.resolve({WidgetState.pressed}),
            Colors.transparent);
        expect(linkStyle.foregroundColor!.resolve({}), AppTheme.darkPrimary);
        await _openLegalDocument(
          tester,
          link,
          'assets/onboarding/$name.$assetSuffix.md',
        );

        final body = tester.widget<Markdown>(find.byType(Markdown)).data;
        expect(body, contains(sections[index]));
        if (language == 'en') {
          expect(body, isNot(contains('中国大陆网络法律风险声明')));
        }
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(tester.widget<Checkbox>(_legalCheckbox).value, isFalse);
      }
    });
  }

  testWidgets('import stages preferences and devices until setup finishes',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'app_language': 'en',
      'automatic_update_check_enabled': false,
    });
    await AppLocaleController.instance.load();
    final previousAppearance = Appearance.current.value;
    addTearDown(() => Appearance.current.value = previousAppearance);
    const channel =
        MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    final messenger = tester.binding.defaultBinaryMessenger;
    final secrets = <String, String>{};
    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = Map<String, dynamic>.from(call.arguments as Map);
      final key = args['key'] as String;
      if (call.method == 'write') secrets[key] = args['value'] as String;
      if (call.method == 'read') return secrets[key];
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final backup = Uint8List.fromList(utf8.encode(jsonEncode({
      'format': 'proxly-app-configuration',
      'version': 1,
      'preferences': {
        'theme_mode': 'dark',
        'connections_tab_mode': 'native',
        ConnectionPanelPreferences.useZashboardTabsKey: true,
        OptionalSettingsVisibility.preferenceKey: true,
      },
      'devices': [
        {
          'name': 'Lab',
          'host': 'lab.local:9095',
          'sshPort': 2222,
          'routerTool': 'nikki',
        },
        {
          'name': 'Office',
          'host': 'office.local:9090',
          'sshPort': 22,
          'routerTool': 'generic',
        },
      ],
    })));
    FilePicker.platform = _BackupFilePicker(backup);
    final detector = _Detection(() async => const RouterDetectionResult(
        tool: RouterTool.openClash, core: ProxyCore.mihomo, version: 'test'));
    await tester.pumpWidget(AppLocaleScope(
        controller: AppLocaleController.instance,
        child: MaterialApp(
            theme: AppTheme.light(),
            home: SetupWizardPage(detectionService: detector))));
    await _acceptAndStartSetup(tester);
    await tester.ensureVisible(find.text('Import app configuration'));
    await tester.tap(find.text('Import app configuration'));
    await tester.pumpAndSettle();
    final importInDialog = find.descendant(
        of: find.byType(AppDialog),
        matching: find.text('Import app configuration'));
    await tester.tap(importInDialog);
    await tester.pumpAndSettle();

    final prefs = await SharedPreferences.getInstance();
    final store = ConnectionSettingsStore.instance;
    expect(
        tester.widget<ThemeModeSelector>(find.byType(ThemeModeSelector)).mode,
        ThemeMode.dark);
    expect(find.text('Connections page display'), findsNothing);
    expect(prefs.get('theme_mode'), isNull);
    expect(await store.loadDevices(), isEmpty);
    expect(secrets, isEmpty);
    const key = ConnectionPanelPreferences.useZashboardTabsKey;
    final panel = find.byTooltip(tr('代理与连接面板'));
    expect(find.descendant(of: panel, matching: find.text('Zashboard')),
        findsOneWidget);
    expect(prefs.get(key), isNull);
    await tester.ensureVisible(panel);
    await tester.tap(panel);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, tr('原生')));
    await tester.pumpAndSettle();
    expect(prefs.get(key), isNull);

    final motion = find.byTooltip(tr('切换动画'));
    await tester.ensureVisible(motion);
    await tester.tap(motion);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, tr('滑动')));
    await tester.pumpAndSettle();
    expect(prefs.get(Appearance.preferenceKey), isNull);
    final light = find.byKey(const ValueKey('theme_mode_light'));
    await tester.ensureVisible(light);
    await tester.tap(light);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    Finder field(String key) => find.byKey(ValueKey(key));
    String textIn(String key) =>
        tester.widget<TextField>(field(key)).controller!.text;
    expect(textIn('controller_name_field'), 'Lab');
    expect(textIn('controller_address_field'), 'lab.local');
    expect(textIn('controller_port_field'), '9095');
    expect(textIn('ssh_port_field'), '2222');
    expect(textIn('controller_secret_field'), isEmpty);
    await tester.enterText(field('controller_name_field'), 'My Lab');
    await tester.enterText(field('controller_secret_field'), 'new-secret');
    await tester.tap(find.text('Finish setup'));
    await tester.pump(const Duration(milliseconds: 20));

    final devices = await store.loadDevices();
    expect(devices.map((device) => device.name), ['My Lab', 'Office']);
    expect(store.activeDevice?.routerTool, RouterTool.nikki);
    expect(store.activeDevice?.id, detector.lastSshDeviceId);
    expect((await store.loadDevice(devices.first.id)).token, 'new-secret');
    expect((await store.loadDevice(devices.last.id)).token, isEmpty);
    expect(prefs.getString('theme_mode'), 'light');
    expect(prefs.getBool(key), isFalse);
    expect(Appearance.decode(prefs.get(Appearance.preferenceKey)).motion,
        TabMotion.slide);
    expect(prefs.getString('connections_tab_mode'), isNull);
    expect(OptionalSettingsVisibility.read(prefs), isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'preferences precede controller settings and returning keeps the draft',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'app_language': 'en',
      OptionalSettingsVisibility.preferenceKey: true,
    });
    await AppLocaleController.instance.load();
    await tester.pumpWidget(AppLocaleScope(
        controller: AppLocaleController.instance,
        child: MaterialApp(
            theme: AppTheme.light(), home: const SetupWizardPage())));
    final language = find.byType(AppLanguagePicker);
    expect(
        find.descendant(
            of: language, matching: find.byIcon(Icons.unfold_more_rounded)),
        findsOneWidget);
    expect(tester.getRect(language).right,
        closeTo(tester.getRect(find.byType(PageView)).right - 32, 0.01));
    await _acceptAndStartSetup(tester);
    expect(find.text('Preferences'), findsOneWidget);
    AppActionButton action(String label) =>
        tester.widget<AppActionButton>(find.ancestor(
            of: find.text(label), matching: find.byType(AppActionButton)));
    expect(action('Back').variant, AppButtonVariant.outlined);
    expect(tester.getTopLeft(find.text('Appearance')).dy,
        lessThan(tester.getTopLeft(find.text('Import app configuration')).dy));
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.byType(DropdownButtonFormField<RouterTool>), findsNothing);
    expect(find.text('Identify proxy software and core'), findsNothing);
    expect(action('Demo').variant, AppButtonVariant.outlined);
    final selector = find.byKey(const ValueKey('controller_backend_picker'));
    expect(tester.widget(selector), isA<AppSelect<RouterTool>>());
    expect(
      find.descendant(
          of: selector, matching: find.byIcon(Icons.unfold_more_rounded)),
      findsOneWidget,
    );
    await tester.tap(find.text('Proxy backend'));
    await tester.pumpAndSettle();
    expect(find.byType(MenuItemButton), findsNothing);
    final backendValue = find.text('Detect automatically');
    expect(backendValue, findsOneWidget);
    expect(tester.getRect(find.text('Proxy backend')).right,
        lessThanOrEqualTo(tester.getRect(backendValue).left));
    final address = find.byKey(const ValueKey('controller_address_field'));
    final port = find.byKey(const ValueKey('controller_port_field'));
    final sshPort = find.byKey(const ValueKey('ssh_port_field'));
    final sshSecret = find.byKey(const ValueKey('ssh_secret_field'));
    String value(Finder field) =>
        tester.widget<TextField>(field).controller!.text;
    expect(value(address), isEmpty);
    expect(value(port), isEmpty);
    await tester.tap(address);
    await tester.pump();
    expect(value(address), isEmpty);
    await tester.tap(port);
    await tester.pumpAndSettle();
    expect(value(address), '192.168.1.1');
    expect(value(port), isEmpty);
    await tester.tap(address);
    await tester.pumpAndSettle();
    expect(value(port), '9090');
    await tester.enterText(address, 'router.local:9098');
    await tester.enterText(port, '9095');
    await tester.ensureVisible(sshSecret);
    await tester.enterText(sshSecret, 'test-only-password');
    await tester.ensureVisible(sshPort);
    await tester.tap(sshPort);
    await tester.pumpAndSettle();
    expect(value(sshPort), isEmpty);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    expect(value(sshPort), '22');
    await tester.ensureVisible(selector);
    await tester.tap(selector);
    await tester.pumpAndSettle();
    final options = tester.widget<AppSelect<RouterTool>>(selector);
    expect(options.value, isNull);
    expect(options.options.keys, unorderedEquals(RouterTool.values));
    expect(
        find.byType(MenuItemButton), findsNWidgets(RouterTool.values.length));
    await tester.tap(find.text('OpenClash'));
    await tester.pumpAndSettle();
    await tester.enterText(port, '9096');
    expect(find.text('OpenClash'), findsOneWidget);
    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Preferences'), findsOneWidget);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('OpenClash'), findsOneWidget);
    expect(value(port), '9096');
    expect(value(sshPort), '22');
    await tester.pumpWidget(const SizedBox());
  });

  for (final outcome in ['restore', 'skip', 'missing', 'error']) {
    testWidgets('setup defers backup discovery until online ($outcome)',
        (tester) async {
      SharedPreferences.setMockInitialValues(
          {'app_language': 'en', 'automatic_update_check_enabled': false});
      await AppLocaleController.instance.load();
      final connection = ControllerConnectionState.instance..reset();
      const channel =
          MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
      final messenger = tester.binding.defaultBinaryMessenger;
      final secrets = <String, String>{};
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = Map<String, dynamic>.from(call.arguments as Map);
        final key = args['key'] as String;
        if (call.method == 'write') secrets[key] = args['value'] as String;
        if (call.method == 'read') return secrets[key];
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final reads = <ConnectionSettings>[];
      await tester.pumpWidget(AppLocaleScope(
          controller: AppLocaleController.instance,
          child: MaterialApp(
              theme: AppTheme.light(),
              home: SetupWizardPage(
                  detectionService:
                      _Detection(() async => throw StateError('offline')),
                  readBackup: (device) async {
                    reads.add(device);
                    if (outcome == 'error') throw const FormatException();
                    if (outcome == 'missing') return null;
                    return AppConfiguration.decode(
                        Uint8List.fromList(utf8.encode(jsonEncode({
                      'format': 'proxly-app-configuration',
                      'version': 1,
                      'preferences': {'theme_mode': 'dark'},
                      'devices': []
                    }))));
                  }))));
      await _goToConnection(tester);
      expect(reads, isEmpty);
      await tester.enterText(
          find.byKey(const ValueKey('controller_address_field')),
          'router.local');
      final password = find.byKey(const ValueKey('ssh_secret_field'));
      await tester.ensureVisible(password);
      await tester.enterText(password, 'test-password');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      expect(reads, isEmpty);
      await tester.tap(find.text('Finish setup'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(find.byType(MainShell), findsOneWidget);
      expect(reads, isEmpty);
      final prefs = await SharedPreferences.getInstance();
      final before = prefs.getString('theme_mode');
      expect(before, isNotNull);
      connection.reportStatus(connection.observe(), 200);
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(reads.single.host, 'router.local:9090');
      expect(reads.single.sshPassword, 'test-password');
      expect(prefs.getString('theme_mode'), before);
      if (outcome == 'restore' || outcome == 'skip') {
        expect(find.text('Restore from router'), findsOneWidget);
        await tester.tap(find.text(outcome == 'restore' ? 'Restore' : 'Skip'));
      } else {
        expect(find.text('Restore from router'), findsNothing);
        expect(find.byKey(const ValueKey('app_feedback_banner')), findsNothing);
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(prefs.getString('theme_mode'),
          outcome == 'restore' ? 'dark' : before);
      expect((await ConnectionSettingsStore.instance.load()).sshPassword,
          'test-password');
      connection.reportOffline(connection.observe());
      connection.reportStatus(connection.observe(), 200);
      await tester.pump();
      expect(reads, hasLength(1));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('old detection cannot save changed inputs or duplicate requests',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    await AppLocaleController.instance.load();
    final response = Completer<RouterDetectionResult>();
    final retry = Completer<RouterDetectionResult>();
    var calls = 0;
    final detector = _Detection(() async {
      calls++;
      return calls == 1 ? response.future : retry.future;
    });
    await tester.pumpWidget(AppLocaleScope(
        controller: AppLocaleController.instance,
        child: MaterialApp(
            theme: AppTheme.light(),
            home: SetupWizardPage(detectionService: detector))));
    await _goToConnection(tester);
    final address = find.byKey(const ValueKey('controller_address_field'));
    await tester.enterText(address, 'old-router.local:9090');
    final nextPosition = tester.getCenter(find.text('Finish setup'));
    await tester.tapAt(nextPosition);
    await tester.pump();
    expect(calls, 1);
    expect(find.text('Preferences'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.tapAt(nextPosition);
    await tester.pump();
    expect(calls, 1);
    await tester.enterText(address, 'new-router.local:9090');
    response.complete(const RouterDetectionResult(
        tool: RouterTool.nikki, core: ProxyCore.mihomo, version: 'old'));
    await tester.pumpAndSettle();
    expect(find.text('Connection settings'), findsOneWidget);
    expect(await ConnectionSettingsStore.instance.loadDevices(), isEmpty);
    await tester.tap(find.text('Finish setup'));
    await tester.pump();
    expect(calls, 2);
    expect(detector.lastHost, 'new-router.local:9090');
    expect(find.byType(MenuItemButton), findsNothing);
    await tester.pumpWidget(const SizedBox());
    retry.complete(const RouterDetectionResult(
        tool: RouterTool.generic, core: ProxyCore.unknown, version: 'new'));
    await tester.pump();
  });

  for (final choice in [RouterTool.nikki, RouterTool.generic, null]) {
    testWidgets('finishing setup persists software choice $choice',
        (tester) async {
      SharedPreferences.setMockInitialValues({
        'app_language': 'en',
        'automatic_update_check_enabled': false,
        'connections_tab_mode': 'native',
      });
      const channel =
          MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
      final secrets = <String, String>{};
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
          (call) async {
        final args = Map<String, dynamic>.from(call.arguments as Map);
        if (call.method == 'write') secrets[args['key']] = args['value'];
        if (call.method == 'read') return secrets[args['key']];
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null));
      await AppLocaleController.instance.load();
      final trust = SshHostTrustService.forTesting();
      addTearDown(trust.dispose);
      final fingerprint =
          Uint8List.fromList(utf8.encode('SHA256:initialRouter'));
      late final _Detection detector;
      detector = _Detection(() async {
        if (choice == null) throw StateError('offline');
        if (choice == RouterTool.nikki) {
          expect(detector.lastSshDeviceId, isNotNull);
          expect(
            await trust.verify('192.168.1.42', 2222, 'ssh-ed25519', fingerprint,
                deviceId: detector.lastSshDeviceId),
            isTrue,
          );
        }
        return RouterDetectionResult(
            tool: choice, core: ProxyCore.mihomo, version: 'test');
      });
      await tester.pumpWidget(AppLocaleScope(
          controller: AppLocaleController.instance,
          child: MaterialApp(
              navigatorKey: rootNavigatorKey,
              theme: AppTheme.light(),
              home: SetupWizardPage(detectionService: detector))));
      await _acceptAndStartSetup(tester);
      expect(find.text('Connections page display'), findsNothing);
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      final controllerPort =
          find.byKey(const ValueKey('controller_port_field'));
      final sshPort = find.byKey(const ValueKey('ssh_port_field'));
      expect(
          tester.widget<TextField>(controllerPort).controller!.text, isEmpty);
      expect(tester.widget<TextField>(sshPort).controller!.text, isEmpty);
      expect(find.descendant(of: sshPort, matching: find.text('22')),
          findsNothing);
      await tester.enterText(
        find.byKey(const ValueKey('controller_address_field')),
        '192.168.1.42',
      );
      if (choice == RouterTool.nikki) {
        await tester.ensureVisible(controllerPort);
        await tester.enterText(controllerPort, '9095');
        await tester.ensureVisible(sshPort);
        await tester.enterText(sshPort, '2222');
      }
      if (choice == RouterTool.nikki) {
        final name = find.byKey(const ValueKey('controller_name_field'));
        await tester.ensureVisible(name);
        await tester.enterText(name, ' Home Lab ');
      }
      if (choice != null) {
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        final selector =
            find.byKey(const ValueKey('controller_backend_picker'));
        await tester.ensureVisible(selector);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Detect automatically'));
        await tester.pumpAndSettle();
        final option = choice == RouterTool.generic
            ? 'Mihomo / Clash generic configuration'
            : tr(choice.label);
        await tester.tap(find.widgetWithText(MenuItemButton, option));
        await tester.pumpAndSettle();
        if (choice == RouterTool.generic) {
          expect(
              find.descendant(
                  of: selector, matching: find.text('Generic config')),
              findsOneWidget);
        }
      }
      await tester.tap(find.text('Finish setup'));
      if (choice == RouterTool.nikki) {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.text('Verify SSH device identity'), findsOneWidget);
        await tester.tap(find.text('Trust and continue'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
      }
      await tester.pump(const Duration(milliseconds: 20));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('connections_tab_mode'), 'native');
      final store = ConnectionSettingsStore.instance;
      final saved = await store.load();
      expect(
          saved.host,
          choice == RouterTool.nikki
              ? '192.168.1.42:9095'
              : '192.168.1.42:9090');
      expect(saved.sshPort, choice == RouterTool.nikki ? 2222 : 22);
      expect(saved.routerTool, choice ?? RouterTool.generic);
      expect(saved.core, choice == null ? ProxyCore.unknown : ProxyCore.mihomo);
      expect(store.activeDevice?.name,
          choice == RouterTool.nikki ? 'Home Lab' : '192.168.1.42:9090');
      expect(store.activeDevice?.toolConfirmed, isTrue);
      expect(store.activeDevice?.selectionPending, isFalse);
      expect(saved.deviceId, detector.lastSshDeviceId);
      if (choice == RouterTool.nikki) {
        final verified =
            trust.verify('192.168.1.42', 2222, 'ssh-ed25519', fingerprint);
        await tester.pump();
        expect(find.text('Verify SSH device identity'), findsNothing);
        expect(await verified, isTrue);
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 4));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
      'a newly focused connection field starts with its caret at the end',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    await AppLocaleController.instance.load();
    await tester.pumpWidget(AppLocaleScope(
      controller: AppLocaleController.instance,
      child:
          MaterialApp(theme: AppTheme.light(), home: const SetupWizardPage()),
    ));
    await _goToConnection(tester);

    final name = find.byKey(const ValueKey('controller_name_field'));
    final field = tester.widget<TextField>(name);
    final controller = field.controller!;
    controller.text = 'Home Lab';
    await tester.pump();
    final editable = tester.state<EditableTextState>(
      find.descendant(of: name, matching: find.byType(EditableText)),
    );
    expect(editable.widget.focusNode.hasFocus, isFalse);
    Offset earlyPosition() {
      final box = editable.renderEditable;
      return box.localToGlobal(
        box.getLocalRectForCaret(const TextPosition(offset: 2)).center,
      );
    }

    await tester.tapAt(earlyPosition());
    await tester.pumpAndSettle();
    expect(editable.widget.focusNode.hasFocus, isTrue);
    expect(controller.selection.baseOffset, controller.text.length);

    await tester.pump(const Duration(milliseconds: 500));
    await tester.tapAt(earlyPosition());
    await tester.pump();
    expect(controller.selection.baseOffset, lessThan(controller.text.length));
  },
      variant:
          TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));

  testWidgets('outlined fields float their labels before revealing hints',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    await AppLocaleController.instance.load();
    await tester.pumpWidget(AppLocaleScope(
      controller: AppLocaleController.instance,
      child:
          MaterialApp(theme: AppTheme.light(), home: const SetupWizardPage()),
    ));
    await _goToConnection(tester);

    final form = find.byType(ControllerFormFields);
    expect(find.descendant(of: form, matching: find.byType(Divider)),
        findsNothing);
    final fields = tester.widgetList<TextField>(
        find.descendant(of: form, matching: find.byType(TextField)));
    expect(fields, hasLength(6));
    for (final field in fields) {
      expect(field.decoration!.border, isA<OutlineInputBorder>());
      expect(field.decoration!.filled, isTrue);
    }

    for (final (key, title, placeholder) in [
      ('controller_address_field', 'Controller address', '192.168.1.1'),
      ('controller_port_field', 'Controller port', '9090'),
      ('ssh_port_field', 'SSH port', '22'),
    ]) {
      final field = find.byKey(ValueKey(key));
      final label = find.descendant(of: field, matching: find.text(title));
      final hint = find.descendant(
        of: field,
        matching: find.byWidgetPredicate(
          (widget) => widget is Text && widget.data == placeholder,
        ),
      );
      await tester.ensureVisible(field);
      await tester.pumpAndSettle();
      final restingLabelY =
          tester.getTopLeft(label).dy - tester.getTopLeft(field).dy;
      expect(hint, findsNothing);

      await tester.tap(field);
      await tester.pump();
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      final hintOpacity =
          find.ancestor(of: hint, matching: find.byType(Opacity)).first;
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.widget<Opacity>(hintOpacity).opacity, 0);

      await tester.pumpAndSettle();
      expect(tester.getTopLeft(label).dy - tester.getTopLeft(field).dy,
          lessThan(restingLabelY));
      expect(tester.getRect(label).center.dy,
          closeTo(tester.getTopLeft(field).dy, 2));
      expect(tester.widget<Opacity>(hintOpacity).opacity, 1);
      expect(
          tester.getTopLeft(hint).dx, closeTo(tester.getTopLeft(label).dx, .1));
      final palette = AppPalette.of(tester.element(field));
      expect(
          tester.widget<Text>(hint).style!.color,
          Color.alphaBlend(
              palette.textSecondary.withValues(alpha: .84), palette.surface));

      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      expect(hint, findsNothing);
      expect(tester.widget<TextField>(field).controller!.text, placeholder);
      expect(tester.getRect(label).center.dy,
          closeTo(tester.getTopLeft(field).dy, 2));
    }
  });

  testWidgets('all controller forms show test feedback below their actions',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'app_language': 'en',
      'clash_host': 'router.local:9090',
    });
    const secureStorage =
        MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(secureStorage, (call) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(secureStorage, null));
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 560);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await AppLocaleController.instance.load();
    final service = _Detection(() async => const RouterDetectionResult(
        tool: RouterTool.generic, core: ProxyCore.mihomo, version: 'test'));
    Future<void> pumpPage(Widget page) async {
      await tester.pumpWidget(AppLocaleScope(
        controller: AppLocaleController.instance,
        child: MaterialApp(theme: AppTheme.light(), home: page),
      ));
      await tester.pumpAndSettle();
    }

    final address = find.byKey(const ValueKey('controller_address_field'));
    final testAction = find.text('Test connection');
    final feedback = find.byType(ControllerTestFeedback);
    for (final page in [
      SetupWizardPage(detectionService: service),
      SettingsPage(detectionService: service),
      DeviceEditorPage(detectionService: service),
    ]) {
      await pumpPage(page);
      final isSetup = page is SetupWizardPage;
      if (isSetup) await _goToConnection(tester);
      if (page is SettingsPage) {
        await tester
            .tap(find.byKey(const ValueKey('settings_controller_expand')));
        await tester.pumpAndSettle();
      }
      if (page is! SettingsPage) {
        await tester.enterText(address, 'router.local');
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
      }

      await tester.ensureVisible(testAction);
      await tester.pumpAndSettle();
      final button = tester.widget<OutlinedButton>(
          find.ancestor(of: testAction, matching: find.byType(OutlinedButton)));
      expect(button.style!.backgroundColor!.resolve({}), Colors.transparent);
      expect(button.style!.side!.resolve({})!.color, AppTheme.lightPrimary);
      expect(button.style!.splashFactory, isA<AppRippleFactory>());
      await tester.tap(testAction);
      await tester.pumpAndSettle();
      final card = page is DeviceEditorPage
          ? find.byType(ControllerFormActions)
          : find.byKey(ValueKey(
              isSetup ? 'setup_connection_card' : 'settings_connection_card'));
      if (!isSetup) {
        expect(tester.getCenter(testAction).dy,
            closeTo(tester.getCenter(find.text('Save')).dy, 1));
      }
      expect(find.descendant(of: card, matching: feedback), findsOneWidget);
      expect(find.text('Connection successful').hitTestable(), findsOneWidget);
      expect(tester.getRect(feedback).top,
          greaterThan(tester.getRect(testAction).bottom));
      await tester.enterText(address, 'other-router.local');
      await tester.pump();
      expect(feedback, findsNothing);
    }
  });

  testWidgets('keyboard reveals setup inputs without lifting navigation',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    await AppLocaleController.instance.load();
    tester.view.physicalSize = const Size(390, 800);
    tester.view.devicePixelRatio = 1;
    tester.view.viewPadding = const FakeViewPadding(bottom: 34);
    tester.view.padding = const FakeViewPadding(bottom: 34);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    addTearDown(tester.view.resetViewPadding);
    addTearDown(tester.view.resetPadding);
    await tester.pumpWidget(AppLocaleScope(
      controller: AppLocaleController.instance,
      child: MaterialApp(
        theme: AppTheme.light(),
        builder: (_, child) => KeyboardFocusReveal(child: child!),
        home: const SetupWizardPage(),
      ),
    ));
    await _goToConnection(tester);
    final backBefore = tester.getRect(find.text('Back'));
    final nextBefore = tester.getRect(find.text('Finish setup'));
    final field = find.byKey(const ValueKey('ssh_secret_field'));
    await tester.ensureVisible(field);
    await tester.tap(field);
    await tester.enterText(field, 'test-only');
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    tester.view.padding = FakeViewPadding.zero;
    await tester.pumpAndSettle(const Duration(milliseconds: 250));
    expect(tester.getRect(find.text('Back')), backBefore);
    expect(tester.getRect(find.text('Finish setup')), nextBefore);
    expect(tester.getBottomLeft(field).dy, lessThanOrEqualTo(480));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('setup rejects invalid SSH ports before saving', (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    await AppLocaleController.instance.load();
    await tester.pumpWidget(AppLocaleScope(
      controller: AppLocaleController.instance,
      child:
          MaterialApp(theme: AppTheme.light(), home: const SetupWizardPage()),
    ));
    await _goToConnection(tester);
    await tester.enterText(
        find.byKey(const ValueKey('controller_address_field')),
        'router.local:9090');
    final port = find.byKey(const ValueKey('ssh_port_field'));
    await tester.ensureVisible(port);
    await tester.enterText(port, '65536');
    await tester.tap(find.text('Finish setup'));
    await tester.pumpAndSettle();
    expect(find.text('SSH port must be an integer between 1 and 65535'),
        findsOneWidget);
    expect(await ConnectionSettingsStore.instance.loadDevices(), isEmpty);
    expect(find.text('Connection settings'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('English setup preferences scroll without scaling the page',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      OptionalSettingsVisibility.preferenceKey: true,
    });
    await AppLocaleController.instance.setLanguage(AppLanguage.english);
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(() async {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      await AppLocaleController.instance.setLanguage(AppLanguage.english);
    });

    await tester.pumpWidget(
      AppLocaleScope(
        controller: AppLocaleController.instance,
        child: MaterialApp(
          theme: AppTheme.light(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(1.2),
            ),
            child: child!,
          ),
          home: const SetupWizardPage(),
        ),
      ),
    );

    await _acceptAndStartSetup(tester);

    expect(find.text('Preferences'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('setup_preferences_scroll')),
      findsOneWidget,
    );
    expect(
      find.ancestor(
        of: find.text('Preferences'),
        matching: find.byType(FittedBox),
      ),
      findsNothing,
    );
    expect(find.byType(ThemeModeSelector), findsOneWidget);
    expect(
      find.byKey(const ValueKey('theme_mode_system_switch')),
      findsOneWidget,
    );
    expect(find.text('Connections page display'), findsNothing);
    expect(find.text('Import app configuration'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('setup theme previews are flat, 16:9 and share the card width',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    await AppLocaleController.instance.load();
    tester.view.physicalSize = const Size(320, 690);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(AppLocaleScope(
      controller: AppLocaleController.instance,
      child:
          MaterialApp(theme: AppTheme.light(), home: const SetupWizardPage()),
    ));
    await _acceptAndStartSetup(tester);

    final light = find.byKey(const ValueKey('theme_mode_light'));
    final dark = find.byKey(const ValueKey('theme_mode_dark'));
    final selector = find.byType(ThemeModeSelector);
    Semantics semanticsFor(Finder option) => tester.widget<Semantics>(
          find.descendant(of: option, matching: find.byType(Semantics)).first,
        );

    for (final width in [320.0, 570.0]) {
      tester.view.physicalSize = Size(width, 690);
      await tester.pumpAndSettle();
      final lightBounds = tester.getRect(light);
      final darkBounds = tester.getRect(dark);
      final selectorBounds = tester.getRect(selector);
      expect(lightBounds.width, closeTo(darkBounds.width, .001));
      expect(lightBounds.left, closeTo(selectorBounds.left, .001));
      expect(darkBounds.right, closeTo(selectorBounds.right, .001));
      expect(lightBounds.top, darkBounds.top);

      for (final option in [light, dark]) {
        final preview = find.descendant(
          of: option,
          matching: find.byType(SetupThemePreview),
        );
        final size = tester.getSize(preview);
        expect(size.width / size.height, closeTo(16 / 9, .001));
        expect(
          find.descendant(of: option, matching: find.byType(ImageFiltered)),
          findsNothing,
        );
        expect(semanticsFor(option).properties.enabled, isTrue);
      }
    }
    await tester.tap(dark);
    await tester.pumpAndSettle();
    expect(semanticsFor(dark).properties.selected, isTrue);
    expect(
      tester.widget<ThemeModeSelector>(selector).mode,
      ThemeMode.dark,
    );
  });

  testWidgets('More opens the full appearance page and returns to preferences',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    await AppLocaleController.instance.load();
    final previousMode = ProxlyApp.activeThemeMode;
    addTearDown(() => ProxlyApp.activeThemeMode = previousMode);
    await tester.pumpWidget(const ProxlyApp(
      showSetupWizard: true,
      initialThemeMode: ThemeMode.light,
    ));
    await _acceptAndStartSetup(tester);

    expect(find.text(tr('跟随系统')), findsOneWidget);
    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    expect(find.byType(AppearancePage), findsOneWidget);
    expect(find.text(tr('跟随系统')), findsOneWidget);
    await tester.tap(find.text(tr('深色')));
    await tester.pumpAndSettle();
    expect(ProxlyApp.activeThemeMode, ThemeMode.dark);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Preferences'), findsOneWidget);
    expect(
        tester.widget<ThemeModeSelector>(find.byType(ThemeModeSelector)).mode,
        ThemeMode.dark);
    expect((await SharedPreferences.getInstance()).getString('theme_mode'),
        isNull);
  });

  testWidgets('short screens keep setup typography at its intended size',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await AppLocaleController.instance.setLanguage(AppLanguage.english);
    tester.view.physicalSize = const Size(360, 520);
    tester.view.devicePixelRatio = 1;
    addTearDown(() async {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      await AppLocaleController.instance.setLanguage(AppLanguage.english);
    });

    await tester.pumpWidget(
      AppLocaleScope(
        controller: AppLocaleController.instance,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const SetupWizardPage(),
        ),
      ),
    );

    expect(find.byKey(const ValueKey('setup_welcome_scroll')), findsOneWidget);
    final logo = find.byType(Image);
    final shortLogo = tester.getSize(logo);
    expect(find.text('Get started').hitTestable(), findsOneWidget);
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    expect(tester.getSize(logo).width, greaterThan(shortLogo.width));
    final welcomeScroll = find.byKey(const ValueKey('setup_welcome_scroll'));
    final topGap = tester.getRect(logo).top - tester.getRect(welcomeScroll).top;
    expect(topGap, inInclusiveRange(12, 36));
    expect(find.text('Get started').hitTestable(), findsOneWidget);
    tester.view.physicalSize = const Size(360, 520);
    await tester.pumpAndSettle();
    expect(
      find.ancestor(
        of: find.text('Welcome to Proxly'),
        matching: find.byType(FittedBox),
      ),
      findsNothing,
    );

    await _acceptAndStartSetup(tester);
    expect(
      find.byKey(const ValueKey('setup_preferences_scroll')),
      findsOneWidget,
    );
    expect(
      find.ancestor(
        of: find.text('Preferences'),
        matching: find.byType(FittedBox),
      ),
      findsNothing,
    );
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('setup_config_scroll')), findsOneWidget);
    expect(
      find.ancestor(
        of: find.text('Connection settings'),
        matching: find.byType(FittedBox),
      ),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });
}

class _Detection extends RouterDetectionService {
  _Detection(this.result);
  final Future<RouterDetectionResult> Function() result;
  String? lastHost, lastPassword, lastSshDeviceId;
  int? lastPort;
  @override
  Future<RouterDetectionResult> detect(
      {required String host,
      required String token,
      required String sshPassword,
      required int sshPort,
      String? sshDeviceId}) {
    lastHost = host;
    lastSshDeviceId = sshDeviceId;
    lastPassword = sshPassword;
    lastPort = sshPort;
    return result();
  }
}

class _BackupFilePicker extends FilePicker {
  _BackupFilePicker(this.bytes);

  final Uint8List bytes;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 30,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async =>
      FilePickerResult([
        PlatformFile(
          name: 'Proxly-Configuration.json',
          size: bytes.length,
          readStream: Stream.value(bytes),
        ),
      ]);
}
