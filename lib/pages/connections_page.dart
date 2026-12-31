import '../features/web_panel/panel_recovery.dart';
import '../l10n/app_locale.dart';
import 'dart:async';
import 'dart:io';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../main.dart' show ProxlyApp;
import '../services/clash_host_validator.dart';
import '../services/connection_settings_store.dart';
import '../services/web_panel_service.dart';
import '../services/web_panel_scroll.dart';
import '../services/web_panel_flag_font.dart';
import '../services/panel_load_monitor.dart';
import '../services/tablet_layout.dart';
import '../services/connection_panel_preferences.dart';
import '../services/web_panel_device_layout.dart';
import '../services/startup_cache_maintenance.dart';
import '../services/web_panel_resume_state.dart';
import '../services/web_panel_page_probe.dart';
import '../widgets/panel_error_view.dart';
import '../widgets/panel_connection_gate.dart';
import '../services/controller_connection_state.dart';
import '../services/zashboard_settings_import_service.dart';
import '../theme/app_theme.dart';

class ConnectionsPage extends StatefulWidget {
  final VoidCallback? onSettled;
  const ConnectionsPage({super.key, this.onSettled});

  @override
  State<ConnectionsPage> createState() => _ConnectionsPageState();
}

class _ConnectionsPageState extends State<ConnectionsPage>
    with WidgetsBindingObserver, PanelRecovery<ConnectionsPage> {
  @override
  final panelLoad = PanelLoadMonitor();
  bool _tablet = false;
  final _resumeState = WebPanelResumeState();
  Future<void>? _restarting;

  void _handlePanelLoad() {
    if (mounted) {
      setState(() => panelReady = panelLoad.ready);
      if (panelLoad.ready || panelLoad.error != null) {
        widget.onSettled?.call();
      }
    }
  }

  AssetHttpServer? _assetServer;
  FileHttpServer? _fileServer;
  @override
  WebPanelControllerBridge? panelBridge;
  int _serverGeneration = 0;
  int _serverPort = 0;
  bool _serverStarted = false;
  String _targetUrl = '';
  @override
  InAppWebViewController? panelController;

  // Plugin callbacks can wrap the same native controller in different Dart
  // objects. Compare their shared platform controller to reject stale views.
  bool _isCurrentController(InAppWebViewController controller) =>
      _currentDevice &&
      identical(controller.platform, panelController?.platform);
  UserScript? _connectionUserScript;
  UserScript? _restoreUserScript;
  UserScript? _themeUserScript;
  bool _isDark = false;
  String _panelLanguage = '';
  @override
  bool panelReady = false;
  bool _coreSettingsImportInProgress = false;

  late final int _deviceGeneration;
  late final String? _deviceId;
  bool get _currentDevice =>
      _deviceId == null ||
      _deviceGeneration == ConnectionSettingsStore.instance.deviceGeneration;
  String get _prefLocalStorage =>
      ZashboardSettingsImportService.storageKeyFor(_deviceId);
  static const _mobileUserAgent =
      'Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/125.0.0.0 Mobile Safari/537.36';

  /// Disable service workers to avoid stalled loads in a zero-sized Virtual Display.
  static final UserScript _noSwScript = UserScript(
    source: WebPanelPageProbe.disableServiceWorker,
    injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
  );

  static final UserScript _hideUntilReadyScript = UserScript(
    source: r"""
      (function(){try{
        document.documentElement.classList.add('__proxly_connection_preparing');
        if (!document.getElementById('__proxly_connection_preparing_style')) {
          const style = document.createElement('style');
          style.id = '__proxly_connection_preparing_style';
          style.textContent = 'html.__proxly_connection_preparing body{opacity:0!important;}';
          document.documentElement.appendChild(style);
        }
      }catch(e){}})();
    """,
    injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
  );

  static final UserScript _authStateCleanupScript = UserScript(
    source: r"""
      (function(){try{
        const managedKeys = new Set([
          'setup/api-list',
          'setup/active-uuid',
          'config/auto-theme',
          'config/default-theme',
          'config/dark-theme',
          'config/language',
          'config/connection-display-style',
          'config/connection-sort-direction',
          'config/connection-sort-type',
          'config/connection-card-lines',
          'config/use-connecticon-card',
          'config/auto-import-settings',
          'config/import-settings-url',
          'config/auto-upgrade',
          'config/auto-upgrade-core',
          'config/check-upgrade-core',
          'config/is-sidebar-collapsed',
          'config/number-of-charts-in-sidebar',
          'config/swipe-in-pages',
          'config/swipe-in-tabs',
          'config/two-columns',
          'config/settings-page-two-columns',
          'config/split-overview-page'
        ]);
        function isManagedKey(key) {
          return managedKeys.has(key) ||
            key.startsWith('cache/') ||
            key.startsWith('config/table-') ||
            key.startsWith('config/connection-') ||
            /secret|token|password|authorization/i.test(key);
        }
        managedKeys.forEach(function(key) {
          localStorage.removeItem(key);
        });
        for (let i = localStorage.length - 1; i >= 0; i--) {
          const key = localStorage.key(i) || '';
          if (isManagedKey(key)) {
            localStorage.removeItem(key);
          }
        }
      }catch(e){}})();
    """,
    injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
  );

  static UserScript _buildConnectionUserScript({
    required String hostname,
    required String port,
    required String secondaryPath,
  }) {
    return UserScript(
      source: WebPanelAuthScript.build(
        hostname: hostname,
        port: port,
        secondaryPath: secondaryPath,
      ),
      injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
    );
  }

  Future<void> _restoreConnectionStateInPage() async {
    final bridge = panelBridge;
    if (panelController == null || bridge == null || _serverPort == 0) {
      return;
    }

    await panelController!.evaluateJavascript(
      source: WebPanelAuthScript.build(
        hostname: '127.0.0.1',
        port: _serverPort.toString(),
        secondaryPath: bridge.secondaryPath,
        dispatchEvents: true,
      ),
    );
  }

  /// Lock the embedded Zashboard panel to mobile signals without changing its
  /// own saved display preferences.
  static final UserScript _mobileModeScript = UserScript(
    source: r"""
(function(){
  try {
    Object.defineProperty(navigator, 'platform', {
      get: function() { return 'Linux armv8l'; },
      configurable: true
    });
    Object.defineProperty(navigator, 'maxTouchPoints', {
      get: function() { return 5; },
      configurable: true
    });
  } catch(e) {}
})();
""",
    injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
  );

  UserScript? _connectionViewScript;

  static final UserScript _docklessLayoutScript = UserScript(
    source: WebPanelLayoutScript.buildDockless(connectionsTab: true),
    injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
  );

  static final UserScript _coreSettingsSyncScript = UserScript(
    source: WebPanelCoreSettingsSyncScript.build(),
    injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
  );

  static UserScript _buildThemeUserScript(bool isDark) {
    final language = AppLocaleController.instance.zashboardLanguage;
    return UserScript(
      source: WebPanelAppearanceScript.build(
        isDark: isDark,
        language: language,
      ),
      injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
    );
  }

  Future<void> _syncAppearanceFromApp({bool rebuild = true}) async {
    if (!mounted) return;
    final currentIsDark = ProxlyApp.resolvedThemeIsDark(context);
    final currentLanguage = AppLocaleController.instance.zashboardLanguage;
    final languageChanged =
        _panelLanguage.isNotEmpty && _panelLanguage != currentLanguage;
    final changed = _isDark != currentIsDark || languageChanged;

    _isDark = currentIsDark;
    _panelLanguage = currentLanguage;
    _themeUserScript = _buildThemeUserScript(_isDark);
    if (rebuild && changed && mounted) setState(() {});

    if (panelController == null) return;
    await _reapplyUserScripts();
    await _syncTheme(_isDark);
    if (languageChanged && panelReady) {
      if (mounted) setState(() => panelReady = false);
      await panelController!.reload();
      return;
    }
    await _ensureConnectionsRoute();
    await _applyConnectionViewPrefs(reveal: false);
  }

  @override
  void initState() {
    super.initState();
    final store = ConnectionSettingsStore.instance;
    _deviceId = store.activeDevice?.id;
    _deviceGeneration = store.deviceGeneration;
    panelLoad.addListener(_handlePanelLoad);
    WidgetsBinding.instance.addObserver(this);
    WebPanelSync.instance.registerConnections(
      owner: this,
      reload: _reloadWebView,
      syncAppearance: _syncAppearanceFromApp,
    );
    WebPanelSync.instance.registerWebView(
      this,
      _reloadAfterImportedSettings,
      restartServer: _activatePanelUpdate,
    );
    ConnectionSettingsStore.instance
        .addListener(_handleConnectionSettingsChanged);
    _startLocalServer();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tablet = TabletLayout.isTablet(View.of(context));
    final currentIsDark = ProxlyApp.resolvedThemeIsDark(context);
    final currentLanguage = AppLocaleController.instance.zashboardLanguage;
    _themeUserScript = _buildThemeUserScript(currentIsDark);
    if (_isDark != currentIsDark || _panelLanguage != currentLanguage) {
      unawaited(_syncAppearanceFromApp(rebuild: false));
    }
  }

  Future<void> _startLocalServer() async {
    panelLoad.begin();
    try {
      await _startLocalServerImpl();
    } catch (_) {
      if (mounted) panelLoad.fail('面板启动失败，请重试');
    }
  }

  Future<void> _startLocalServerImpl() async {
    if (!_currentDevice) return;
    final generation = ++_serverGeneration;
    await _buildRestoreScript();
    if (!mounted || generation != _serverGeneration) return;
    _isDark = ProxlyApp.resolvedThemeIsDark(context);
    _panelLanguage = AppLocaleController.instance.zashboardLanguage;
    _themeUserScript = _buildThemeUserScript(_isDark);

    final settings = await ConnectionSettingsStore.instance.load();
    if (!_currentDevice) return;
    final endpoint = ClashHostValidator.parseEndpoint(settings.host);
    if (!mounted || generation != _serverGeneration) return;
    if (endpoint == null) {
      panelLoad.fail('请先在设置页填写 Clash 地址');
      return;
    }
    final bridge = WebPanelControllerBridge(
      hostname: endpoint.hostname,
      port: endpoint.port,
      token: settings.token,
      connectionState: ControllerConnectionState.instance,
      deviceGeneration: _deviceId == null ? null : _deviceGeneration,
    );
    AssetHttpServer? assetServer;
    FileHttpServer? fileServer;
    var serverPort = 0;

    try {
      final downloadedPath = await WebPanelService.getInstalledPath();
      if (downloadedPath != null) {
        fileServer = FileHttpServer(
          downloadedPath,
          controllerBridge: bridge,
        );
        await fileServer.start(origin: PanelOrigin.connections);
        serverPort = fileServer.port;
      } else {
        // Use an isolated origin so this WebView cannot mutate ProxyPage state.
        assetServer = AssetHttpServer(
          WebPanelService.builtinAssetPath,
          controllerBridge: bridge,
        );
        await assetServer.start(origin: PanelOrigin.connections);
        serverPort = assetServer.port;
      }
      await StartupCacheMaintenance.instance.prepareWebView();
    } catch (e) {
      await assetServer?.close();
      await fileServer?.close();
      if (assetServer == null && fileServer == null) bridge.close();
      rethrow;
    }

    if (!mounted || generation != _serverGeneration || serverPort == 0) {
      await assetServer?.close();
      await fileServer?.close();
      return;
    }

    _assetServer = assetServer;
    _fileServer = fileServer;
    panelBridge = bridge;
    _serverPort = serverPort;

    final clashQuery = Uri(
      queryParameters: {
        'protocol': 'http',
        'hostname': '127.0.0.1',
        'port': _serverPort.toString(),
        'secondaryPath': bridge.secondaryPath,
      },
    ).query;
    _connectionUserScript = _buildConnectionUserScript(
      hostname: '127.0.0.1',
      port: _serverPort.toString(),
      secondaryPath: bridge.secondaryPath,
    );

    if (_serverPort == 0 || !mounted) return;
    setState(() {
      _targetUrl = 'http://127.0.0.1:$_serverPort/?$clashQuery#/connections';
      _serverStarted = true;
    });
  }

  bool _isAllowedPanelNavigation(WebUri? url) {
    if (url == null) return false;
    final scheme = url.scheme.toLowerCase();
    if (scheme == 'about' || scheme == 'data' || scheme == 'blob') return true;
    if (scheme != 'http') return false;
    final host = url.host.toLowerCase();
    return (host == '127.0.0.1' || host == 'localhost') &&
        url.port == _serverPort;
  }

  @override
  void dispose() {
    _serverGeneration++;
    panelLoad.removeListener(_handlePanelLoad);
    panelLoad.dispose();
    WidgetsBinding.instance.removeObserver(this);
    WebPanelSync.instance.unregisterConnections(owner: this);
    WebPanelSync.instance.unregisterWebView(this);
    ConnectionSettingsStore.instance
        .removeListener(_handleConnectionSettingsChanged);
    _assetServer?.close();
    _fileServer?.close();
    super.dispose();
  }

  void _handleConnectionSettingsChanged() {
    if (!_currentDevice) {
      _serverGeneration++;
      panelController = null;
      _assetServer?.close();
      _fileServer?.close();
      return;
    }
    final change = ConnectionSettingsStore.instance.lastChange;
    if (change == ConnectionSettingsChange.controller ||
        change == ConnectionSettingsChange.reset) {
      unawaited(recoverPanel());
    }
  }

  Future<void> _activatePanelUpdate() async {
    if (WebPanelSync.instance.connectionsTabActive) {
      await restartLocalServer();
      return;
    }
    // Hidden WKWebViews may suspend JavaScript indefinitely. Retire the old
    // origin now and activate the installed resources when this page is shown.
    _serverGeneration++;
    panelController = null;
    needsRecovery = true;
    await _assetServer?.close();
    await _fileServer?.close();
    _assetServer = null;
    _fileServer = null;
    panelBridge = null;
    if (mounted) {
      setState(() {
        _serverStarted = false;
        panelReady = false;
        _targetUrl = '';
      });
    }
  }

  @override
  Future<void> restartLocalServer() {
    return _restarting ??=
        _restartAndWait().whenComplete(() => _restarting = null);
  }

  Future<void> _restartAndWait() async {
    needsRecovery = false;
    _serverGeneration++;
    panelController = null;
    await _assetServer?.close();
    await _fileServer?.close();
    _assetServer = null;
    _fileServer = null;
    panelBridge = null;
    _serverPort = 0;
    if (mounted) {
      setState(() {
        _serverStarted = false;
        panelReady = false;
        _targetUrl = '';
      });
      await _startLocalServer();
      await panelLoad.waitUntilReady();
    }
  }

  Future<void> _reloadAfterImportedSettings() async {
    if (!mounted || panelController == null) return;
    await _buildRestoreScript();
    await _reapplyUserScripts();
    panelLoad.begin();
    await panelController!.reload();
  }

  Future<bool> _consumeCoreSettingsImport() async {
    final controller = panelController;
    if (controller == null || _coreSettingsImportInProgress) return false;
    _coreSettingsImportInProgress = true;
    try {
      final value = await controller.evaluateJavascript(
        source: WebPanelCoreSettingsSyncScript.consumePending(),
      );
      if (value == null) return false;
      final raw = value is String ? value : value.toString();
      if (raw.isEmpty || raw == 'null') return false;

      try {
        await ZashboardSettingsImportService.instance.importSnapshot(raw,
            deviceId: _deviceId,
            expectedGeneration: _deviceId == null ? null : _deviceGeneration);
      } catch (error) {
        debugPrint('[ConnectionsPage] 核心设置导入失败: ${error.runtimeType}');
      }
      await WebPanelSync.instance.reloadAllWebViews();
      return true;
    } finally {
      _coreSettingsImportInProgress = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _resumeState.didChangeState(state);
    if (state == AppLifecycleState.resumed &&
        _resumeState.consumeLongBackground()) {
      _retireSuspendedPage();
    }
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      resumePending = true;
    }
    if (state == AppLifecycleState.resumed &&
        WebPanelSync.instance.connectionsTabActive) {
      unawaited(resumePanel());
    }
  }

  void _retireSuspendedPage() {
    // Drop the stale native view before awaiting storage or server cleanup.
    // Reuse saved preferences; suspended JavaScript may never return.
    _serverGeneration++;
    panelController = null;
    needsRecovery = true;
    if (mounted) setState(() => _serverStarted = false);
    panelLoad.suspend();
  }

  Future<void> _reloadWebView() async {
    if (resumePending || resuming) await resumePanel();
    if (!mounted) return;
    if (needsRecovery || panelLoad.error != null) {
      await recoverPanel();
      return;
    }
    if (panelController == null || !mounted) return;
    await _buildRestoreScript();
    await _reapplyUserScripts();
    await _restoreLocalStorageInPage();
    await _restoreConnectionStateInPage();
    await _ensureConnectionsRoute();
    await _syncTheme(_isDark);
    await _applyConnectionViewPrefs(reveal: false);
  }

  Future<void> _buildRestoreScript() async {
    final prefs = await SharedPreferences.getInstance();
    final content = await ConnectionPanelPreferences.instance.load(
      tablet: _tablet,
      deviceId: _deviceId,
    );
    _connectionViewScript = UserScript(
      source: ConnectionPanelPreferences.script(content, tablet: _tablet),
      injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
      forMainFrameOnly: true,
    );
    var raw = prefs.getString(_prefLocalStorage);
    if (raw == null || raw.isEmpty) {
      _restoreUserScript = null;
      return;
    }
    try {
      final sanitized =
          await ZashboardSettingsImportService.instance.sanitizeSnapshot(raw);
      if (sanitized == null) {
        _restoreUserScript = null;
        return;
      }
      if (sanitized != raw) {
        if (_currentDevice) await prefs.setString(_prefLocalStorage, sanitized);
        raw = sanitized;
      }
    } catch (_) {
      _restoreUserScript = null;
      return;
    }

    final b64 = base64Encode(utf8.encode(raw));
    final pendingKey =
        jsonEncode(WebPanelCoreSettingsSyncScript.pendingStorageKey);
    _restoreUserScript = UserScript(
      source: """
      (function(){try{
        if (window.__proxlyCoreImportPending ||
            sessionStorage.getItem($pendingKey) !== null) return;
        function base64ToUtf8(base64) {
          const binary = atob(base64);
          const bytes = new Uint8Array(binary.length);
          for (let i = 0; i < binary.length; i++) {
            bytes[i] = binary.charCodeAt(i);
          }
          return new TextDecoder('utf-8').decode(bytes);
        }
        const d=JSON.parse(base64ToUtf8('$b64'));
        for(const [k,v] of Object.entries(d)){
          const value = typeof v === 'string' ? v : JSON.stringify(v);
          localStorage.setItem(k,value);
        }
      }catch(e){}})();
      """,
      injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
    );
  }

  Future<void> _reapplyUserScripts() async {
    if (panelController == null) return;
    await panelController!.removeAllUserScripts();
    await panelController!.addUserScript(userScript: _noSwScript);
    await panelController!.addUserScript(
      userScript: _coreSettingsSyncScript,
    );
    await panelController!.addUserScript(userScript: _hideUntilReadyScript);
    await panelController!.addUserScript(
      userScript: _authStateCleanupScript,
    );
    if (_restoreUserScript != null) {
      await panelController!.addUserScript(userScript: _restoreUserScript!);
    }
    await panelController!.addUserScript(userScript: _nativeScrollScript);
    if (_tablet) {
      await panelController!.addUserScript(userScript: _tabletLayoutScript);
    }
    if (_connectionUserScript != null) {
      await panelController!.addUserScript(
        userScript: _connectionUserScript!,
      );
    }
    if (_connectionViewScript != null) {
      await panelController!.addUserScript(userScript: _connectionViewScript!);
    }
    if (!_tablet) {
      await panelController!.addUserScript(userScript: _mobileModeScript);
    }
    if (_themeUserScript != null) {
      await panelController!.addUserScript(userScript: _themeUserScript!);
    }
    if (Platform.isIOS) {
      await panelController!.addUserScript(userScript: _flagFontScript);
    }
    await panelController!.addUserScript(
      userScript: _docklessLayoutScript,
    );
  }

  UnmodifiableListView<UserScript> get _initialUserScripts {
    final scripts = <UserScript>[
      _noSwScript,
      _coreSettingsSyncScript,
      _hideUntilReadyScript,
      _authStateCleanupScript,
      if (_restoreUserScript != null) _restoreUserScript!,
      _nativeScrollScript,
      if (_tablet) _tabletLayoutScript,
      if (_connectionUserScript != null) _connectionUserScript!,
      if (!_tablet) _mobileModeScript,
      if (_connectionViewScript != null) _connectionViewScript!,
      if (_themeUserScript != null) _themeUserScript!,
      if (Platform.isIOS) _flagFontScript,
      _docklessLayoutScript,
    ];
    return UnmodifiableListView(scripts);
  }

  static final UserScript _tabletLayoutScript = UserScript(
    source: WebPanelDeviceLayout.tablet(),
    injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
  );

  static final UserScript _nativeScrollScript = UserScript(
    source:
        '${WebPanelLayoutScript.nativeInsets}\n${WebPanelScroll.buildScript()}',
    injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
  );

  static final UserScript _flagFontScript = UserScript(
    source: WebPanelFlagFont.buildScript(),
    injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
  );

  Future<void> _syncTheme(bool isDark) async {
    if (panelController == null) return;
    await panelController!.evaluateJavascript(
      source: WebPanelScroll.buildScript(),
    );
    final language = AppLocaleController.instance.zashboardLanguage;
    await panelController!.evaluateJavascript(
      source: WebPanelAppearanceScript.build(
        isDark: isDark,
        language: language,
        dispatchEvents: true,
      ),
    );
  }

  Future<void> _ensureConnectionsRoute() async {
    await panelController?.evaluateJavascript(
      source: r"""
      (function(){try{
        if (window.location.hash !== '#/connections') {
          window.location.hash = '#/connections';
        }
      }catch(e){}})();
    """,
    );
  }

  Future<void> _restoreLocalStorageInPage() async {
    if (panelController == null) return;
    final prefs = await SharedPreferences.getInstance();
    var raw = prefs.getString(_prefLocalStorage);
    String? encodedPrefs;
    try {
      if (raw != null && raw.isNotEmpty) {
        final sanitized =
            await ZashboardSettingsImportService.instance.sanitizeSnapshot(raw);
        if (sanitized != null) {
          raw = sanitized;
          encodedPrefs = base64Encode(utf8.encode(raw));
        }
      }
      final encodedLiteral =
          encodedPrefs == null ? 'null' : jsonEncode(encodedPrefs);
      await panelController!.evaluateJavascript(
        source: """
      (function(){try{
        const encodedPrefs = $encodedLiteral;
        const managedKeys = new Set([
          'setup/api-list',
          'setup/active-uuid',
          'config/auto-theme',
          'config/default-theme',
          'config/dark-theme',
          'config/language',
          'config/connection-display-style',
          'config/connection-sort-direction',
          'config/connection-sort-type',
          'config/connection-card-lines',
          'config/use-connecticon-card',
          'config/auto-import-settings',
          'config/import-settings-url',
          'config/auto-upgrade',
          'config/auto-upgrade-core',
          'config/check-upgrade-core',
          'config/is-sidebar-collapsed',
          'config/swipe-in-pages',
          'config/swipe-in-tabs',
          'config/two-columns',
          'config/settings-page-two-columns',
          'config/split-overview-page'
        ]);
        function isManagedKey(key) {
          return managedKeys.has(key) ||
            key.startsWith('cache/') ||
            key.startsWith('config/table-') ||
            key.startsWith('config/connection-') ||
            /secret|token|password|authorization/i.test(key);
        }
        for (let i = localStorage.length - 1; i >= 0; i--) {
          const key = localStorage.key(i) || '';
          if (isManagedKey(key)) localStorage.removeItem(key);
        }
        function base64ToUtf8(base64) {
          const binary = atob(base64);
          const bytes = new Uint8Array(binary.length);
          for (let i = 0; i < binary.length; i++) {
            bytes[i] = binary.charCodeAt(i);
          }
          return new TextDecoder('utf-8').decode(bytes);
        }
        if (encodedPrefs) {
          const d=JSON.parse(base64ToUtf8(encodedPrefs));
          for(const [k,v] of Object.entries(d)){
            if (isManagedKey(k)) {
              continue;
            }
            const value = typeof v === 'string' ? v : JSON.stringify(v);
            localStorage.setItem(k,value);
            window.dispatchEvent(new StorageEvent('storage', {
              key: k,
              newValue: value,
              storageArea: window.localStorage
            }));
          }
        }
      }catch(e){}})();
      """,
      );
    } catch (e) {
      debugPrint('[ConnectionsPage] 恢复 localStorage 失败: ${e.runtimeType}');
    }
  }

  Future<void> _applyConnectionViewPrefs({bool reveal = true}) async {
    final content = await ConnectionPanelPreferences.instance.load(
      tablet: _tablet,
      deviceId: _deviceId,
    );
    await panelController?.evaluateJavascript(
      source: ConnectionPanelPreferences.script(content, tablet: _tablet),
    );
    final revealLiteral = reveal ? 'true' : 'false';
    await panelController?.evaluateJavascript(
      source: """
      (async function() {
        if ($revealLiteral) {
          await new Promise(function(resolve) {
            requestAnimationFrame(function() {
              requestAnimationFrame(resolve);
            });
          });
          document.documentElement.classList.remove('__proxly_connection_preparing');
        }
      })();
    """,
    );
  }

  @override
  Widget build(BuildContext context) {
    AppLocaleScope.watch(context);
    final palette = AppPalette.of(context);
    final bgColor = palette.pageBackground;
    final textColor = palette.textPrimary;
    final dividerColor = palette.border;

    return Scaffold(
      backgroundColor: bgColor,
      appBar: AppBar(
        backgroundColor: bgColor,
        elevation: 0,
        scrolledUnderElevation: 0,
        automaticallyImplyLeading: false,
        title: Text(
          tr('连接'),
          style: TextStyle(
            color: textColor,
            fontSize: 17,
            fontWeight: FontWeight.w600,
          ),
        ),
        centerTitle: true,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(0.5),
          child: Container(height: 0.5, color: dividerColor),
        ),
      ),
      body: Stack(
        children: [
          if (_serverStarted)
            InAppWebView(
              key: ValueKey(_serverGeneration),
              initialUrlRequest: URLRequest(url: WebUri(_targetUrl)),
              initialUserScripts: _initialUserScripts,
              initialSettings: InAppWebViewSettings(
                transparentBackground: false,
                javaScriptEnabled: true,
                domStorageEnabled: true,
                userAgent: _tablet
                    ? WebPanelDeviceLayout.desktopUserAgent
                    : _mobileUserAgent,
                disableHorizontalScroll: !_tablet,
                overScrollMode: OverScrollMode.NEVER,
                disallowOverScroll: true,
                useWideViewPort: false,
                loadWithOverviewMode: false,
                mixedContentMode: MixedContentMode.MIXED_CONTENT_NEVER_ALLOW,
                useShouldOverrideUrlLoading: true,
                useHybridComposition: false,
                hardwareAcceleration: true,
                supportZoom: false,
                geolocationEnabled: false,
                safeBrowsingEnabled: true,
              ),
              shouldOverrideUrlLoading: (_, action) async {
                return _isAllowedPanelNavigation(action.request.url)
                    ? NavigationActionPolicy.ALLOW
                    : NavigationActionPolicy.CANCEL;
              },
              onWebViewCreated: (c) async {
                panelController = c;
                ConnectionPanelPreferences.instance.bind(
                  c,
                  tablet: _tablet,
                  deviceId: _deviceId,
                  port: _serverPort,
                  isCurrent: () => mounted && _isCurrentController(c),
                );
              },
              onJsAlert: (_, __) async =>
                  JsAlertResponse(handledByClient: true),
              onWebContentProcessDidTerminate: (controller) {
                if (!_isCurrentController(controller)) return;
                _retireSuspendedPage();
                if (_resumeState.foreground &&
                    WebPanelSync.instance.connectionsTabActive) {
                  unawaited(recoverPanel());
                }
              },
              onReceivedError: (controller, request, error) {
                if (_isCurrentController(controller) &&
                    request.isForMainFrame == true) {
                  panelLoad.fail('面板加载失败 (${error.type})，请重试');
                }
              },
              onReceivedHttpError: (controller, request, response) {
                if (_isCurrentController(controller) &&
                    request.isForMainFrame == true) {
                  panelLoad.fail('面板加载失败 (HTTP ${response.statusCode})，请重试');
                }
              },
              onLoadStart: (controller, url) {
                if (_isCurrentController(controller)) {
                  panelLoad.navigationStarted();
                }
              },
              onLoadStop: (controller, url) async {
                if (!_isCurrentController(controller) ||
                    !mounted ||
                    panelLoad.error != null) {
                  return;
                }
                try {
                  await _ensureConnectionsRoute();
                  await _syncTheme(_isDark);
                  if (await _consumeCoreSettingsImport()) return;
                  await _applyConnectionViewPrefs();
                  await _ensureConnectionsRoute();
                  if (mounted &&
                      _isCurrentController(controller) &&
                      panelLoad.error == null) {
                    await WebPanelPageProbe.waitUntilReady(
                      controller,
                      panelBridge!.secondaryPath,
                    );
                    if (!mounted ||
                        !_isCurrentController(controller) ||
                        panelLoad.error != null) {
                      return;
                    }
                    panelLoad.succeed();
                  }
                } catch (error) {
                  if (mounted && _isCurrentController(controller)) {
                    panelLoad.fail(error is StateError
                        ? error.message.toString()
                        : '面板初始化失败，请重试');
                  }
                }
              },
            ),
          Positioned.fill(
            child: PanelConnectionGate(
              isActive: () => WebPanelSync.instance.connectionsTabActive,
              onRetry: recoverPanel,
              onUnavailable: () => needsRecovery = true,
              child: IgnorePointer(
                ignoring: panelReady,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 260),
                  switchInCurve: Curves.easeOut,
                  switchOutCurve: Curves.easeOut,
                  child: panelReady
                      ? const SizedBox.shrink(
                          key: ValueKey('connections_panel_ready'))
                      : panelLoad.error != null
                          ? PanelErrorView(
                              message: panelLoad.error!,
                              isActive: () =>
                                  WebPanelSync.instance.connectionsTabActive,
                              onRetry: recoverPanel)
                          : _LoadingOverlay(isDark: _isDark, bgColor: bgColor),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LoadingOverlay extends StatefulWidget {
  final bool isDark;
  final Color bgColor;
  const _LoadingOverlay({required this.isDark, required this.bgColor});

  @override
  State<_LoadingOverlay> createState() => _LoadingOverlayState();
}

class _LoadingOverlayState extends State<_LoadingOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat();

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    AppLocaleScope.watch(context);
    final hintColor = AppPalette.of(context).textSecondary;
    return Container(
      color: widget.bgColor,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            RotationTransition(
              turns: _spin,
              child: SizedBox(
                width: 40,
                height: 40,
                child: CustomPaint(
                  painter: _ArcPainter(
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Text(
              tr('正在加载控制台'),
              style: TextStyle(
                fontSize: 13,
                color: hintColor,
                letterSpacing: 0.3,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ArcPainter extends CustomPainter {
  final Color color;
  const _ArcPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawArc(
      Rect.fromLTWH(0, 0, size.width, size.height),
      -1.5707963,
      4.712389,
      false,
      Paint()
        ..color = color
        ..strokeWidth = 3.0
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_ArcPainter old) => old.color != color;
}
