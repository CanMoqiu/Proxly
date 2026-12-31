import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:proxly/features/storage_management/cache_cleanup_row.dart';
import 'package:proxly/l10n/app_locale.dart';
import 'package:proxly/services/startup_cache_maintenance.dart';
import 'package:proxly/widgets/app_buttons.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('one cache row displays the estimate before the clear button',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'zh_CN'});
    PackageInfo.setMockInitialValues(
      appName: 'Proxly',
      packageName: 'top.canmoqiu.proxly',
      version: '26.13.1',
      buildNumber: '42',
      buildSignature: '',
    );
    await AppLocaleController.instance.load();
    final pending = Completer<void>();
    var clearedPanel = false;
    var clearedIpaStaging = false;
    var reads = 0;
    final maintenance = StartupCacheMaintenance(
      cleanupPanelData: () async {},
      cleanupDemo: () async {},
      cleanupTransfers: () async {},
      clearHttpCache: () => pending.future,
      cleanupPanel: () async {
        clearedPanel = true;
      },
      cleanupIpaStaging: () async {
        clearedIpaStaging = true;
      },
    );

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: CacheCleanupRow(
          maintenance: maintenance,
          readUsage: () async => ++reads == 1 ? 2048 : 0,
        ),
      ),
    ));
    await tester.pumpAndSettle();

    final clear = find.widgetWithText(AppActionButton, '清理');
    expect(
        tester.widget<AppActionButton>(clear).variant, AppButtonVariant.text);
    final size = find.text('约 2.0KB');
    expect(tester.getRect(find.text('清理缓存')).right,
        lessThan(tester.getRect(size).left));
    expect(tester.getRect(size).right, lessThan(tester.getRect(clear).left));

    final row = tester.getRect(find.byType(CacheCleanupRow));
    expect(row.height, greaterThanOrEqualTo(64));
    expect(row.right - tester.getRect(clear).right, 16);
    expect(tester.getSize(clear).width, greaterThanOrEqualTo(80));
    await tester.tap(clear);
    await tester.pump();
    expect(tester.widget<AppActionButton>(clear).loading, isTrue);
    pending.complete();
    await tester.pumpAndSettle();
    expect(clearedPanel, isTrue);
    expect(clearedIpaStaging, isTrue);
    expect(reads, 2);
    expect(find.text('约 0B'), findsOneWidget);
    await maintenance.cleanFiles();
    await tester.pumpAndSettle();
    expect(reads, 3);
    await tester.pumpWidget(const SizedBox.shrink());
    await maintenance.cleanFiles();
    expect(reads, 3);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
