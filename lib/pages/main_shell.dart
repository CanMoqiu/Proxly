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
  const MainShell({super.key, this.detectionSession, this.backgroundClock});
  final RouterDetectionSession? detectionSession;
  final DateTime Function()? backgroundClock;

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell>
    with RouteAware, WidgetsBindingObserver {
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
  bool _initialUpdateCheckPending = false;
  late final _resumeState = WebPanelResumeState(now: widget.backgroundClock);
  int _deviceViewEpoch = 0;
  RouterTool _tool =
      ConnectionSettingsStore.instance.activeDevice?.routerTool ??
          RouterTool.generic;
  RouterDetectionSession get _detection =>
      widget.detectionSession ?? RouterDetectionSession.instance;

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
    }
    final foreground = _resumeState.foreground;
    _resumeState.didChangeState(state);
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
    ControllerConnectionState.instance.addListener(_scheduleWarmup);
    ConnectionSettingsStore.instance.addListener(_handleDeviceSettings);
    _loadPrefs();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _refreshBackendOnLaunch();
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
    if (info != null && mounted && _resumeState.foreground) {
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
        SettingsPage(active: _currentIndex == 3)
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
                      onTap: (index) {
                        FocusManager.instance.primaryFocus?.unfocus();
                        if (index == _currentIndex) return;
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
