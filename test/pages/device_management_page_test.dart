import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:proxly/features/demo/demo_loader.dart';
import 'package:proxly/pages/setup_wizard_page.dart';
import 'package:proxly/l10n/app_locale.dart';
import 'package:proxly/pages/device_management_page.dart';
import 'package:proxly/pages/settings_page.dart';
import 'package:proxly/services/connection_settings_store.dart';
import 'package:proxly/services/controller_connection_state.dart';
import 'package:proxly/theme/app_theme.dart';
import 'package:proxly/widgets/app_popup.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
      'sole demo explains the setup return and cancellation keeps the device',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'app_language': 'en',
      'connection_profiles_v1': jsonEncode({
        'activeId': DemoLoader.id,
        'devices': [
          {
            'id': DemoLoader.id,
            'name': 'Demo',
            'host': '127.0.0.1',
            'sshPort': 22,
            'credentials': '',
            'routerTool': 'openClash',
            'core': 'mihomo'
          }
        ]
      }),
    });
    await AppLocaleController.instance.load();
    final store = ConnectionSettingsStore.instance;
    await store.initializeProfiles();
    await tester.pumpWidget(AppLocaleScope(
        controller: AppLocaleController.instance,
        child: MaterialApp(
            theme: AppTheme.light(),
            home: const Scaffold(body: DeviceManagementSheet()))));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListTile), const Offset(-150, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete').hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('Delete and return to setup'), findsOneWidget);
    expect(find.textContaining('keeps your preferences'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(store.isDemo, isTrue);
    expect(find.text('Add device'), findsOneWidget);

    const paths = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final directory = await tester
        .runAsync(() => Directory('build').createTemp('demo-uninstall-'));
    final file = File('${directory!.path}/openclash.proxlydemo');
    messenger.setMockMethodCallHandler(paths, (_) async => directory.path);
    addTearDown(() async {
      messenger.setMockMethodCallHandler(paths, null);
      await directory.delete(recursive: true);
    });
    await tester.runAsync(() => file.writeAsString('test package'));
    await tester.drag(find.byType(ListTile), const Offset(-150, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete').hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete and return to setup'));
    await tester.pumpAndSettle();
    for (var i = 0;
        i < 50 && find.byType(SetupWizardPage).evaluate().isEmpty;
        i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pumpAndSettle();
    }
    expect(find.byType(SetupWizardPage), findsOneWidget);
    expect(store.activeDevice, isNull);
    expect(file.existsSync(), isFalse);
    expect((await SharedPreferences.getInstance()).getString('app_language'),
        'en');
  });

  testWidgets('controller picker switches directly and confirms only deletions',
      (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    const secureStorage = MethodChannel(
      'plugins.it_nomads.com/flutter_secure_storage',
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final secrets = {'clash_token': 'original-token'};
    messenger.setMockMethodCallHandler(secureStorage, (call) async {
      final args = call.arguments as Map;
      final key = args['key'] as String;
      return switch (call.method) {
        'read' => secrets[key],
        'write' => secrets[key] = args['value'] as String,
        'delete' => secrets.remove(key),
        _ => null,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(secureStorage, null));
    SharedPreferences.setMockInitialValues({
      'app_language': 'en',
      'clash_host': 'router.local:9090',
    });
    final store = ConnectionSettingsStore.instance;
    await AppLocaleController.instance.load();
    await store.initializeProfiles();
    final first = store.activeDevice!;
    Future<void> pumpTheme(ThemeData theme) => tester.pumpWidget(
          AppLocaleScope(
            controller: AppLocaleController.instance,
            child: MaterialApp(
              theme: theme,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: const TextScaler.linear(1.35)),
                child: child!,
              ),
              home: const SettingsPage(),
            ),
          ),
        );
    await pumpTheme(AppTheme.dark());
    await tester.pumpAndSettle();
    final card = find.byKey(const ValueKey('settings_connection_card'));
    expect(card, findsOneWidget);
    final rules = find.text('Rules');
    final logs = find.text('Controller logs');
    expect(rules, findsOneWidget);
    expect(logs, findsOneWidget);
    expect(tester.getCenter(rules).dy, lessThan(tester.getCenter(logs).dy));
    expect(find.descendant(of: card, matching: find.text('Controller logs')),
        findsNothing);
    expect(
      find.descendant(of: card, matching: find.byType(TextField)),
      findsNothing,
    );
    final switchButton = find.byKey(const ValueKey('settings_switch_device'));
    final switchMaterial =
        find.descendant(of: switchButton, matching: find.byType(TextButton));
    final switchControl = tester.widget<TextButton>(switchMaterial);
    expect(switchControl.style!.splashFactory, isA<AppRippleFactory>());
    expect(switchControl.style!.overlayColor!.resolve({WidgetState.pressed}),
        Colors.transparent);
    expect(find.descendant(of: switchButton, matching: find.byType(Icon)),
        findsNothing);
    final picker = find.byType(DeviceManagementSheet);

    Finder row(String id) => find.byKey(ValueKey('device-row-$id'));
    Finder tile(String id) =>
        find.descendant(of: row(id), matching: find.byType(ListTile));

    Future<void> openPicker() async {
      await tester.tap(switchButton);
      await tester.pumpAndSettle();
      expect(picker, findsOneWidget);
      expect(find.text('Select controller'), findsOneWidget);
      expect(
        find.descendant(of: switchButton, matching: find.text('Switch')),
        findsOneWidget,
      );
      expect(tester.widget<TextButton>(switchMaterial).onPressed, isNull);
      expect(
        find.descendant(of: picker, matching: find.text('Add device')),
        findsOneWidget,
      );
    }

    await openPicker();
    expect(tester.widget<ListTile>(tile(first.id)).selected, isTrue);
    expect(
      find.descendant(
          of: row(first.id), matching: find.byIcon(Icons.check_rounded)),
      findsOneWidget,
    );
    await tester.tap(tile(first.id));
    await tester.pumpAndSettle();
    expect(picker, findsNothing);
    expect(find.byType(AppDialog), findsNothing);
    expect(store.activeDevice?.id, first.id);

    await openPicker();
    expect(tester.getCenter(find.text('Demo')).dx,
        lessThan(tester.getCenter(find.text('Add device')).dx));
    await tester.tap(find.text('Demo'));
    await tester.pumpAndSettle();
    expect(find.text('OpenClash · 12.15 KiB'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(store.activeDevice?.id, first.id);
    await tester.tap(find.text('Add device'));
    await tester.pumpAndSettle();
    final editor = find.byType(DeviceEditorPage);
    expect(
        ModalRoute.of(tester.element(editor)), isA<MaterialPageRoute<bool>>());
    expect(find.widgetWithIcon(IconButton, Icons.arrow_back), findsOneWidget);
    Finder field(String key) =>
        find.descendant(of: editor, matching: find.byKey(ValueKey(key)));
    final address = field('controller_address_field');
    final port = field('controller_port_field');
    final sshPort = field('ssh_port_field');
    String value(Finder field) =>
        tester.widget<TextField>(field).controller!.text;
    expect(value(address), isEmpty);
    expect(value(port), isEmpty);
    expect(value(sshPort), isEmpty);
    await tester.tap(address);
    await tester.pump();
    expect(value(address), isEmpty);
    await tester.tap(port);
    await tester.pumpAndSettle();
    expect(value(address), '192.168.1.1');
    expect(value(port), isEmpty);
    await tester.enterText(address, 'router.local:9095');
    await tester.enterText(port, '');
    expect(value(port), isEmpty);
    await tester.enterText(field('controller_name_field'), 'Office');
    await tester.pumpAndSettle();
    expect(value(address), 'router.local:9095');
    expect(value(port), '9095');
    final secret = field('controller_secret_field');
    await tester.ensureVisible(secret);
    await tester.enterText(secret, 'office-token');
    await tester.ensureVisible(sshPort);
    await tester.tap(sshPort);
    await tester.pumpAndSettle();
    expect(value(sshPort), isEmpty);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    expect(value(sshPort), '22');
    await tester.enterText(sshPort, '2222');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save').hitTestable());
    await tester.pumpAndSettle();
    expect(store.activeDevice?.id, first.id);
    expect(find.text('Office'), findsOneWidget);
    expect(tester.widget<ListTile>(tile(first.id)).selected, isTrue);

    final firstRow = row(first.id);
    await tester.drag(firstRow, const Offset(-180, 0));
    await tester.pumpAndSettle();
    expect(find.text('Delete').hitTestable(), findsNothing);
    expect(find.text('Rename').hitTestable(), findsNothing);
    expect(find.text('Edit').hitTestable(), findsNothing);

    final pending = Completer<void>();
    final action = store.runRemoteOperation(() => pending.future);
    final office = find.descendant(of: picker, matching: find.text('Office'));
    final list = find.descendant(of: picker, matching: find.byType(Scrollable));

    Future<void> showOffice() async {
      await tester.scrollUntilVisible(office, 56, scrollable: list);
      await tester.pumpAndSettle();
    }

    try {
      await tester.pump();
      expect(
        find.text('You can switch devices when the remote operation finishes.'),
        findsOneWidget,
      );
      await showOffice();
      await tester.tap(office);
      await tester.pump();
      expect(store.activeDevice?.id, first.id);
      expect(find.byType(AppDialog), findsNothing);
    } finally {
      pending.complete();
      await action;
    }
    await tester.pumpAndSettle();

    await showOffice();
    final officeTile =
        find.ancestor(of: office, matching: find.byType(ListTile));
    for (final theme in [AppTheme.light(), AppTheme.dark()]) {
      await pumpTheme(theme);
      await tester.pumpAndSettle();
      final context = tester.element(officeTile);
      expect(Theme.of(context).brightness, theme.brightness);
      final background = theme.bottomSheetTheme.modalBackgroundColor;
      expect(
          context.findAncestorWidgetOfExactType<Material>()!.color, background);
      final sheet =
          find.ancestor(of: picker, matching: find.byType(BottomSheet));
      expect(
          tester.widget<BottomSheet>(sheet).backgroundColor ??
              Theme.of(tester.element(sheet))
                  .bottomSheetTheme
                  .modalBackgroundColor,
          background);
    }
    final tapPoint = tester.getCenter(officeTile);
    await tester.drag(officeTile, const Offset(-140, 0));
    await tester.pumpAndSettle();
    expect(find.text('Delete').hitTestable(), findsOneWidget);
    await tester.tapAt(tapPoint);
    await tester.pumpAndSettle();
    expect(picker, findsNothing);
    expect(find.byType(AppDialog), findsNothing);
    final current = store.activeDevice!;
    expect(current.name, 'Office');
    expect(current.host, 'router.local:9095');
    expect(current.sshPort, 2222);
    expect(find.text('Switched to Office'), findsNothing);
    final expand = find.byKey(const ValueKey('settings_controller_expand'));
    final collapsedHeight = tester.getSize(card).height;
    await tester.tap(expand);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 140));
    final animatedHeight = tester.getSize(card).height;
    await tester.pumpAndSettle();
    expect(animatedHeight, greaterThan(collapsedHeight));
    expect(tester.getSize(card).height, greaterThan(animatedHeight));
    expect(find.text('Controller logs'), findsOneWidget);
    final controllerName = find.descendant(
      of: card,
      matching: find.byKey(const ValueKey('controller_name_field')),
    );
    expect(tester.widget<TextField>(controllerName).controller?.text, 'Office');
    await tester.tap(expand);
    await tester.pumpAndSettle();
    expect(controllerName, findsNothing);
    expect(find.descendant(of: card, matching: find.text('Office')),
        findsOneWidget);
    final summary = find.byKey(const ValueKey('settings_controller_summary'));
    expect(tester.widget<Text>(summary).data, startsWith('router.local · '));
    final connection = ControllerConnectionState.instance;
    connection.reportOffline(connection.observe());
    await tester.pump();
    expect(
      find.descendant(of: card, matching: find.byTooltip('Device offline')),
      findsNothing,
    );
    await tester.tap(expand);
    await tester.pumpAndSettle();
    expect(find.descendant(of: card, matching: find.text('Device offline')),
        findsOneWidget);
    await tester.tap(expand);
    await tester.pumpAndSettle();

    await openPicker();
    expect(tester.widget<ListTile>(tile(current.id)).selected, isTrue);
    await tester.drag(firstRow, const Offset(-240, 0));
    await tester.pumpAndSettle();
    expect(find.byType(AppDialog), findsNothing);
    expect(await store.loadDevices(), hasLength(2));
    await tester.tap(find.text('Delete').hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('Delete device'), findsOneWidget);
    expect(find.text('Rename').hitTestable(), findsNothing);
    expect(find.text('Edit').hitTestable(), findsNothing);
    await tester.tap(find.text('Cancel').hitTestable());
    await tester.pumpAndSettle();
    expect(await store.loadDevices(), hasLength(2));
    await tester.drag(firstRow, const Offset(-240, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete').hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete').hitTestable());
    await tester.pumpAndSettle();
    expect(await store.loadDevices(), hasLength(1));
    expect(store.activeDevice?.id, current.id);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  },
      variant:
          TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));
}
