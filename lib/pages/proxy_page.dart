import 'package:proxly/core/files/transfer_cache.dart';
import '../widgets/app_buttons.dart';
import '../widgets/app_popup.dart';
import '../l10n/app_locale.dart';
import '../widgets/app_feedback.dart';
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../main.dart' show ProxlyApp;
import '../services/clash_host_validator.dart';
import '../services/connection_settings_store.dart';
import '../services/web_panel_service.dart';
import '../services/web_panel_scroll.dart';
import '../services/web_panel_flag_font.dart';
import '../services/app_platform.dart';
import '../services/tablet_layout.dart';
import '../services/connection_panel_preferences.dart';
import '../services/web_panel_device_layout.dart';
import '../services/panel_load_monitor.dart';
import '../services/startup_cache_maintenance.dart';
import '../services/web_panel_resume_state.dart';
import '../services/web_panel_page_probe.dart';
import '../widgets/panel_error_view.dart';
import '../widgets/panel_connection_gate.dart';
import '../services/controller_connection_state.dart';
import '../services/web_panel_update_session.dart';
import '../services/zashboard_config_validator.dart';
import '../services/zashboard_settings_import_service.dart';
import '../services/zashboard_core_settings.dart';
import '../widgets/zashboard_import_sheet.dart';
import '../theme/app_theme.dart';

class ProxyPage extends StatefulWidget {
  final bool asTab;
  final VoidCallback? onSettled;
  const ProxyPage({super.key, this.asTab = false, this.onSettled});

  @override
  State<ProxyPage> createState() => _ProxyPageState();
}

class _ProxyPageState extends State<ProxyPage> with WidgetsBindingObserver {
  final _panelLoad = PanelLoadMonitor();
  bool _tablet = false;
  final _resumeState = WebPanelResumeState();
  Future<void>? _restarting;
  bool _needsRecovery = false;
  bool _resumePending = false;
  Future<void>? _resuming;

  void _handlePanelLoad() {
    if (mounted) {
      setState(() => _webViewReady = _panelLoad.ready);
      if (_panelLoad.ready || _panelLoad.error != null) {
        widget.onSettled?.call();
      }
    }
  }

  Future<void> _recoverPanel() async {
    if (ControllerConnectionState.instance.phase ==
        ControllerConnectionPhase.restarting) {
      return;
    }
    try {
      await _restartLocalServer();
      if (mounted &&
          _controllerBridge?.isCurrentConnection == false &&
          ControllerConnectionState.instance.phase !=
              ControllerConnectionPhase.restarting) {
        await _restartLocalServer();
      }
    } catch (_) {
      // The load monitor presents the failure and a retry button.
    }
  }

  AssetHttpServer? _assetServer;
  FileHttpServer? _fileServer;
  WebPanelControllerBridge? _controllerBridge;
  int _serverGeneration = 0;
  int _serverPort = 0;
  bool _serverStarted = false;
  String _targetUrl = '';
  String _clashQuery = '';
  InAppWebViewController? _webViewController;

  // Plugin callbacks can wrap the same native controller in different Dart
  // objects. Compare their shared platform controller to reject stale views.
  bool _isCurrentController(InAppWebViewController controller) =>
      _currentDevice &&
      identical(controller.platform, _webViewController?.platform);
  bool _isDark = false;
  String _panelLanguage = '';
  bool _webViewReady = false;
  bool _coreSettingsImportInProgress = false;
  bool _importingSettings = false;

  bool _showingRules = false;

  bool _updating = false;
  double _updateProgress = 0;
  String _updateMessage = '';
  bool _updateFailed = false;

  late final int _deviceGeneration;
  late final String? _deviceId;
  bool get _currentDevice =>
      _deviceId == null ||
      _deviceGeneration == ConnectionSettingsStore.instance.deviceGeneration;
  String get _prefLocalStorage =>
      ZashboardSettingsImportService.storageKeyFor(_deviceId);

  // Restore storage before Vue initializes.
  UserScript? _restoreUserScript;
  UserScript? _connectionUserScript;
  UserScript? _connectionViewScript;
  UserScript? _themeUserScript;

