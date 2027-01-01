import '../features/app_configuration/app_configuration_actions.dart';
import '../features/app_configuration/app_configuration.dart';
import '../main.dart';
import '../theme/app_theme.dart';
import '../widgets/app_buttons.dart';
import '../widgets/app_feedback.dart';
import '../services/connection_panel_preferences.dart';
import 'proxy_page.dart';
import 'connections_page.dart';
import '../services/controller_connection_state.dart';
import '../services/web_panel_service.dart';
import '../theme/appearance.dart';
import '../widgets/tab_transition.dart';
import '../widgets/app_popup.dart';
import 'dart:async';

import '../l10n/app_locale.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../app_route_observer.dart';
import 'home_page.dart';
import '../features/panels/native_proxies.dart';
import 'settings_page.dart';
import '../features/panels/native_connections.dart';
import '../services/update_service.dart';
import '../services/app_platform.dart';
import '../services/startup_cache_maintenance.dart';
import '../services/connection_settings_store.dart';
import '../services/clash_data_hub.dart';
import '../services/router_detection_session.dart';
import '../services/router_tool.dart';
import '../services/web_panel_resume_state.dart';
import '../widgets/app_bottom_navigation_bar.dart';
import '../widgets/update_dialog.dart';

class MainShell extends StatefulWidget {
  const MainShell(
      {super.key,
      this.detectionSession,
      this.backgroundClock,
      this.readSetupBackup});
  final Future<AppConfiguration?> Function(ConnectionSettings)? readSetupBackup;
  final RouterDetectionSession? detectionSession;
  final DateTime Function()? backgroundClock;

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell>
    with RouteAware, WidgetsBindingObserver {
  final _settingsKey = GlobalKey<SettingsPageState>();
  bool _checkingLeave = false;
  int _currentIndex = 0;
  final Set<int> _visitedTabs = {0};
  bool _web = false;
  bool get _webEnabled => _web && _tool.supportsWebPanels;
  int _tabRevision = 0;
  Timer? _warmupTimer;
  bool _proxySettled = false;
  bool _routeVisible = true;
  bool _showConsoleButton = false;
  Timer? _updateCheckTimer;
  UpdateInfo? _pendingUpdate;
  bool _initialUpdateCheckPending = false;
  late final _resumeState = WebPanelResumeState(now: widget.backgroundClock);
  int _deviceViewEpoch = 0;
  RouterTool _tool =
      ConnectionSettingsStore.instance.activeDevice?.routerTool ??
          RouterTool.generic;
  RouterDetectionSession get _detection =>
      widget.detectionSession ?? RouterDetectionSession.instance;

  // Only the first shell after setup may discover a router backup.
  int? _setupGeneration;
  bool _backupStarted = false;
  AppConfiguration? _pendingBackup;
  bool _passWallConnected = false;

  bool get _setupCurrent =>
      mounted &&
      _setupGeneration != null &&
      _setupGeneration == ConnectionSettingsStore.instance.deviceGeneration;
  bool get _connected => _tool == RouterTool.passWall
      ? _passWallConnected
      : ControllerConnectionState.instance.phase ==
          ControllerConnectionPhase.online;

  void _checkSetupBackup() {
    if (!_setupCurrent ||
        !_connected ||
        !_resumeState.foreground ||
        !_routeVisible) {
      return;
    }
    if (!_backupStarted) {
      _backupStarted = true;
      unawaited(_readSetupBackup());
    } else if (_pendingBackup != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _offerSetupBackup());
      WidgetsBinding.instance.scheduleFrame();
    }
  }

  Future<void> _readSetupBackup() async {
    try {
      final device = await ConnectionSettingsStore.instance.load();
      if (!_setupCurrent || device.sshPassword.isEmpty) return;
      if (!_connected || !_resumeState.foreground) {
        _backupStarted = false;
        return;
      }
      final backup = await widget.readSetupBackup!(device);
      if (!_setupCurrent || backup == null) return;
      _pendingBackup = backup;
      _checkSetupBackup();
    } catch (_) {
      // Discovery is optional. Manual imports still report transfer errors.
    }
  }

