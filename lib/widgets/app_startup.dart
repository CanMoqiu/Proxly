import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/app_locale.dart';
import '../main.dart';
import '../services/app_platform.dart';
import '../services/app_secure_storage.dart';
import '../services/clash_service.dart';
import '../services/connection_settings_store.dart';
import '../services/startup_cache_maintenance.dart';
import '../theme/app_theme.dart';

/// Keep a retryable UI alive if iOS temporarily denies access to the Keychain.
class AppStartup extends StatefulWidget {
  const AppStartup({
    super.key,
    this.initialize,
    this.cacheMaintenance,
    this.themeMode = ThemeMode.system,
    this.showFloatingBall = false,
  });

  final Future<bool> Function()? initialize;
  final StartupCacheMaintenance? cacheMaintenance;
  final ThemeMode themeMode;
  final bool showFloatingBall;

  @override
  State<AppStartup> createState() => _AppStartupState();
}

class _AppStartupState extends State<AppStartup> {
  late Future<bool> _startup = (widget.initialize ?? _initialize)();
  late bool _windowEntered;
  bool _cleanupScheduled = false;

  @override
  void initState() {
    super.initState();
    _windowEntered = !AppPlatform.isAndroid;
    if (!_windowEntered) unawaited(_waitForWindowEnter());
  }

  Future<void> _waitForWindowEnter() async {
    try {
      await const MethodChannel('proxly/app')
          .invokeMethod<void>('waitForWindowEnter');
    } on MissingPluginException {
      // An embedding without the launch bridge can show its ready UI directly.
    } on PlatformException {
      // A failed native handoff must not block entry to the app.
    }
    if (mounted) setState(() => _windowEntered = true);
  }

  Future<bool> _initialize() async {
    await AppLocaleController.instance.load();
    final store = ConnectionSettingsStore.instance;
    await store.initializeProfiles();
    await ClashService.instance.loadConfig();
    return store.activeDevice == null;
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<bool>(
        future: _startup,
        builder: (context, snapshot) {
          if (snapshot.hasData && _windowEntered) {
            if (!_cleanupScheduled) {
              _cleanupScheduled = true;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted) return;
                final maintenance =
                    widget.cacheMaintenance ?? StartupCacheMaintenance.instance;
                unawaited(maintenance.cleanFiles());
              });
            }
            return ProxlyApp(
              showSetupWizard: snapshot.data!,
              initialThemeMode: widget.themeMode,
              initialFloatingBall: widget.showFloatingBall,
            );
          }
          return MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.light(),
            darkTheme: AppTheme.dark(),
            themeMode: widget.themeMode,
            home: Scaffold(
              body: SafeArea(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: _windowEntered &&
                            snapshot.connectionState == ConnectionState.done &&
                            snapshot.hasError
                        ? Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                tr(snapshot.error
                                        is SecureStorageUnavailableException
                                    ? '凭据暂时不可用，请解锁设备后重试。已保存的配置未被删除。'
                                    : '启动失败，请重试。已保存的配置未被删除。'),
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 16),
                              FilledButton(
                                onPressed: () => setState(() {
                                  _startup =
                                      (widget.initialize ?? _initialize)();
                                }),
                                child: Text(tr('重试')),
                              ),
                            ],
                          )
                        : const _StartupMark(),
                  ),
                ),
              ),
            ),
          );
        },
      );
}

class _StartupMark extends StatelessWidget {
  const _StartupMark();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mark = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(22),
          child: Image.asset('assets/app_icon.png',
              width: 96,
              height: 96,
              cacheWidth: 288,
              excludeFromSemantics: true),
        ),
        const SizedBox(height: 16),
        Text('Proxly',
            style: theme.textTheme.headlineSmall
                ?.copyWith(fontWeight: FontWeight.w600)),
        const SizedBox(height: 16),
        const SizedBox.square(
          dimension: 18,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      ],
    );
    if (MediaQuery.disableAnimationsOf(context)) return mark;
    return TweenAnimationBuilder<double>(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      tween: Tween(begin: .94, end: 1),
      child: mark,
      builder: (_, scale, child) => Transform.scale(scale: scale, child: child),
    );
  }
}