  @override
  void initState() {
    super.initState();
    final store = ConnectionSettingsStore.instance;
    _deviceId = store.activeDevice?.id;
    _deviceGeneration = store.deviceGeneration;
    _panelLoad.addListener(_handlePanelLoad);
    WidgetsBinding.instance.addObserver(this);
    if (widget.asTab) {
      WebPanelSync.instance.register(
        owner: this,
        save: _saveLocalStorage,
        reload: _reloadFromPrefs,
        syncAppearance: _syncAppearanceFromApp,
      );
    }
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
    final themeChanged = _isDark != currentIsDark;
    final currentLanguage = AppLocaleController.instance.zashboardLanguage;
    final languageChanged = _panelLanguage != currentLanguage;
    _themeUserScript = _buildThemeUserScript(currentIsDark);
    if (themeChanged || languageChanged) {
      unawaited(_syncAppearanceFromApp(rebuild: false));
    }
  }

  /// Disable service workers at document start to prevent installation from
  /// stalling page loads in a hidden, zero-sized Virtual Display WebView.
  static final UserScript _noSwScript = UserScript(
    source: WebPanelPageProbe.disableServiceWorker,
    injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
  );

  static final UserScript _coreSettingsSyncScript = UserScript(
    source: WebPanelCoreSettingsSyncScript.build(),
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

  static final UserScript _docklessLayoutScript = UserScript(
    source: WebPanelLayoutScript.buildDockless(proxyTab: true),
    injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
  );

  static final UserScript _flagFontScript = UserScript(
    source: WebPanelFlagFont.buildScript(),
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

    if (_webViewController == null) return;
    await _reapplyUserScripts();
    await _syncTheme(_isDark);
    if (languageChanged && _webViewReady) {
      if (mounted) setState(() => _webViewReady = false);
      await _webViewController!.reload();
    }
  }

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
    final bridge = _controllerBridge;
    if (_webViewController == null || bridge == null || _serverPort == 0) {
      return;
    }
    await _webViewController!.evaluateJavascript(
      source: WebPanelAuthScript.build(
        hostname: '127.0.0.1',
        port: _serverPort.toString(),
        secondaryPath: bridge.secondaryPath,
        dispatchEvents: true,
      ),
    );
  }

  /// Rebuild document-start scripts together so none are lost on reload.
  Future<void> _reapplyUserScripts() async {
    if (_webViewController == null) return;
    await _webViewController!.removeAllUserScripts();
    await _webViewController!.addUserScript(userScript: _noSwScript);
    await _webViewController!.addUserScript(
      userScript: _coreSettingsSyncScript,
    );
    await _webViewController!.addUserScript(
      userScript: _authStateCleanupScript,
    );
    if (_restoreUserScript != null) {
      await _webViewController!.addUserScript(userScript: _restoreUserScript!);
    }
    await _webViewController!.addUserScript(userScript: _nativeScrollScript);
    if (_tablet) {
      await _webViewController!.addUserScript(userScript: _tabletLayoutScript);
    }
    if (_connectionViewScript != null) {
      await _webViewController!
          .addUserScript(userScript: _connectionViewScript!);
    }
    if (_connectionUserScript != null) {
      await _webViewController!.addUserScript(
        userScript: _connectionUserScript!,
      );
    }
    if (_themeUserScript != null) {
      await _webViewController!.addUserScript(userScript: _themeUserScript!);
    }
    if (Platform.isIOS) {
      await _webViewController!.addUserScript(userScript: _flagFontScript);
    }
    if (widget.asTab) {
      await _webViewController!.addUserScript(
        userScript: _docklessLayoutScript,
      );
    }
  }

  UnmodifiableListView<UserScript> get _initialUserScripts {
    final scripts = <UserScript>[
      _noSwScript,
      _coreSettingsSyncScript,
      _authStateCleanupScript,
      if (_restoreUserScript != null) _restoreUserScript!,
      _nativeScrollScript,
      if (_tablet) _tabletLayoutScript,
      if (_connectionUserScript != null) _connectionUserScript!,
      if (_connectionViewScript != null) _connectionViewScript!,
      if (_themeUserScript != null) _themeUserScript!,
      if (Platform.isIOS) _flagFontScript,
      if (widget.asTab) _docklessLayoutScript,
    ];
    return UnmodifiableListView(scripts);
  }

  UserScript get _tabletLayoutScript => UserScript(
        source: WebPanelDeviceLayout.tablet(embedded: widget.asTab),
        injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
      );

  UserScript get _nativeScrollScript => UserScript(
        source:
            '${WebPanelLayoutScript.nativeInsets}\n${WebPanelScroll.buildScript()}'
            '${widget.asTab && AppPlatform.isIOS ? WebPanelScroll.nativeHistoryTransitions : ""}',
        injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
      );

