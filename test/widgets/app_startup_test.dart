import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:proxly/pages/setup_wizard_page.dart';
import 'package:proxly/services/app_secure_storage.dart';
import 'package:proxly/services/startup_cache_maintenance.dart';
import 'package:proxly/widgets/app_startup.dart';
import 'package:proxly/l10n/app_locale.dart';

void main() {
  testWidgets(
      'Android keeps the splash visible until the window finishes entering',
      (tester) async {
    const channel = MethodChannel('proxly/app');
    final messenger = tester.binding.defaultBinaryMessenger;
    final windowEntered = Completer<void>();
    var requests = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'waitForWindowEnter');
      requests++;
      await windowEntered.future;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await tester.pumpWidget(AppStartup(
      initialize: () async => true,
      cacheMaintenance: StartupCacheMaintenance(
        cleanupApk: () async {},
        cleanupPanel: () async {},
      ),
    ));
    await tester.pump(const Duration(milliseconds: 500));
    expect(requests, 1);
    expect(find.text('Proxly'), findsOneWidget);
    expect(find.byType(SetupWizardPage), findsNothing);

    windowEntered.complete();
    await tester.pump();
    expect(find.byType(SetupWizardPage), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('startup and first page use the saved theme on a dark system',
      (tester) async {
    final dispatcher = tester.binding.platformDispatcher;
    dispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(dispatcher.clearPlatformBrightnessTestValue);
    final startup = Completer<bool>();
    await tester.pumpWidget(AppStartup(
      themeMode: ThemeMode.light,
      initialize: () => startup.future,
      cacheMaintenance: StartupCacheMaintenance(
        cleanupApk: () async {},
        cleanupPanel: () async {},
      ),
    ));
    expect(Theme.of(tester.element(find.text('Proxly'))).brightness,
        Brightness.light);

    startup.complete(true);
    await tester.pump();
    expect(Theme.of(tester.element(find.byType(SetupWizardPage))).brightness,
        Brightness.light);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('the first page renders while file cleanup is still pending',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final pending = Completer<void>();
    var started = false;
    final maintenance = StartupCacheMaintenance(cleanupPanel: () {
      started = true;
      return pending.future;
    });
    await tester.pumpWidget(AppStartup(
      initialize: () async => true,
      cacheMaintenance: maintenance,
    ));
    await tester.pump();
    expect(find.byType(SetupWizardPage), findsOneWidget);
    expect(started, isTrue);
    expect(pending.isCompleted, isFalse);
    pending.complete();
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('startup retains a usable retry screen when Keychain is locked',
      (tester) async {
    var attempts = 0;
    final retry = Completer<bool>();
    await tester.pumpWidget(AppStartup(initialize: () async {
      attempts++;
      if (attempts == 1) throw const SecureStorageUnavailableException();
      return retry.future;
    }));
    await tester.pump();
    expect(find.text(tr('凭据暂时不可用，请解锁设备后重试。已保存的配置未被删除。')), findsOneWidget);
    await tester.tap(find.byType(FilledButton));
    await tester.pump();
    expect(attempts, 2);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    retry.complete(true);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
