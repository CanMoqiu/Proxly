import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:proxly/l10n/app_locale.dart';
import 'package:proxly/theme/app_theme.dart';
import 'package:proxly/pages/developer_options_page.dart';
import 'package:proxly/services/openclash_restart_coordinator.dart';
import 'package:proxly/services/optional_settings_visibility.dart';
import 'package:proxly/services/web_panel_service.dart';
import 'package:proxly/services/web_panel_update_session.dart';
import 'package:proxly/widgets/adaptive_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  tearDown(() {
    final session = WebPanelUpdateSession.instance;
    session.availableInfo = null;
    session.phase = WebPanelUpdatePhase.idle;
    session.progress = 0;
    session.message = null;
    session.notifyListeners();
  });

  testWidgets('language precedes panel updates and the old pickers are absent',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'app_language': 'zh_CN',
      'webpanel_last_builtin_version': 'v3.5.1',
      OptionalSettingsVisibility.preferenceKey: true,
    });
    await AppLocaleController.instance.load();

    await tester.pumpWidget(
      AppLocaleScope(
        controller: AppLocaleController.instance,
        child: const MaterialApp(home: DeveloperOptionsPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('高级选项'), findsOneWidget);
    expect(find.text('开发者选项'), findsNothing);
    expect(find.byType(AppLanguagePicker), findsOneWidget);
    expect(find.text('导入应用配置'), findsOneWidget);
    expect(find.text('导出应用配置'), findsOneWidget);
    for (final (title, icon) in [
      ('导入应用配置', 'configuration_import_icon'),
      ('导出应用配置', 'configuration_export_icon'),
    ]) {
      final tile = find.ancestor(
        of: find.text(title),
        matching: find.byType(ListTile),
      );
      expect(tester.getSize(tile).height, 64);
      expect(
        find.descendant(of: tile, matching: find.byKey(ValueKey(icon))),
        findsOneWidget,
      );
    }
    Material cardFor(String title) => tester.widget<Material>(find
        .ancestor(
          of: find.text(title),
          matching: find.byWidgetPredicate((widget) =>
              widget is Material && widget.shape is RoundedRectangleBorder),
        )
        .first);
    expect(cardFor('导入应用配置'), same(cardFor('导出应用配置')));
    expect(cardFor('导入应用配置'), isNot(same(cardFor('应用语言'))));

    for (final (title, row) in [
      ('通用设置', '应用语言'),
      ('面板设置', '代理与连接面板'),
      ('运行设置', '重启前清空代理日志'),
      ('配置管理', '导入应用配置'),
    ]) {
      final heading = find.text(title);
      expect(heading, findsOneWidget);
      expect(tester.getBottomLeft(heading).dy,
          lessThan(tester.getTopLeft(find.byWidget(cardFor(row))).dy));
    }
    expect(cardFor('代理与连接面板'), same(cardFor('Zashboard 面板更新')));
    expect(cardFor('应用语言'), isNot(same(cardFor('代理与连接面板'))));
    final consoleY = tester.getTopLeft(find.text('显示控制台按钮')).dy;
    final languageY = tester.getTopLeft(find.text('应用语言')).dy;
    final panelUpdateY = tester.getTopLeft(find.text('Zashboard 面板更新')).dy;

    expect(consoleY, lessThan(languageY));
    final logTile = find.widgetWithText(ListTile, '重启前清空代理日志');
    final logSwitch =
        find.descendant(of: logTile, matching: find.byType(Switch));
    final logY = tester.getTopLeft(logTile).dy;
    expect(logY, greaterThan(consoleY));
    expect(logY, lessThan(tester.getTopLeft(find.text('SSH 设备信任')).dy));
    expect(tester.widget<Switch>(logSwitch).value, isTrue);
    await tester.ensureVisible(logSwitch);
    await tester.pumpAndSettle();
    await tester.tap(logSwitch);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(logSwitch).value, isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(OptionalSettingsVisibility.read(prefs), isTrue);
    expect(OpenClashRestartCoordinator.readManualLogCleanup(prefs), isFalse);
    expect(languageY, lessThan(panelUpdateY));
    expect(find.text('连接 Tab 内容'), findsNothing);
    expect(find.text('代理软件'), findsNothing);
  });

  testWidgets('phone language picker aligns beside its title', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({'app_language': 'zh_CN'});
    await AppLocaleController.instance.load();
    await tester.pumpWidget(AppLocaleScope(
      controller: AppLocaleController.instance,
      child: const MaterialApp(home: DeveloperOptionsPage()),
    ));
    await tester.pumpAndSettle();

    final title = tester.getRect(find.text('应用语言'));
    final picker = tester.getRect(find.byType(AppLanguagePicker));
    expect(title.right, lessThan(picker.left));
    expect(title.center.dy, closeTo(picker.center.dy, 0.01));
    expect(find.text('语言切换会立即应用，并同步内置 Zashboard 面板。'), findsNothing);
    final languageRow = find.ancestor(
        of: find.byType(AppLanguagePicker),
        matching: find.byType(AppSettingPickerRow));
    expect(picker.right, closeTo(tester.getRect(languageRow).right, 0.01));
    final selection = find.descendant(
        of: find.byType(AppLanguagePicker),
        matching: find.byType(AppSelectionPicker));
    expect(selection, findsOneWidget);
    final capsule = find.descendant(
      of: selection,
      matching: find.byWidgetPredicate((widget) =>
          widget is Container &&
          widget.decoration is BoxDecoration &&
          (widget.decoration as BoxDecoration).border != null),
    );
    expect(tester.getSize(capsule).height, closeTo(36, 0.01));
    final ink = find.descendant(of: selection, matching: find.byType(InkWell));
    expect(tester.getRect(ink), tester.getRect(capsule));
    await tester.tapAt(tester.getTopLeft(selection) + const Offset(20, 2));
    await tester.pumpAndSettle();
    expect(find.text('English'), findsOneWidget);
    await tester.tap(find.text('应用语言'));
    await tester.pumpAndSettle();
    expect(tester.getSize(selection).height, greaterThanOrEqualTo(48));
    final label = find.descendant(
      of: selection,
      matching: find.text('简体中文'),
    );
    final chevron = find.descendant(
      of: selection,
      matching: find.byIcon(Icons.unfold_more_rounded),
    );
    expect(tester.getCenter(label).dy,
        closeTo(tester.getCenter(chevron).dy - 1, 0.01));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the panel select keeps its width when switching to Zashboard',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'zh_CN'});
    await AppLocaleController.instance.load();
    await tester.pumpWidget(AppLocaleScope(
      controller: AppLocaleController.instance,
      child: const MaterialApp(home: DeveloperOptionsPage()),
    ));
    await tester.pumpAndSettle();
    final select = find.byTooltip('代理与连接面板');
    await tester.ensureVisible(select);
    final bounds = tester.getRect(select);
    await tester.tap(select);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, 'Zashboard'));
    await tester.pumpAndSettle();
    expect(tester.getRect(select), bounds);
    expect(
        (await SharedPreferences.getInstance()).getBool('use_zashboard_tabs'),
        isTrue);
  });

  testWidgets('iOS export waits for the save picker result', (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'zh_CN'});
    await AppLocaleController.instance.load();
    const channel = MethodChannel('proxly/file_export');
    final messenger = tester.binding.defaultBinaryMessenger;
    final responses = <Completer<bool>>[];
    messenger.setMockMethodCallHandler(channel, (call) {
      expect(call.method, 'saveFile');
      final arguments = call.arguments as Map;
      expect(arguments['name'], 'Proxly-Configuration.json');
      expect(arguments['bytes'], isNotEmpty);
      final response = Completer<bool>();
      responses.add(response);
      return response.future;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(AppLocaleScope(
      controller: AppLocaleController.instance,
      child: const MaterialApp(home: DeveloperOptionsPage()),
    ));
    await tester.pumpAndSettle();
    final export = find.text('导出应用配置');
    final success = find.text('应用配置已导出');
    await tester.ensureVisible(export);
    await tester.tap(export);
    await tester.pump();
    expect(responses, hasLength(1));
    expect(success, findsNothing);

    responses[0].complete(false);
    await tester.pumpAndSettle();
    expect(success, findsNothing);
    await tester.tap(export);
    await tester.pump();
    expect(responses, hasLength(2));
    expect(success, findsNothing);

    responses[1].complete(true);
    await tester.pumpAndSettle();
    expect(success, findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('only the two trailing switches toggle their preferences',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'app_language': 'zh_CN',
      'webpanel_last_builtin_version': 'v3.5.1',
      OptionalSettingsVisibility.preferenceKey: true,
    });
    await AppLocaleController.instance.load();

    await tester.pumpWidget(
      AppLocaleScope(
        controller: AppLocaleController.instance,
        child: const MaterialApp(home: DeveloperOptionsPage()),
      ),
    );
    await tester.pumpAndSettle();

    final prefs = await SharedPreferences.getInstance();
    for (final (title, preference) in [
      ('显示主题悬浮球', 'show_floating_ball'),
      ('显示控制台按钮', 'show_console_button'),
    ]) {
      final label = find.text(title);
      final row = find.ancestor(of: label, matching: find.byType(ListTile));
      final control = find.descendant(of: row, matching: find.byType(Switch));
      expect(tester.widget<ListTile>(row).onTap, isNull);
      expect(tester.widget<Switch>(control).value, isFalse);

      await tester.tap(label);
      await tester.pumpAndSettle();
      expect(prefs.getBool(preference), isNull);
      expect(tester.widget<Switch>(control).value, isFalse);

      await tester.tap(control);
      await tester.pumpAndSettle();
      expect(prefs.getBool(preference), isTrue);
      expect(tester.widget<Switch>(control).value, isTrue);
    }
  });

  testWidgets('detected Zashboard update survives page recreation',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'app_language': 'zh_CN',
      'webpanel_last_builtin_version': 'v3.15.0',
    });
    await AppLocaleController.instance.load();
    final session = WebPanelUpdateSession.instance;
    session.availableInfo = const WebPanelVersionInfo(
      tag: 'v3.16.0',
      downloadUrl:
          'https://github.com/Zephyruso/zashboard/releases/download/v3.16.0/dist.zip',
      sha256:
          '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
    );
    session.phase = WebPanelUpdatePhase.available;
    session.message = '发现新版本 v3.16.0';

    Future<void> pumpPage(ThemeData theme) async {
      await tester.pumpWidget(
        AppLocaleScope(
          controller: AppLocaleController.instance,
          child: MaterialApp(theme: theme, home: const DeveloperOptionsPage()),
        ),
      );
      await tester.pumpAndSettle();
      final icon = tester.widget<SvgPicture>(find.byWidgetPredicate((widget) =>
          widget is SvgPicture &&
          widget.bytesLoader is SvgAssetLoader &&
          (widget.bytesLoader as SvgAssetLoader).assetName ==
              'assets/icons/panel-update.svg'));
      expect(
          icon.colorFilter,
          ColorFilter.mode(
              theme.colorScheme.normalAction.onFill, BlendMode.srcIn));
    }

    await pumpPage(AppTheme.light());
    expect(find.text('更新'), findsOneWidget);
    expect(find.text('发现新版本 v3.16.0'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await pumpPage(AppTheme.dark());
    expect(find.text('更新'), findsOneWidget);
  });
}