  /// Restore saved storage before Vue initializes at document start.
  /// Base64 keeps JSON characters from changing the injected JavaScript.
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
        if (prefs.getString(_prefLocalStorage) != sanitized) {
          if (_currentDevice) {
            await prefs.setString(_prefLocalStorage, sanitized);
          }
        }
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

  Future<void> _startLocalServer() async {
    _panelLoad.begin();
    try {
      await _startLocalServerImpl();
    } catch (_) {
      if (mounted) _panelLoad.fail('面板启动失败，请重试');
    }
  }

  Future<void> _startLocalServerImpl() async {
    if (!_currentDevice) return;
    final generation = ++_serverGeneration;
    // Prepare the restore script before creating the WebView.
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
      _panelLoad.fail('请先在设置页填写 Clash 地址');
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
        await fileServer.start(
            origin: widget.asTab ? PanelOrigin.proxy : PanelOrigin.console);
        serverPort = fileServer.port;
      } else {
        assetServer = AssetHttpServer(
          WebPanelService.builtinAssetPath,
          controllerBridge: bridge,
        );
        await assetServer.start(
            origin: widget.asTab ? PanelOrigin.proxy : PanelOrigin.console);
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
    _controllerBridge = bridge;
    _serverPort = serverPort;

    _clashQuery = Uri(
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

    if (mounted) {
      setState(() {
        final route = _showingRules ? 'rules' : 'proxies';
        _targetUrl = 'http://127.0.0.1:$_serverPort/?$_clashQuery#/$route';
        _serverStarted = true;
      });
    }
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
    _panelLoad.removeListener(_handlePanelLoad);
    _panelLoad.dispose();
    WidgetsBinding.instance.removeObserver(this);
    if (widget.asTab) WebPanelSync.instance.unregister(owner: this);
    WebPanelSync.instance.unregisterWebView(this);
    ConnectionSettingsStore.instance
        .removeListener(_handleConnectionSettingsChanged);
    _saveLocalStorage();
    _assetServer?.close();
    _fileServer?.close();
    super.dispose();
  }

  void _handleConnectionSettingsChanged() {
    if (!_currentDevice) {
      _serverGeneration++;
      _webViewController = null;
      _assetServer?.close();
      _fileServer?.close();
      return;
    }
    final change = ConnectionSettingsStore.instance.lastChange;
    if (change == ConnectionSettingsChange.controller ||
        change == ConnectionSettingsChange.reset) {
      unawaited(_recoverPanel());
    }
  }

  Future<void> _activatePanelUpdate() async {
    if ((!widget.asTab || WebPanelSync.instance.proxyTabActive)) {
      await _restartLocalServer();
      return;
    }
    // Hidden WKWebViews may suspend JavaScript indefinitely. Retire the old
    // origin now and activate the installed resources when this page is shown.
    _serverGeneration++;
    _webViewController = null;
    _needsRecovery = true;
    await _assetServer?.close();
    await _fileServer?.close();
    _assetServer = null;
    _fileServer = null;
    _controllerBridge = null;
    if (mounted) {
      setState(() {
        _serverStarted = false;
        _webViewReady = false;
        _targetUrl = '';
      });
    }
  }

  Future<void> _restartLocalServer() {
    return _restarting ??=
        _restartAndWait().whenComplete(() => _restarting = null);
  }

  Future<void> _restartAndWait() async {
    _needsRecovery = false;
    await _saveLocalStorage()
        .timeout(const Duration(seconds: 2), onTimeout: () {});
    _serverGeneration++;
    _webViewController = null;
    await _assetServer?.close();
    await _fileServer?.close();
    _assetServer = null;
    _fileServer = null;
    _controllerBridge = null;
    _serverPort = 0;
    if (mounted) {
      setState(() {
        _serverStarted = false;
        _webViewReady = false;
        _targetUrl = '';
      });
      await _startLocalServer();
      await _panelLoad.waitUntilReady();
    }
  }

  Future<void> _reloadAfterImportedSettings() async {
    if (!mounted || _webViewController == null) return;
    await _buildRestoreScript();
    await _reapplyUserScripts();
    _panelLoad.begin();
    await _webViewController!.reload();
  }

  Future<bool> _consumeCoreSettingsImport() async {
    final controller = _webViewController;
    if (controller == null || _coreSettingsImportInProgress) return false;
    _coreSettingsImportInProgress = true;
    try {
      final value = await controller.evaluateJavascript(
        source: WebPanelCoreSettingsSyncScript.consumePending(),
      );
      if (value == null) return false;
      final raw = value is String ? value : value.toString();
      if (raw.isEmpty || raw == 'null') return false;

      ZashboardSettingsImportResult? imported;
      try {
        imported = await ZashboardSettingsImportService.instance.importSnapshot(
            raw,
            deviceId: _deviceId,
            expectedGeneration: _deviceId == null ? null : _deviceGeneration);
      } catch (error) {
        debugPrint('[ProxyPage] 核心设置导入失败: $error');
      }

      if (mounted && imported != null && imported.acceptedCount > 0) {
        _showImportSnack(
          '已从核心导入 ${imported.acceptedCount} 项配置，跳过 ${imported.skippedCount} 项冲突数据',
          success: true,
        );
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
      _resumePending = true;
      unawaited(_saveLocalStorage());
    }
    if (state == AppLifecycleState.resumed &&
        (!widget.asTab || WebPanelSync.instance.proxyTabActive)) {
      unawaited(_resumePanel());
    }
  }

  void _retireSuspendedPage() {
    // Drop the stale native view before awaiting storage or server cleanup.
    // Reuse saved preferences; suspended JavaScript may never return.
    _serverGeneration++;
    _webViewController = null;
    _needsRecovery = true;
    if (mounted) setState(() => _serverStarted = false);
    _panelLoad.suspend();
  }

  Future<void> _resumePanel() => _resuming ??= (() async {
        try {
          await _checkResumedPanel();
        } finally {
          _resuming = null;
        }
      })();

  Future<void> _checkResumedPanel() async {
    if (!_resumePending && !_needsRecovery) return;
    _resumePending = false;
    final controller = _webViewController;
    final bridge = _controllerBridge;
    if (_panelLoad.error == null &&
        _webViewReady &&
        controller != null &&
        bridge != null &&
        bridge.isCurrentConnection) {
      final healthy =
          await WebPanelPageProbe.canResume(controller, bridge.secondaryPath);
      if (!mounted ||
          controller != _webViewController ||
          bridge != _controllerBridge) {
        return;
      }
      if (healthy) {
        _needsRecovery = false;
        return;
      }
    }
    if (mounted) await _recoverPanel();
  }

  /// Persist a sanitized snapshot of the current WebView storage.
  Future<void> _saveLocalStorage() async {
    if (_webViewController == null) return;
    try {
      final result = await _webViewController!.evaluateJavascript(
        source: r"""
        (function() {
          const obj = {};
          for (let i = 0; i < localStorage.length; i++) {
            const k = localStorage.key(i);
            obj[k] = localStorage.getItem(k);
          }
          return JSON.stringify(obj);
        })()
      """,
      );
      if (result == null) return;
      final raw = result is String ? result : result.toString();
      if (raw.isEmpty || raw == 'null') return;
      final sanitized =
          await ZashboardSettingsImportService.instance.sanitizeSnapshot(raw);
      if (sanitized == null) return;
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString(_prefLocalStorage) != sanitized) {
        if (_currentDevice) await prefs.setString(_prefLocalStorage, sanitized);
      }
    } catch (e) {
      debugPrint('[ProxyPage] 保存 localStorage 失败: $e');
    }
  }

  /// Apply saved preferences to the existing page after the console closes.
  /// A healthy page can accept these changes without full navigation.
  Future<void> _reloadFromPrefs() async {
    if (_resumePending || _resuming != null) await _resumePanel();
    if (!mounted) return;
    if (_needsRecovery || _panelLoad.error != null) {
      await _recoverPanel();
      return;
    }
    if (_webViewController == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefLocalStorage);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final b64 = base64Encode(utf8.encode(raw));
      await _webViewController!.evaluateJavascript(
        source: """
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
        const d=JSON.parse(base64ToUtf8('$b64'));
        for(const [k,v] of Object.entries(d)){
          const value = typeof v === 'string' ? v : JSON.stringify(v);
          localStorage.setItem(k,value);
          window.dispatchEvent(new StorageEvent('storage', {
            key: k,
            newValue: value,
            storageArea: window.localStorage
          }));
        }
      }catch(e){}})();
      """,
      );
      final content = await ConnectionPanelPreferences.instance.load(
        tablet: _tablet,
        deviceId: _deviceId,
      );
      await _webViewController!.evaluateJavascript(
        source: ConnectionPanelPreferences.script(content, tablet: _tablet),
      );
      // Keep the next document load consistent with the live preferences.
      await _restoreConnectionStateInPage();
      await _buildRestoreScript();
      await _reapplyUserScripts();
      await _syncTheme(_isDark);
    } catch (e) {
      debugPrint('[ProxyPage] _reloadFromPrefs 失败: $e');
    }
  }