  Future<void> _offerSetupBackup() async {
    final backup = _pendingBackup;
    if (!_setupCurrent ||
        backup == null ||
        !_connected ||
        !_resumeState.foreground ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final device = ConnectionSettingsStore.instance.activeDevice;
    if (device == null || device.isDemo) return;
    _pendingBackup = null;
    final restore = await AppPopup.dialog<bool>(
      context: context,
      builder: (context) => AppDialog(
        title: Text(tr('从软路由恢复')),
        content: Text(
            '${device.host}\n\n${tr("发现 Proxly 备份。恢复应用偏好、代理组图标和其他设备？本次填写的连接信息会保留。")}'),
        actions: [
          AppActionButton(
              variant: AppButtonVariant.text,
              onPressed: () => AppPopup.close(context, false),
              child: Text(tr('跳过'))),
          AppActionButton(
              onPressed: () => AppPopup.close(context, true),
              child: Text(tr('恢复'))),
        ],
      ),
    );
    if (!mounted || !_setupCurrent || restore != true) return;
    try {
      final chosen = await AppConfigurationActions.resolveIcons(context, backup,
          firstId: device.id, generation: _setupGeneration);
      if (!_setupCurrent || chosen == null) return;
      await chosen.restoreAfterConnection(device.id, _setupGeneration!);
      final prefs = await SharedPreferences.getInstance();
      await AppLocaleController.instance.load();
      await _loadPrefs();
      if (!mounted) return;
      ProxlyApp.setThemeModeOf(
          context, AppTheme.modeFromPreference(prefs.getString('theme_mode')));
      ProxlyApp.setBallVisibilityOf(
          context, prefs.getBool('show_floating_ball') ?? false);
      setState(() => _deviceViewEpoch++);
      if (chosen.iconCount > 0) {
        AppFeedback.showSnackBar(
            context, AppConfigurationActions.importSummary(chosen),
            tone: chosen.skippedIconCount > 0
                ? AppFeedbackTone.warning
                : AppFeedbackTone.success);
      }
    } catch (_) {
      if (mounted) {
        AppFeedback.showSnackBar(context, tr('从软路由导入失败'),
            tone: AppFeedbackTone.error);
      }
    }
  }

  bool get _canWarm =>
      mounted &&
      _webEnabled &&
      _resumeState.foreground &&
      _routeVisible &&
      (_currentIndex == 0 || _currentIndex == 1) &&
      ControllerConnectionState.instance.phase ==
          ControllerConnectionPhase.online;

  void _scheduleWarmup() {
    _warmupTimer?.cancel();
    if (!_canWarm) return;
    final next = !_visitedTabs.contains(1)
        ? 1
        : _proxySettled && !_visitedTabs.contains(2)
            ? 2
            : null;
    if (next == null) return;
    // Defer to the next event so a child load callback can finish building.
    final delay = next == 1 ? const Duration(milliseconds: 800) : Duration.zero;
    _warmupTimer = Timer(delay, () {
      if (!_canWarm || _visitedTabs.contains(next)) return;
      setState(() => _visitedTabs.add(next));
    });
  }

  void _proxyPanelSettled(int epoch) {
    if (!mounted || epoch != _deviceViewEpoch || _proxySettled) return;
    _proxySettled = true;
    _scheduleWarmup();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      UpdateService.instance.installerReturned();
      unawaited(_offerUpdate());
    }
    final foreground = _resumeState.foreground;
    _resumeState.didChangeState(state);
    _checkSetupBackup();
    if (foreground != _resumeState.foreground) setState(() {});
    _scheduleWarmup();
    final elapsed = state == AppLifecycleState.resumed
        ? _resumeState.consumeBackgroundDuration()
        : null;
    if (elapsed != null) {
      if (elapsed >= WebPanelResumeState.longBackgroundThreshold) {
        _refreshBackendOnLaunch();
        unawaited(_autoCheckUpdate());
        unawaited(StartupCacheMaintenance.instance.cleanFiles());
      } else {
        unawaited(_detection.refresh());
      }
    }
    if (state == AppLifecycleState.resumed &&
        _initialUpdateCheckPending &&
        _updateCheckTimer == null) {
      unawaited(_autoCheckUpdate());
    }
  }

