import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart' show CupertinoSwitch;
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:proxly/l10n/app_locale.dart';
import 'package:proxly/pages/about_page.dart';
import 'package:proxly/pages/developer_options_page.dart';
import 'package:proxly/services/optional_settings_visibility.dart';
import 'package:proxly/services/update_service.dart';
import 'package:proxly/theme/app_theme.dart';
import 'package:proxly/widgets/app_popup.dart';
import 'package:proxly/widgets/update_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('support link requires confirmation and cancel does not launch',
      (tester) async {
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    var launches = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (_) async {
      launches++;
      return true;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));
    await _pumpAboutPage(tester, 'zh_CN');
    expect(find.textContaining('在 Android 和 iOS 上管理多台软路由'), findsNothing);
    await tester.ensureVisible(find.text('使用指南'));
    expect(find.text('查看首次设置、面板使用和备份恢复指南'), findsOneWidget);
    expect(find.text('查看各版本的改动与安装包'), findsOneWidget);
    expect(find.text('查看已知问题或提交反馈'), findsOneWidget);
    expect(find.text('浏览代码与贡献指南'), findsOneWidget);
    expect(find.textContaining('github.com/'), findsNothing);
    await tester.tap(find.text('使用指南'));
    await tester.pumpAndSettle();
    expect(find.text('打开外部链接'), findsOneWidget);
    expect(
        find.descendant(
            of: find.byType(Dialog), matching: find.text('查看首次设置、面板使用和备份恢复指南')),
        findsOneWidget);
    expect(launches, 0);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(launches, 0);
    await tester.tap(find.text('使用指南'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('继续'));
    await tester.pumpAndSettle();
    expect(launches, 1);
  });
  setUp(() {
    PackageInfo.setMockInitialValues(
      appName: 'Proxly',
      packageName: 'top.canmoqiu.proxly',
      version: '26.3.9',
      buildNumber: '29',
      buildSignature: '',
      installerStore: null,
    );
  });

  tearDown(() {
    UpdateService.instance.availableUpdate.value = null;
  });

  for (final (language, suffix, heading, titles) in [
    ('zh_CN', 'zh', '协议与声明', ['使用须知', '免责声明', '隐私政策']),
    (
      'en',
      'en',
      'Legal documents',
      ['Terms of Use', 'Disclaimer', 'Privacy Policy']
    ),
  ]) {
    testWidgets(
        'About groups and opens all bundled legal documents in $language',
        (tester) async {
      await _pumpAboutPage(tester, language);
      expect(find.text(heading), findsOneWidget);
      final card = find.byKey(const ValueKey('about_legal_documents'));
      expect(card, findsOneWidget);
      final surface = find
          .descendant(
              of: card,
              matching: find.byWidgetPredicate((widget) =>
                  widget is Material && widget.shape is RoundedRectangleBorder))
          .first;
      expect(tester.getBottomLeft(find.text(heading)).dy,
          lessThan(tester.getTopLeft(surface).dy));
      for (final (index, asset) in ['terms', 'disclaimer', 'privacy'].indexed) {
        final title = find.text(titles[index]);
        final link = find.descendant(of: card, matching: title);
        await tester.ensureVisible(link);

        final expectedBody = await tester.runAsync(() async {
          await tester.tap(link);
          await tester.pump();
          return rootBundle.loadString('assets/onboarding/$asset.$suffix.md');
        });
        await tester.pumpAndSettle();

        expect(find.descendant(of: find.byType(AppBar), matching: title),
            findsOneWidget);
        expect(
            tester.widget<Markdown>(find.byType(Markdown)).data, expectedBody);
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(card, findsOneWidget);
      }
    });
  }

  testWidgets('iOS keeps update controls and a dedicated installation guide',
      (tester) async {
    UpdateService.instance.availableUpdate.value = const UpdateInfo(
      tag: 'v26.6',
      apkUrl: 'https://example.invalid/app.apk',
    );
    await _pumpAboutPage(tester, 'zh_CN');
    expect(find.text('前往 GitHub 发布页下载 IPA，自签后手动安装。'), findsNothing);
    await tester.ensureVisible(find.text('iOS 安装与更新'));
    expect(find.text('iOS 安装与更新'), findsOneWidget);
    expect(find.text('了解 IPA 下载、安装与续签'), findsOneWidget);
    expect(find.text('下载 IPA、自签安装和覆盖更新说明'), findsNothing);
    expect(find.text('请附版本信息、复现步骤和已脱敏的截图'), findsNothing);
    expect(find.text('CanMoqiu/proxly'), findsNothing);
    expect(tester.widget<Text>(find.text('关于')).style!.fontSize, 17);
    expect(find.text('检查更新'), findsNothing);
    expect(find.text('更新'), findsOneWidget);
    expect(find.byKey(const ValueKey('about_automatic_update_switch')),
        findsOneWidget);
    expect(find.byType(CupertinoSwitch), findsNothing);
    expect(find.textContaining('26.3.9'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('Chinese about page shows MIT original followed by translation',
      (tester) async {
    await _pumpAboutPage(tester, 'zh_CN');
    final license = find.byKey(const ValueKey('about_mit_license'));
    final theme = Theme.of(tester.element(license));
    expect(theme.highlightColor, Colors.transparent);
    expect(theme.splashColor, isNot(Colors.transparent));
    expect(theme.splashFactory, isA<AppRippleFactory>());
    expect(find.textContaining('Permission is hereby granted'), findsNothing);
    await tester.tap(find.text('MIT License'));
    await tester.pumpAndSettle();

    expect(find.text('MIT License'), findsOneWidget);
    expect(find.text('中文译文'), findsOneWidget);
    expect(find.textContaining('Permission is hereby granted'), findsOneWidget);
    expect(find.textContaining('任何获得本软件及相关文档文件'), findsOneWidget);
    expect(find.textContaining('英文原文具有法律效力'), findsNothing);
    expect(
      tester.getTopLeft(find.textContaining('Permission is hereby granted')).dy,
      lessThan(tester.getTopLeft(find.textContaining('任何获得本软件及相关文档文件')).dy),
    );
    await tester.tap(find.text('MIT License'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Permission is hereby granted'), findsNothing);
  });

  testWidgets('English about page shows only the official MIT text',
      (tester) async {
    await _pumpAboutPage(tester, 'en');
    await tester.tap(find.byKey(const ValueKey('about_mit_license')));
    await tester.pumpAndSettle();
    expect(find.text('MIT License'), findsOneWidget);
    expect(find.textContaining('Permission is hereby granted'), findsOneWidget);
    expect(find.text('中文译文'), findsNothing);
    expect(find.textContaining('任何获得本软件及相关文档文件'), findsNothing);
    expect(find.textContaining('英文原文具有法律效力'), findsNothing);
  });

  testWidgets('a skipped update can be reopened by a manual check',
      (tester) async {
    const update = UpdateInfo(
      tag: 'v26.4',
      apkUrl:
          'https://github.com/CanMoqiu/proxly/releases/download/v26.4/app.apk',
    );
    UpdateService.instance.availableUpdate.value = update;

    await _pumpAboutPage(tester, 'zh_CN');
    expect(find.text('更新'), findsOneWidget);
    expect(find.text('检查更新'), findsNothing);
    final updateButton = find.byKey(const ValueKey('about_update_button'));
    final availableSize = tester.getSize(updateButton);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await _pumpAboutPage(tester, 'zh_CN');
    expect(find.text('更新'), findsOneWidget);
    unawaited(AppPopup.dialog<void>(
      context: tester.element(find.byType(AboutPage)),
      builder: (_) => const UpdateDialog(info: update, autoTriggered: true),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('跳过此版本'));
    await tester.pumpAndSettle();
    expect(find.text('更新'), findsNothing);
    expect(find.text('检查更新'), findsOneWidget);
    expect(tester.getSize(updateButton), availableSize);

    await http.runWithClient(() async {
      await tester.tap(find.text('检查更新'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('更新'));
      await tester.pumpAndSettle();
      expect(find.text('发现新版本 26.4'), findsOneWidget);
      expect(find.text('立即更新'), findsOneWidget);
    },
        () => MockClient((_) async => http.Response(
              '[{"tag_name":"v26.4.0","assets":[{"name":"app.apk",'
              '"digest":"sha256:${'a' * 64}","browser_download_url":"https://github.com/CanMoqiu/Proxly/releases/download/v26.4.0/app.apk"}]}]',
              200,
            )));
  });

  testWidgets('selecting a channel persists it and checks it immediately',
      (tester) async {
    PackageInfo.setMockInitialValues(
        appName: 'Proxly',
        packageName: 'top.canmoqiu.proxly',
        version: '26.3.9',
        buildNumber: '29',
        buildSignature: '');
    var count = 0;
    await http.runWithClient(() async {
      await _pumpAboutPage(tester, 'zh_CN');
      expect(find.text('正式版'), findsOneWidget);
      expect(find.byIcon(Icons.alt_route_rounded), findsNothing);
      for (final label in ['自动检查更新', '更新版本']) {
        final text = tester.element(find.text(label));
        expect(DefaultTextStyle.of(text).style.fontSize, 13);
        expect(DefaultTextStyle.of(text).style.fontWeight, FontWeight.w500);
      }
      await tester.tap(find.byKey(const ValueKey('about_update_channel')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('测试版'));
      await tester.pumpAndSettle();
      expect(await UpdateService.instance.channel(), UpdateChannel.beta);
      expect(find.text('无更新'), findsOneWidget);
      expect(count, 1);
      await tester.pump(const Duration(seconds: 4));
    },
        () => MockClient((_) async {
              count++;
              return http.Response('[]', 200);
            }));
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('manual update checks keep compact dimensions in every state',
      (tester) async {
    final failed = Completer<http.Response>();
    var requests = 0;
    await http.runWithClient(() async {
      await _pumpAboutPage(tester, 'zh_CN');
      final button = find.text('检查更新');
      final feedback = find.byKey(const ValueKey('app_feedback_banner'));
      final updateButton = find.byKey(const ValueKey('about_update_button'));
      final surface = find.descendant(
        of: updateButton,
        matching: find.byType(Material),
      );
      final buttonSize = tester.getSize(updateButton);
      final surfaceSize = tester.getSize(surface);
      void expectStableSize() {
        expect(tester.getSize(updateButton), buttonSize);
        expect(tester.getSize(surface), surfaceSize);
      }

      expect(button, findsOneWidget);
      expect(buttonSize.width, lessThan(144));
      expect(buttonSize.height, 48);
      expect(surfaceSize.height, 36);
      await tester.tap(button);
      await tester.pump();
      expect(find.text('检查中…'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expectStableSize();
      failed.complete(http.Response('', 500));
      await tester.pumpAndSettle();
      final retry = find.text('检查失败，重试');
      expect(retry, findsOneWidget);
      expectStableSize();
      expect(
          find.descendant(
              of: feedback, matching: find.textContaining('GitHub API 请求失败')),
          findsOneWidget);

      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(find.text('无更新'), findsOneWidget);
      expectStableSize();
      expect(requests, 2);
      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();
      expect(button, findsOneWidget);
      expectStableSize();
    },
        () => MockClient((_) async {
              requests++;
              if (requests == 1) return failed.future;
              return http.Response('[{"tag_name":"v26.3.9"}]', 200);
            }));
  });

  testWidgets(
      'test version shows three parts without a build counter or copy action',
      (tester) async {
    await _pumpAboutPage(tester, 'en');
    expect(find.text('Version iOS 26.3.9'), findsOneWidget);
    expect(find.textContaining('+29'), findsNothing);
    expect(find.byIcon(Icons.copy_rounded), findsNothing);
    expect(find.text('Report an issue'), findsOneWidget);
    expect(find.text('iOS installation and updates'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('formal version hides the zero test part and build counter',
      (tester) async {
    PackageInfo.setMockInitialValues(
        appName: 'Proxly',
        packageName: 'top.canmoqiu.proxly',
        version: '27.3.0',
        buildNumber: '99',
        buildSignature: '');
    await _pumpAboutPage(tester, 'en');
    expect(find.text('Version iOS 27.3'), findsOneWidget);
    expect(find.text('iOS · Release'), findsNothing);
    expect(find.text('Release'), findsOneWidget);
    expect(find.textContaining('+99'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('disabled update checks never render as initially enabled',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'app_language': 'en',
      'automatic_update_check_enabled': false,
    });
    await AppLocaleController.instance.load();
    tester.view.physicalSize = const Size(500, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      AppLocaleScope(
        controller: AppLocaleController.instance,
        child: MaterialApp(theme: AppTheme.light(), home: const AboutPage()),
      ),
    );
    expect(
      find.byKey(const ValueKey('about_automatic_update_loading')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('about_automatic_update_switch')),
      findsNothing,
    );

    await tester.pumpAndSettle();
    final toggle = tester.widget<Switch>(
      find.byKey(const ValueKey('about_automatic_update_switch')),
    );
    expect(toggle.value, isFalse);
  });

  testWidgets(
      'developer settings stay visible with the five-tap gesture disabled',
      (tester) async {
    await _pumpAboutPage(tester, 'zh_CN');
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('show_floating_ball', true);
    expect(OptionalSettingsVisibility.read(prefs), isFalse);
    final icon = find.byKey(const ValueKey('about_app_icon'));
    final navigator = Navigator.of(tester.element(icon));
    final banner = find.byKey(const ValueKey('app_feedback_banner'));

    Future<void> tapIcon(int times) async {
      for (var i = 0; i < times; i++) {
        await tester.tap(icon);
        await tester.pump();
      }
      await tester.pumpAndSettle();
    }

    Future<void> checkOptionalRows() async {
      navigator.push(MaterialPageRoute<void>(
        builder: (_) => const DeveloperOptionsPage(),
      ));
      await tester.pumpAndSettle();
      expect(find.text('显示主题悬浮球'), findsOneWidget);
      expect(find.text('连接 Tab 内容'), findsNothing);
      expect(find.text('Zashboard 面板更新'), findsOneWidget);
      expect(find.text('显示控制台按钮'), findsOneWidget);
      navigator.pop();
      await tester.pumpAndSettle();
    }

    await checkOptionalRows();
    await tapIcon(10);
    expect(banner, findsNothing);
    await prefs.reload();
    expect(OptionalSettingsVisibility.read(prefs), isFalse);
    expect(prefs.getBool('show_floating_ball'), isTrue);
    await checkOptionalRows();
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  });

  testWidgets('changing update checks succeeds without a feedback banner',
      (tester) async {
    await _pumpAboutPage(tester, 'zh_CN');

    await tester.tap(
      find.byKey(const ValueKey('about_automatic_update_switch')),
    );
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<Switch>(
            find.byKey(const ValueKey('about_automatic_update_switch')),
          )
          .value,
      isFalse,
    );
    expect(
      find.byKey(const ValueKey('app_feedback_banner')),
      findsNothing,
    );
    expect(find.text('更新检测已关闭'), findsNothing);
  });
}

Future<void> _pumpAboutPage(WidgetTester tester, String language) async {
  SharedPreferences.setMockInitialValues({
    'app_language': language,
    'automatic_update_check_enabled': true,
  });
  await AppLocaleController.instance.load();
  tester.view.physicalSize = const Size(500, 2000);
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  await tester.pumpWidget(
    AppLocaleScope(
      controller: AppLocaleController.instance,
      child: MaterialApp(theme: AppTheme.light(), home: const AboutPage()),
    ),
  );
  await tester.pumpAndSettle();
}