  Future<void> _syncTheme(bool isDark) async {
    if (_webViewController == null) return;
    await _webViewController!.evaluateJavascript(
      source: WebPanelScroll.buildScript(),
    );
    final language = AppLocaleController.instance.zashboardLanguage;
    await _webViewController!.evaluateJavascript(
      source: WebPanelAppearanceScript.build(
        isDark: isDark,
        language: language,
        dispatchEvents: true,
      ),
    );
  }

  /// Switch SPA hash routes without navigating to a new document.
  Future<void> _toggleView() async {
    final controller = _webViewController;
    if (controller == null || !_webViewReady) return;
    final hash = _showingRules ? '#/proxies' : '#/rules';
    try {
      await controller.evaluateJavascript(
        source: "window.location.hash = '$hash';",
      );
    } catch (_) {
      if (mounted && _isCurrentController(controller)) {
        unawaited(_recoverPanel());
      }
    }
  }

  void _syncPanelRoute(InAppWebViewController controller, WebUri? url) {
    if (!mounted || !widget.asTab || !_isCurrentController(controller)) return;
    if (url == null ||
        url.scheme != 'http' ||
        url.host != '127.0.0.1' ||
        url.port != _serverPort) {
      return;
    }
    final route = Uri.tryParse(url.fragment)?.path;
    if (route != '/rules' && route != '/proxies') return;
    final showingRules = route == '/rules';
    if (_showingRules != showingRules) {
      setState(() => _showingRules = showingRules);
    }
  }