  void _refreshBackendOnLaunch() {
    ConnectionSettingsStore.instance.expireTemporaryBackendSelections();
    unawaited(_detection.refresh());
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.readSetupBackup != null) {
      _setupGeneration = ConnectionSettingsStore.instance.deviceGeneration;
      ControllerConnectionState.instance.addListener(_checkSetupBackup);
    }
    ControllerConnectionState.instance.addListener(_scheduleWarmup);
    ConnectionSettingsStore.instance.addListener(_handleDeviceSettings);
    _loadPrefs();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _refreshBackendOnLaunch();
        _checkSetupBackup();
      }
    });
    if (AppPlatform.supportsUpdateChecks) {
      _initialUpdateCheckPending = true;
      _updateCheckTimer = Timer(const Duration(seconds: 3), () {
        _updateCheckTimer = null;
        unawaited(_autoCheckUpdate());
      });
    }
  }

  Future<void> _autoCheckUpdate() async {
    if (!mounted ||
        !AppPlatform.supportsUpdateChecks ||
        !_resumeState.foreground) {
      return;
    }
    _initialUpdateCheckPending = false;
    _updateCheckTimer?.cancel();
    _updateCheckTimer = null;
    final info = await UpdateService.instance.checkForUpdate(silent: true);
    if (info == null || !mounted) return;
    _pendingUpdate = info;
    await _offerUpdate();
  }

  Future<void> _offerUpdate() async {
    final info = _pendingUpdate;
    if (info == null || !mounted) return;
    final service = UpdateService.instance;
    final enabled = await service.isAutomaticCheckEnabled();
    if (!mounted || info != _pendingUpdate) return;
    if (!enabled || service.availableUpdate.value != info) {
      _pendingUpdate = null;
      return;
    }
    if (_resumeState.foreground && ModalRoute.of(context)?.isCurrent == true) {
      _pendingUpdate = null;
      AppPopup.dialog(
        context: context,
        builder: (_) => UpdateDialog(info: info, autoTriggered: true),
      );
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    shellRouteObserver.subscribe(this, ModalRoute.of(context)!);
  }

  @override
  void didPopNext() {
    setState(() => _routeVisible = true);
    _checkSetupBackup();
    WidgetsBinding.instance
        .addPostFrameCallback((_) => unawaited(_offerUpdate()));
    _loadPrefs();
  }

  @override
  void didPushNext() {
    setState(() => _routeVisible = false);
    _warmupTimer?.cancel();
  }

  @override
  void dispose() {
    shellRouteObserver.unsubscribe(this);
    ControllerConnectionState.instance.removeListener(_checkSetupBackup);
    _warmupTimer?.cancel();
    ControllerConnectionState.instance.removeListener(_scheduleWarmup);
    WebPanelSync.instance.proxyTabActive = false;
    WebPanelSync.instance.connectionsTabActive = false;
    _updateCheckTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    ConnectionSettingsStore.instance.removeListener(_handleDeviceSettings);
    super.dispose();
  }

  void _syncWebPanelTabState() {
    WebPanelSync.instance.proxyTabActive = _currentIndex == 1 && _webEnabled;
    WebPanelSync.instance.connectionsTabActive =
        _currentIndex == 2 && _webEnabled;
  }

  void _handleDeviceSettings() {
    final store = ConnectionSettingsStore.instance;
    final change = store.lastChange;
    final tool = store.activeDevice?.routerTool ?? RouterTool.generic;
    if (change != ConnectionSettingsChange.device &&
        change != ConnectionSettingsChange.controller &&
        !(change == ConnectionSettingsChange.routerIdentity && tool != _tool)) {
      return;
    }
    _tabRevision++;
    _proxySettled = false;
    ClashDataHub.instance.resetBaseline(clearSnapshot: true);
    setState(() {
      _tool = tool;
      if (!_tool.supportsWebPanels &&
          (_currentIndex == 1 || _currentIndex == 2)) {
        _currentIndex = 0;
      }
      _deviceViewEpoch++;
      _visitedTabs
        ..clear()
        ..addAll([0, _currentIndex]);
    });
    _syncWebPanelTabState();
    _scheduleWarmup();
    if (change != ConnectionSettingsChange.routerIdentity) {
      unawaited(_detection.refresh());
    }
  }

  Future<void> _loadPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted) {
      setState(() {
        _showConsoleButton = prefs.getBool('show_console_button') ?? false;
        final web =
            prefs.getBool(ConnectionPanelPreferences.useZashboardTabsKey) ??
                false;
        if (_web != web) {
          _web = web;
          _tabRevision++;
          _proxySettled = false;
          _visitedTabs
              .removeWhere((i) => (i == 1 || i == 2) && i != _currentIndex);
        }
      });
      _syncWebPanelTabState();
      _scheduleWarmup();
    }
  }

  Future<void> _syncAfterTabChange(
      int previousIndex, int index, int revision) async {
    try {
      if (_webEnabled && (previousIndex == 1 || index == 2)) {
        try {
          await WebPanelSync.instance
              .save()
              .timeout(const Duration(seconds: 2));
        } catch (_) {
          // Continue activating the visible page if the hidden page is stalled.
        }
      }
      // First visits mount the page lazily; wait for its callbacks to register.
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || _tabRevision != revision || _currentIndex != index) {
        return;
      }
      if (index == 1 && _webEnabled) {
        await WebPanelSync.instance
            .reload()
            .timeout(const Duration(seconds: 3));
      } else if (index == 2 && _webEnabled) {
        await WebPanelSync.instance
            .reloadConnections()
            .timeout(const Duration(seconds: 3));
      }
    } catch (_) {
      // Panel errors/retry are owned by the page; navigation remains usable.
    }
  }

  List<Widget> get _pages {
    final epoch = _deviceViewEpoch;
    return [
      HomePage(
          onPassWallConnected: () {
            _passWallConnected = true;
            _checkSetupBackup();
          },
          key: ValueKey(('home', _deviceViewEpoch)),
          showConsoleButton: _showConsoleButton,
          routerTool: _tool,
          active: _currentIndex == 0,
          detectionSession: _detection),
      if (!_tool.supportsWebPanels || !_visitedTabs.contains(1))
        const SizedBox.shrink()
      else if (_web)
        ProxyPage(
            key: ValueKey(('web-proxy', epoch)),
            asTab: true,
            onSettled: () => _proxyPanelSettled(epoch))
      else
        NativeProxies(
            key: ValueKey(('proxy', epoch)),
            active:
                _currentIndex == 1 && _routeVisible && _resumeState.foreground),
      if (!_tool.supportsWebPanels || !_visitedTabs.contains(2))
        const SizedBox.shrink()
      else if (_web)
        ConnectionsPage(key: ValueKey(('web-connections', epoch)))
      else
        NativeConnections(
            key: ValueKey(('connections', epoch)),
            active:
                _currentIndex == 2 && _routeVisible && _resumeState.foreground),
      if (_visitedTabs.contains(3))
        SettingsPage(key: _settingsKey, active: _currentIndex == 3)
      else
        const SizedBox.shrink(),
    ];
  }

  @override
  Widget build(BuildContext context) {
    AppLocaleScope.watch(context);
    return ValueListenableBuilder(
        valueListenable: Appearance.current,
        builder: (context, style, _) => Scaffold(
              extendBody: style.floating &&
                  (!_webEnabled || _currentIndex == 0 || _currentIndex == 3),
              // The visible page owns keyboard insets; do not consume them twice.
              resizeToAvoidBottomInset: false,
              body: TabTransition(
                motion: style.motion,
                index: _currentIndex,
                stationaryTab: _tool.supportsWebPanels && !_web ? 1 : null,
                children: [
                  for (final (index, page) in _pages.indexed)
                    TickerMode(enabled: index == _currentIndex, child: page),
                ],
              ),
              bottomNavigationBar: MediaQuery.viewInsetsOf(context).bottom > 0
                  ? null
                  : AppBottomNavigationBar(
                      currentIndex: _currentIndex,
                      showProxyTabs: _tool.supportsWebPanels,
                      onTap: (index) async {
                        FocusManager.instance.primaryFocus?.unfocus();
                        if (index == _currentIndex || _checkingLeave) return;
                        if (_currentIndex == 3 &&
                            _settingsKey.currentState?.hasUnsavedChanges ==
                                true) {
                          _checkingLeave = true;
                          try {
                            final discard = await AppPopup.dialog<bool>(
                                context: context,
                                builder: (ctx) => AppDialog(
                                        title: Text(tr('放弃修改')),
                                        content: Text(tr('放弃后将无法恢复未保存的修改。')),
                                        actions: [
                                          AppActionButton(
                                              variant: AppButtonVariant.text,
                                              onPressed: () =>
                                                  AppPopup.close(ctx, false),
                                              child: Text(tr('继续编辑'))),
                                          AppActionButton(
                                              variant: AppButtonVariant.danger,
                                              onPressed: () =>
                                                  AppPopup.close(ctx, true),
                                              child: Text(tr('放弃修改'))),
                                        ]));
                            if (!mounted || discard != true) return;
                          } finally {
                            _checkingLeave = false;
                          }
                        }
                        final previous = _currentIndex;
                        setState(() {
                          _currentIndex = index;
                          _visitedTabs.add(index);
                        });
                        if (_webEnabled) {
                          _syncWebPanelTabState();
                          _scheduleWarmup();
                          unawaited(_syncAfterTabChange(
                              previous, index, ++_tabRevision));
                        }
                      },
                    ),
            ));
  }
}
