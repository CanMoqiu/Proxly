import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:proxly/l10n/app_locale.dart';
import 'package:proxly/widgets/adaptive_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('dashboard and file management labels are translated',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    await AppLocaleController.instance.load();
    for (final text in [
      '运行状态',
      '当前配置',
      '正在检查当前配置...',
      '运行操作',
      '快捷设置',
      '自定义首页',
      '完成',
      '长按卡片拖动排序',
      '可添加功能',
      '无法确认当前配置；若修改了运行配置，请稍后手动重启 OpenClash',
      '恢复默认',
      '编辑配置',
      '文件管理',
      '安装 SFTP 组件',
      '重新检测',
      '路由器缺少 SFTP 组件，无法读写 YAML 文件。',
      '从内核导入',
      '从本地导入 JS 文件',
      '支持 Zashboard 导出的 JSON 配置（.json / .js）',
      '删除配置',
      '删除配置文件？',
      '删除',
      '此操作无法撤销。',
      '未保存的修改也会丢弃。',
      '只能删除配置目录中的普通 YAML 文件',
      '只能重命名配置目录中的普通 YAML 文件',
      '无法确认当前运行配置，请刷新连接后重试重命名',
      '不能重命名当前运行的订阅配置，请先切换到其他配置',
      '关闭连接失败，请检查网络和 Token 后重试',
      '应用结果未确认，请检查 OpenClash 状态后重试',
      '无法确认当前运行配置，请刷新连接后重试删除',
      '不能删除当前运行配置，请先切换到其他配置',
      '已删除 config.yaml',
      '导出当前内容',
      '选择要编辑的文件，不改变当前运行配置。',
      '保存对配置的修改？',
      '放弃后将无法恢复未保存的修改。',
      '保存并退出',
      '保存并切换',
      '已保存',
      '缺少 SFTP 组件',
      '更新版本',
      '自动检查更新',
      '测试版',
      '覆盖已有配置？',
      '卡片已隐藏，点击下方自定义首页以恢复。',
    ]) {
      expect(tr(text), isNot(matches(RegExp(r'[\u4e00-\u9fff]'))),
          reason: text);
    }
  });

  group('system language resolution', () {
    test('maps every Chinese locale to simplified Chinese', () {
      for (final locale in const [
        Locale('zh', 'CN'),
        Locale('zh', 'HK'),
        Locale('zh', 'TW'),
        Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
      ]) {
        expect(
          AppLocaleController.resolveSystemLanguage([locale]),
          AppLanguage.simplifiedChinese,
        );
      }
    });

    test('uses English for English and unsupported locales', () {
      for (final locales in <List<Locale>?>[
        const [Locale('en')],
        const [Locale('ja', 'JP')],
        const [Locale('fr')],
        null,
      ]) {
        expect(
          AppLocaleController.resolveSystemLanguage(locales),
          AppLanguage.english,
        );
      }
    });
  });

  testWidgets('migrates old Traditional Chinese values to simplified Chinese',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'zh_TW'});

    await AppLocaleController.instance.load();

    final prefs = await SharedPreferences.getInstance();
    expect(
      AppLocaleController.instance.language,
      AppLanguage.simplifiedChinese,
    );
    expect(prefs.getString('app_language'), 'zh_CN');
  });

  testWidgets('language picker exposes only simplified Chinese and English',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'zh_CN'});
    await AppLocaleController.instance.load();

    await tester.pumpWidget(
      AppLocaleScope(
        controller: AppLocaleController.instance,
        child: const MaterialApp(
          home: Scaffold(body: Center(child: AppLanguagePicker())),
        ),
      ),
    );
    expect(find.byType(AppLanguagePicker), findsOneWidget);
    expect(find.byIcon(Icons.language_rounded), findsOneWidget);
    expect(find.byType(AppPickerChevron), findsOneWidget);

    final closedContainer = tester.widget<Container>(
      find
          .descendant(
            of: find.byType(AppLanguagePicker),
            matching: find.byType(Container),
          )
          .first,
    );
    final decoration = closedContainer.decoration as BoxDecoration;
    expect(decoration.border, isA<Border>());
    expect(decoration.borderRadius, BorderRadius.circular(12));

    await tester.tap(find.byType(AppPickerChevron));
    await tester.pumpAndSettle();

    expect(find.byType(ListTile), findsNWidgets(2));
    expect(find.text('简体中文'), findsAtLeastNWidgets(1));
    expect(find.text('English'), findsOneWidget);
    expect(find.textContaining('繁體中文'), findsNothing);
    expect(find.text('日本語'), findsNothing);

    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();

    expect(AppLocaleController.instance.language, AppLanguage.english);
  });

  testWidgets('compact language picker keeps bottom sheet trigger layout tight',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    await AppLocaleController.instance.load();
    tester.view.physicalSize = const Size(240, 360);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      AppLocaleScope(
        controller: AppLocaleController.instance,
        child: const MaterialApp(
          home: Scaffold(
            body: Center(child: AppLanguagePicker(compact: true)),
          ),
        ),
      ),
    );

    expect(find.byType(AppLanguagePicker), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('new Clash controls have complete English translations',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    await AppLocaleController.instance.load();

    expect(tr('Clash 控制中心'), 'Clash Control Center');
    expect(tr('显示控制台按钮'), 'Show Console button');
    expect(tr('清理 DNS 缓存'), 'Clear DNS cache');
    expect(tr('关闭连接'), 'Close connections');
    expect(tr('稍后'), 'Later');
    expect(
      tr('配置已保存，是否立即重启 OpenClash 使修改生效？'),
      'The configuration was saved. Restart OpenClash now to apply the changes?',
    );
    expect(tr('更新检测'), 'Update checks');
    expect(tr('剩余'), 'Remaining');
    expect(tr('总量'), 'Total');
    expect(tr('检测版本'), 'Check version');
    expect(tr('确认 SSH 设备身份'), 'Verify SSH device identity');
    expect(
      tr('配置已导入，但有 2 个页面未能立即刷新'),
      'Settings imported, but 2 pages could not refresh immediately',
    );
  });

  testWidgets('dynamic English translations preserve parameters',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    await AppLocaleController.instance.load();

    expect(tr('连接成功 · Clash v1.0'), 'Connected · Clash v1.0');
    expect(
      tr('已切换到 config.yaml，OpenClash 正在重启'),
      'Switched to config.yaml; OpenClash is restarting',
    );
  });
}