  /// Route panel upgrade requests through the native update flow.
  void _injectInterceptor() {
    _webViewController?.evaluateJavascript(
      source: r"""
      (function() {
        if (window.__proxlyIntercepted) return;
        window.__proxlyIntercepted = true;
        const _orig = window.fetch;
        window.fetch = function(input, init) {
          const url = (typeof input === 'string' ? input : (input && input.url)) || '';
          const method = ((init && init.method) || 'GET').toUpperCase();
          if (method === 'POST' && url.includes('/upgrade/ui')) {
            return window.flutter_inappwebview.callHandler('nativeUpdatePanel')
              .then(function(result) {
                const status = result && result.ok === false ? 409 : 200;
                return new Response(JSON.stringify(result || {}), { status: status,
                  headers: { 'Content-Type': 'application/json' } });
              })
              .catch(function(error) {
                return new Response(JSON.stringify({ ok: false, error: String(error) }), {
                  status: 500,
                  headers: { 'Content-Type': 'application/json' }
                });
              });
          }
          return _orig.apply(this, arguments);
        };
      })();
    """,
    );
  }

  Future<void> _chooseSettingsImport() async {
    if (_importingSettings || !_webViewReady) return;
    setState(() => _importingSettings = true);
    final generation = _serverGeneration;
    try {
      final source = await AppPopup.sheet<ZashboardImportSource>(
          context: context, builder: (_) => const ZashboardImportSheet());
      if (!mounted || source == null || generation != _serverGeneration) return;
      if (source == ZashboardImportSource.file) {
        await _importZashboardConfig();
      } else {
        final bridge = _controllerBridge;
        if (bridge == null) return;
        final raw = await ZashboardCoreSettings.read(Uri.parse(
            'http://127.0.0.1:$_serverPort${bridge.secondaryPath}/storage/zashboard'));
        if (!mounted || generation != _serverGeneration) return;
        final confirmed = await AppPopup.dialog<bool>(
            context: context,
            builder: (context) => AppDialog(
                  title: Text(tr('从内核导入')),
                  content: Text(tr('将合并内核中保存的 Zashboard 配置，覆盖同名面板设置。')),
                  actions: [
                    AppActionButton(
                        variant: AppButtonVariant.text,
                        onPressed: () => AppPopup.close(context, false),
                        child: Text(tr('取消'))),
                    AppActionButton(
                        onPressed: () => AppPopup.close(context, true),
                        child: Text(tr('导入配置'))),
                  ],
                ));
        if (confirmed == true && mounted && generation == _serverGeneration) {
          await _applyImportedSettings(raw);
        }
      }
    } catch (error) {
      _showImportSnack(
          error is FormatException ? error.message : '导入失败，请检查连接或文件格式后重试。',
          success: false);
    } finally {
      if (mounted) setState(() => _importingSettings = false);
    }
  }

