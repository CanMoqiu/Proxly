import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:proxly/features/appearance/appearance_page.dart';
import 'package:proxly/l10n/app_locale.dart';
import 'package:proxly/pages/about_page.dart';
import 'package:proxly/pages/developer_options_page.dart';
import 'package:proxly/pages/settings_page.dart';
import 'package:proxly/services/connection_settings_store.dart';
import 'package:proxly/services/router_tool.dart';
import 'package:proxly/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
      'returning from a settings subpage keeps dismissed fields unfocused',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    const channel =
        MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await AppLocaleController.instance.load();
    await tester.pumpWidget(AppLocaleScope(
      controller: AppLocaleController.instance,
      child: const MaterialApp(home: SettingsPage()),
    ));
    await tester.pumpAndSettle();

    await _expandController(tester);
    final address = find.byKey(const ValueKey('controller_address_field'));
    final focus = tester
        .widget<EditableText>(
          find.descendant(of: address, matching: find.byType(EditableText)),
        )
        .focusNode;
    for (final (label, page) in [
      ('Theme', AppearancePage),
      ('Advanced options', DeveloperOptionsPage),
      ('About Proxly', AboutPage),
    ]) {
      await tester.ensureVisible(address);
      await tester.tap(address);
      await tester.pumpAndSettle();
      expect(focus.hasFocus, isTrue);

      final card = find.byKey(const ValueKey('settings_connection_card'));
      await tester.ensureVisible(card);
      await tester.tapAt(tester.getTopLeft(card) + const Offset(8, 8));
      await tester.pumpAndSettle();
      expect(focus.hasFocus, isFalse);

      final link = find.text(label);
      await tester.ensureVisible(link);
      await tester.tap(link);
      await tester.pumpAndSettle();
      expect(find.byType(page), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(focus.hasFocus, isFalse, reason: 'Returned from $label');
      expect(tester.testTextInput.isVisible, isFalse);
    }
  });

  testWidgets(
      'saving PassWall keeps shared controller fields hidden by its form',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    final secrets = <String, String>{};
    const channel =
        MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map;
      final key = args['key'] as String;
      return switch (call.method) {
        'write' => secrets[key] = args['value'] as String,
        'read' => secrets[key],
        'delete' => secrets.remove(key),
        _ => null,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final store = ConnectionSettingsStore.instance;
    await store.saveController(
      deviceName: 'Router',
      host: 'router.local:9191',
      token: 'controller-secret',
      sshPassword: 'ssh-secret',
      sshPort: 2222,
      routerTool: RouterTool.passWall,
    );
    await AppLocaleController.instance.load();
    await tester.pumpWidget(AppLocaleScope(
      controller: AppLocaleController.instance,
      child: const MaterialApp(home: SettingsPage()),
    ));
    await tester.pumpAndSettle();
    await _expandController(tester);
    expect(find.byKey(const ValueKey('controller_port_field')), findsNothing);
    expect(find.byKey(const ValueKey('controller_secret_field')), findsNothing);
    await tester.enterText(
        find.byKey(const ValueKey('controller_address_field')),
        'new-router.local');
    final save = find.widgetWithText(FilledButton, 'Save');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();

    final settings = await store.load();
    expect(settings.host, 'new-router.local:9191');
    expect(settings.token, 'controller-secret');
    expect(settings.sshPassword, 'ssh-secret');
    expect(settings.sshPort, 2222);
    await tester.pumpWidget(const SizedBox.shrink());
    await store.clearConnectionData();
  });

  testWidgets('settings starts filled and supplies defaults only on blur',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    final stored = <String, String>{};
    const channel =
        MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      final key = (call.arguments as Map?)?['key'] as String?;
      if (call.method == 'write') {
        stored[key!] = (call.arguments as Map)['value'] as String;
      }
      if (call.method == 'read') return stored[key];
      if (call.method == 'delete') stored.remove(key);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final store = ConnectionSettingsStore.instance;
    await store.saveController(
      deviceName: 'Saved controller',
      host: 'router.local:9095',
      token: 'secret',
      sshPassword: '',
      routerTool: RouterTool.generic,
    );
    await store.load();
    await AppLocaleController.instance.load();
    await tester.pumpWidget(AppLocaleScope(
      controller: AppLocaleController.instance,
      child: const MaterialApp(home: SettingsPage()),
    ));
    await _expandController(tester);
    final address = find.byKey(const ValueKey('controller_address_field'));
    final port = find.byKey(const ValueKey('controller_port_field'));
    final secret = find.byKey(const ValueKey('controller_secret_field'));
    String value(Finder finder) =>
        tester.widget<TextField>(finder).controller!.text;
    expect(value(address), 'router.local');
    expect(value(port), '9095');

    await tester.enterText(address, '');
    expect(value(address), isEmpty);
    await tester.tap(port);
    await tester.pumpAndSettle();
    expect(value(address), '192.168.1.1');
    await tester.enterText(port, '');
    expect(value(port), isEmpty);
    await tester.ensureVisible(secret);
    await tester.tap(secret);
    await tester.pumpAndSettle();
    expect(value(port), '9090');
    expect((await store.load()).host, 'router.local:9095');

    await tester.pumpWidget(const SizedBox.shrink());
    await store.clearConnectionData();
  });

  testWidgets(
      'background identity recognition preserves an unsaved controller address',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'app_language': 'en',
      'clash_host': 'router.local:9090',
      'router_tool': 'generic'
    });
    const channel =
        MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => null);
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));
    await AppLocaleController.instance.load();
    await tester.pumpWidget(AppLocaleScope(
        controller: AppLocaleController.instance,
        child: const MaterialApp(home: SettingsPage())));
    await tester.pumpAndSettle();
    await _expandController(tester);
    expect(find.byType(DropdownButtonFormField<RouterTool>), findsNothing);
    expect(find.text('Identify proxy software and core'), findsNothing);
    final host = find.byKey(const ValueKey('controller_address_field'));
    await tester.enterText(host, 'unsaved-router.local');
    final store = ConnectionSettingsStore.instance;
    await store.applyRouterDetection(
        expectedHost: 'router.local:9090',
        expectedRevision: store.revision,
        tool: RouterTool.nikki,
        core: ProxyCore.mihomo);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(host).controller!.text,
        'unsaved-router.local');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('settings load custom SSH port and reject an invalid save',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'app_language': 'en',
      'clash_host': 'router.local:9090',
      'ssh_port': 2222,
    });
    const channel =
        MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    var writes = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      if (call.method == 'write') writes++;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));
    await AppLocaleController.instance.load();
    await tester.pumpWidget(AppLocaleScope(
      controller: AppLocaleController.instance,
      child: const MaterialApp(home: SettingsPage()),
    ));
    await tester.pumpAndSettle();
    await _expandController(tester);
    final port = find.byKey(const ValueKey('ssh_port_field'));
    expect(tester.widget<TextField>(port).controller!.text, '2222');
    await tester.ensureVisible(port);
    await tester.enterText(port, '0');
    expect(
        find.widgetWithText(OutlinedButton, 'Test connection'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Save'), findsOneWidget);
    tester.testTextInput.hide();
    await tester.ensureVisible(find.text('Save'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('SSH port must be an integer between 1 and 65535'),
        findsOneWidget);
    expect(writes, 0);
    final warning = AppPalette.of(tester.element(port)).warning;
    final decoration = tester.widget<TextField>(port).decoration!;
    expect(decoration.enabledBorder?.borderSide.color, warning);
    expect(decoration.focusedBorder?.borderSide.color, warning);
    expect((await SharedPreferences.getInstance()).getInt('ssh_port'), 2222);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'floating controller labels fit large text and leave port validation intact',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'app_language': 'en',
      'clash_host': 'router.local:9095',
    });
    const channel =
        MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => null);
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await AppLocaleController.instance.load();
    await tester.pumpWidget(AppLocaleScope(
      controller: AppLocaleController.instance,
      child: MaterialApp(
        theme: ThemeData.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.6)),
          child: child!,
        ),
        home: const SettingsPage(),
      ),
    ));
    await tester.pumpAndSettle();

    final name = find.byKey(const ValueKey('controller_name_field'));
    final backend = find.byKey(const ValueKey('controller_backend_picker'));
    await _expandController(tester);
    final address = find.byKey(const ValueKey('controller_address_field'));
    final port = find.byKey(const ValueKey('controller_port_field'));
    expect(tester.getTopLeft(name).dy, lessThan(tester.getTopLeft(backend).dy));
    expect(
        tester.getTopLeft(backend).dy, lessThan(tester.getTopLeft(address).dy));
    final addressLabel =
        find.descendant(of: address, matching: find.text('Controller address'));
    final addressValue =
        find.descendant(of: address, matching: find.byType(EditableText));
    expect(tester.getTopLeft(addressLabel).dy,
        lessThan(tester.getTopLeft(addressValue).dy));
    final addressInput = tester.widget<TextField>(address);
    expect(addressInput.controller!.text, 'router.local');
    expect(addressInput.textAlign, TextAlign.start);
    expect(tester.getTopLeft(addressLabel).dx,
        closeTo(tester.getTopLeft(addressValue).dx, .1));
    expect(addressInput.decoration!.border, isA<OutlineInputBorder>());
    expect(find.descendant(of: address, matching: find.text('192.168.1.1')),
        findsNothing);
    expect(tester.widget<TextField>(port).controller!.text, '9095');

    await tester.ensureVisible(port);
    await tester.enterText(port, '65536');
    final save = find.text('Save');
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('Controller port must be an integer between 1 and 65535'),
        findsOneWidget);
    expect((await SharedPreferences.getInstance()).getString('clash_host'),
        'router.local:9095');
  });

  testWidgets('connection settings appear before appearance settings',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    await AppLocaleController.instance.load();

    await tester.pumpWidget(
      AppLocaleScope(
        controller: AppLocaleController.instance,
        child: const MaterialApp(home: SettingsPage()),
      ),
    );
    await tester.pump();

    final connectionCard =
        find.byKey(const ValueKey('settings_connection_card'));
    final themeCard = find.byKey(const ValueKey('settings_theme_card'));
    expect(connectionCard, findsOneWidget);
    expect(themeCard, findsOneWidget);
    expect(
      tester.getTopLeft(connectionCard).dy,
      lessThan(tester.getTopLeft(themeCard).dy),
    );
  });

  testWidgets(
      'settings scroll padding stays compact on short safe-area screens',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    await AppLocaleController.instance.load();
    tester.view.physicalSize = const Size(360, 520);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      AppLocaleScope(
        controller: AppLocaleController.instance,
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              viewPadding: const EdgeInsets.only(bottom: 18),
            ),
            child: child!,
          ),
          home: const SettingsPage(),
        ),
      ),
    );
    await tester.pump();

    final scrollView = tester.widget<SingleChildScrollView>(
      find.byType(SingleChildScrollView),
    );
    expect(scrollView.padding, const EdgeInsets.fromLTRB(16, 24, 16, 42));
    expect((scrollView.padding! as EdgeInsets).bottom, lessThan(80));
  });
}

Future<void> _expandController(WidgetTester tester) async {
  final field = find.byKey(const ValueKey('controller_address_field'));
  expect(field, findsNothing);
  await tester.tap(find.byKey(const ValueKey('settings_controller_expand')));
  await tester.pumpAndSettle();
}