  /// Imports data only; a .js extension never grants permission to execute code.
  Future<void> _importZashboardConfig() async {
    final generation = _serverGeneration;
    String raw;
    Map<dynamic, dynamic> decoded;
    try {
      final bytes = await TransferCache.pick(
          () => FilePicker.platform.pickFiles(
              type: FileType.custom,
              allowedExtensions: ['json', 'js'],
              withReadStream: true),
          _readBoundedConfigFile);
      if (bytes == null) return;
      raw = const Utf8Codec().decode(bytes);
      final value = jsonDecode(raw);
      if (value is! Map) {
        _showImportSnack('格式错误：不是有效的配置文件', success: false);
        return;
      }
      decoded = value;
      ZashboardConfigValidator.validateStructure(decoded);
    } on FormatException catch (error) {
      _showImportSnack(error.message, success: false);
      return;
    } catch (_) {
      _showImportSnack('解析失败：文件内容不是合法 JSON', success: false);
      return;
    }

    if (!mounted || generation != _serverGeneration) return;
    if (_webViewController == null) {
      _showImportSnack('面板尚未加载，请稍后再试', success: false);
      return;
    }

    await _applyImportedSettings(raw);
  }

  Future<void> _applyImportedSettings(String raw) async {
    // Both sources share the same secret filtering and managed preferences.
    final sanitized = await ZashboardSettingsImportService.instance
        .importSnapshot(raw,
            deviceId: _deviceId,
            expectedGeneration: _deviceId == null ? null : _deviceGeneration);
    if (sanitized == null) {
      _showImportSnack('格式错误：不是有效的配置文件', success: false);
      return;
    }
    if (sanitized.acceptedCount == 0) {
      _showImportSnack('没有可导入的非冲突配置', success: false);
      return;
    }
    // Rebuild scripts so imported preferences precede Vue initialization.
    await _buildRestoreScript();
    await _reapplyUserScripts();

    if (!mounted) return;
    _showImportSnack(
      '已导入 ${sanitized.acceptedCount} 项配置，跳过 ${sanitized.skippedCount} 项冲突数据',
      success: true,
    );

    // Refresh registered panels so they share the imported preferences.
    final reloadResult = await WebPanelSync.instance.reloadAllWebViews();
    if (mounted && !reloadResult.succeeded) {
      _showImportSnack(
        '配置已导入，但有 ${reloadResult.failed} 个页面未能立即刷新',
        success: false,
      );
    }
  }

  Future<Uint8List> _readBoundedConfigFile(PlatformFile file) async {
    Stream<List<int>>? stream = file.readStream;
    if (stream == null && file.path != null) {
      stream = File(file.path!).openRead();
    }
    if (stream == null && file.bytes != null) {
      stream = Stream.value(file.bytes!);
    }
    if (stream == null) {
      throw const FormatException('读取文件失败');
    }
    return ZashboardConfigValidator.readBounded(
      stream,
      reportedSize: file.size,
    );
  }

  void _showImportSnack(String msg, {required bool success}) {
    if (!mounted) return;
    AppFeedback.showSnackBar(
      context,
      tr(msg),
      tone: success ? AppFeedbackTone.success : AppFeedbackTone.error,
    );
  }

  Future<bool> _confirmNativeUpdate() async {
    final confirmed = await AppPopup.dialog<bool>(
      context: context,
      builder: (dialogContext) => AppDialog(
        title: Text(tr('确认更新 Zashboard？')),
        content: Text(
          tr(
            AppPlatform.isIOS
                ? 'Zashboard 是内置 Web 控制面板。新版可能影响页面适配，更新后将重新加载面板。'
                : 'Zashboard 是内置 Web 控制面板。新版可能调整页面结构，影响代理页和连接页的适配效果。更新完成后 Proxly 会自动重启以加载新面板。',
          ),
        ),
        actions: [
          AppActionButton(
            variant: AppButtonVariant.text,
            onPressed: () => AppPopup.close(dialogContext, false),
            child: Text(tr('取消')),
          ),
          AppActionButton(
            onPressed: () => AppPopup.close(dialogContext, true),
            child: Text(tr('继续更新')),
          ),
        ],
      ),
    );
    return confirmed ?? false;
  }

  Future<Map<String, Object?>> _performNativeUpdate() async {
    if (_updating) return {'ok': false, 'reason': 'busy'};
    final session = WebPanelUpdateSession.instance;
    setState(() {
      _updating = true;
      _updateProgress = 0;
      _updateMessage = '正在检查最新版本…';
      _updateFailed = false;
    });

    try {
      final info = session.availableInfo ?? await session.check();
      if (!mounted) return {'ok': false, 'cancelled': true};
      if (info == null) {
        final currentVersion = await WebPanelService.getActiveVersion();
        setState(() {
          _updateMessage = '当前已是最新版本 $currentVersion';
        });
        _showImportSnack('当前已是最新版本 $currentVersion', success: true);
        return {'ok': true, 'upToDate': true, 'version': currentVersion};
      }
      setState(() => _updating = false);
      final confirmed =
          session.activationPending || await _confirmNativeUpdate();
      if (!confirmed || !mounted) return {'ok': false, 'cancelled': true};
      await _saveLocalStorage();

      void syncProgress() {
        if (!mounted) return;
        setState(() {
          _updating = session.busy;
          _updateProgress = session.progress;
          _updateMessage = session.message ?? '';
          _updateFailed = session.phase == WebPanelUpdatePhase.failed;
        });
      }

      session.addListener(syncProgress);
      try {
        await session.install();
      } finally {
        session.removeListener(syncProgress);
      }
      return {
        'ok': true,
        'restarting': AppPlatform.supportsApkUpdates,
        'version': info.tag
      };
    } catch (e) {
      if (!mounted) return {'ok': false, 'error': e.toString()};
      setState(() {
        _updating = false;
        _updateFailed = true;
        _updateMessage = '更新失败：$e';
      });
      Future.delayed(const Duration(seconds: 4), () {
        if (mounted) setState(() => _updateFailed = false);
      });
      return {'ok': false, 'error': e.toString()};
    } finally {
      if (mounted && !WebPanelUpdateSession.instance.busy) {
        setState(() => _updating = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    AppLocaleScope.watch(context);
    final palette = AppPalette.of(context);
    final bgColor = palette.pageBackground;
    final textColor = palette.textPrimary;
    final dividerColor = palette.border;

    final scaffold = Scaffold(
      backgroundColor: bgColor,
      appBar: AppBar(
        backgroundColor: bgColor,
        elevation: 0,
        scrolledUnderElevation: 0,
        automaticallyImplyLeading: false,
        leading: widget.asTab
            ? AppIconButton(
                tooltip: tr(_showingRules ? '代理' : '规则'),
                onPressed: _webViewReady ? _toggleView : null,
                icon: SvgPicture.asset(
                  _showingRules
                      ? 'assets/icons/globe-alt.svg'
                      : 'assets/icons/swatch.svg',
                  width: 22,
                  height: 22,
                  colorFilter: ColorFilter.mode(textColor, BlendMode.srcIn),
                ),
              )
            : AppIconButton(
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                icon: Icon(Icons.arrow_back_rounded, color: textColor),
                onPressed: () async {
                  await _saveLocalStorage();
                  if (!context.mounted) return;
                  Navigator.of(context).pop();
                },
              ),
        title: Text(
          tr(widget.asTab ? (_showingRules ? '规则' : '代理') : '控制台'),
          style: TextStyle(
            color: textColor,
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
        ),
        centerTitle: true,
        actions: [
          AppIconButton(
            loading: _importingSettings,
            icon:
                Icon(Icons.file_download_outlined, color: textColor, size: 22),
            tooltip: tr('导入配置'),
            onPressed: _webViewReady ? _chooseSettingsImport : null,
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(0.5),
          child: Container(height: 0.5, color: dividerColor),
        ),
      ),
      body: SafeArea(
        top: false,
        bottom: !widget.asTab,
        child: Stack(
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
                  userAgent:
                      _tablet ? WebPanelDeviceLayout.desktopUserAgent : null,
                  disableHorizontalScroll: !_tablet,
                  allowsBackForwardNavigationGestures: AppPlatform.isIOS,
                  overScrollMode: OverScrollMode.NEVER,
                  disallowOverScroll: true,
                  mixedContentMode: MixedContentMode.MIXED_CONTENT_NEVER_ALLOW,
                  useShouldOverrideUrlLoading: true,
                  // Use Virtual Display to reduce composition overhead.
                  useHybridComposition: false,
                  hardwareAcceleration: true,
                  // Disable unused features to reduce background work.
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
                  _webViewController = c;
                  ConnectionPanelPreferences.instance.bind(
                    c,
                    tablet: _tablet,
                    deviceId: _deviceId,
                    port: _serverPort,
                    isCurrent: () => mounted && _isCurrentController(c),
                  );
                  c.addJavaScriptHandler(
                    handlerName: 'nativeUpdatePanel',
                    callback: (_) async => _isCurrentController(c)
                        ? _performNativeUpdate()
                        : {'ok': false, 'reason': 'retired'},
                  );
                },
                // Hash navigation and WebKit back gestures do not necessarily
                // trigger onLoadStop. The native header follows actual history.
                onUpdateVisitedHistory: (controller, url, _) =>
                    _syncPanelRoute(controller, url),
                onWebContentProcessDidTerminate: (controller) {
                  if (!_isCurrentController(controller)) return;
                  _retireSuspendedPage();
                  if (_resumeState.foreground &&
                      (!widget.asTab || WebPanelSync.instance.proxyTabActive)) {
                    unawaited(_recoverPanel());
                  }
                },
                onReceivedError: (controller, request, error) {
                  if (_isCurrentController(controller) &&
                      request.isForMainFrame == true) {
                    _panelLoad.fail('面板加载失败 (${error.type})，请重试');
                  }
                },
                onReceivedHttpError: (controller, request, response) {
                  if (_isCurrentController(controller) &&
                      request.isForMainFrame == true) {
                    _panelLoad.fail('面板加载失败 (HTTP ${response.statusCode})，请重试');
                  }
                },
                onLoadStart: (controller, url) {
                  if (_isCurrentController(controller)) {
                    _panelLoad.navigationStarted();
                  }
                },
                onLoadStop: (controller, url) async {
                  _syncPanelRoute(controller, url);
                  if (!_isCurrentController(controller) ||
                      !mounted ||
                      _panelLoad.error != null) {
                    return;
                  }
                  try {
                    await _syncTheme(_isDark);
                    _injectInterceptor();
                    if (await _consumeCoreSettingsImport()) return;
                    if (mounted &&
                        _isCurrentController(controller) &&
                        _panelLoad.error == null) {
                      await WebPanelPageProbe.waitUntilReady(
                        controller,
                        _controllerBridge!.secondaryPath,
                      );
                      if (!mounted ||
                          !_isCurrentController(controller) ||
                          _panelLoad.error != null) {
                        return;
                      }
                      _panelLoad.succeed();
                    }
                  } catch (error) {
                    if (mounted && _isCurrentController(controller)) {
                      _panelLoad.fail(error is StateError
                          ? error.message.toString()
                          : '面板初始化失败，请重试');
                    }
                  }
                },
                onJsAlert: (_, __) async =>
                    JsAlertResponse(handledByClient: true),
              ),
            Positioned.fill(
              child: PanelConnectionGate(
                isActive: () =>
                    !widget.asTab || WebPanelSync.instance.proxyTabActive,
                onRetry: _recoverPanel,
                onUnavailable: () => _needsRecovery = true,
                child: IgnorePointer(
                  ignoring: _webViewReady,
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 260),
                    switchInCurve: Curves.easeOut,
                    switchOutCurve: Curves.easeOut,
                    child: _webViewReady
                        ? const SizedBox.shrink(
                            key: ValueKey('proxy_panel_ready'))
                        : _panelLoad.error != null
                            ? PanelErrorView(
                                message: _panelLoad.error!,
                                isActive: () =>
                                    !widget.asTab ||
                                    WebPanelSync.instance.proxyTabActive,
                                onRetry: _recoverPanel)
                            : _LoadingOverlay(
                                isDark: _isDark, bgColor: bgColor),
                  ),
                ),
              ),
            ),
            if (_updating)
              Positioned(
                bottom: 24,
                left: 20,
                right: 20,
                child: Material(
                  elevation: 6,
                  borderRadius: BorderRadius.circular(14),
                  color: palette.surface,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 14,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tr(_updateMessage),
                          style: TextStyle(
                            fontSize: 13,
                            color: palette.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 10),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: _updateProgress,
                            backgroundColor: palette.inputBackground,
                            valueColor: AlwaysStoppedAnimation(
                              Theme.of(context).colorScheme.primary,
                            ),
                            minHeight: 5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            if (_updateFailed)
              Positioned(
                bottom: 24,
                left: 20,
                right: 20,
                child: Material(
                  elevation: 4,
                  borderRadius: BorderRadius.circular(12),
                  color: palette.error,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    child: Text(
                      tr(_updateMessage),
                      style: const TextStyle(fontSize: 13, color: Colors.white),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );

    // Wait for console storage to persist before popping the route so the
    // returning home page does not reload stale preferences.
    if (!widget.asTab) {
      return PopScope(
        canPop: AppPlatform.isIOS,
        onPopInvokedWithResult: (bool didPop, Object? result) {
          if (didPop) return;
          _saveLocalStorage().then((_) {
            if (!context.mounted) return;
            Navigator.of(context).pop();
          });
        },
        child: scaffold,
      );
    }
    return scaffold;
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
