import 'dart:async';

import '../widgets/app_buttons.dart';
import '../l10n/app_locale.dart';
import '../core/proxy_backends/passwall_adapter.dart';

import 'package:flutter/material.dart';
import '../features/panels/controller_logs_page.dart';
import '../features/panels/native_rules_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/app_secure_storage.dart';
import '../services/clash_data_hub.dart';
import '../services/connection_settings_store.dart';
import '../services/clash_host_validator.dart';
import '../services/clash_service.dart';
import '../services/connection_feedback.dart';
import '../services/controller_connection_state.dart';
import '../services/router_tool.dart';
import '../services/router_detection_service.dart';
import '../services/web_panel_service.dart';
import '../theme/app_theme.dart';
import '../features/appearance/appearance_page.dart';
import '../widgets/adaptive_ui.dart';
import '../widgets/app_feedback.dart';
import '../widgets/app_popup.dart';
import '../widgets/controller_form_fields.dart';
import 'about_page.dart';
import 'developer_options_page.dart';
import 'device_management_page.dart';
import '../main.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, this.detectionService, this.active = true});
  final RouterDetectionService? detectionService;
  final bool active;
  @override
  State<SettingsPage> createState() => SettingsPageState();
}

class SettingsPageState extends State<SettingsPage>
    with TransientFeedbackStateMixin<SettingsPage> {
  final _deviceNameController = TextEditingController();
  final _hostController = TextEditingController();
  final _controllerPort = TextEditingController();
  final _tokenController = TextEditingController();
  final _sshPasswordController = TextEditingController();
  final _sshPortController = TextEditingController(text: '22');
  late final _fields = [
    _deviceNameController,
    _hostController,
    _controllerPort,
    _tokenController,
    _sshPasswordController,
    _sshPortController,
  ];
  late Map<TextEditingController, String> _savedFields = {
    for (final field in _fields) field: field.text,
  };
  RouterTool _savedRouterTool = RouterTool.generic;
  ProxyCore _savedCore = ProxyCore.unknown;
  RouterTool? _backendChoice;
  bool get _passWall => (_backendChoice ?? _routerTool) == RouterTool.passWall;
  bool _testing = false;
  int _testRevision = 0;
  int _settingsRevision = 0;
  RouterTool _routerTool = RouterTool.generic;
  ProxyCore _core = ProxyCore.unknown;
  String? _detectedInput;

  String get _detectionInput => [
        _hostController.text,
        _controllerPort.text,
        _tokenController.text,
        _sshPortController.text,
        _sshPasswordController.text,
      ].join("\u0000");
  bool _saving = false;
  bool _controllerExpanded = false;
  bool _switchingDevice = false;
  Future<void>? _settingsReload;
  bool _updatingControllerValues = false;
  bool _settingsLoadFailed = false;
  bool _hasLoadedSettings = false;
  String? _testResult;
  bool _testSuccess = false;

  @override
  void initState() {
    super.initState();
    ConnectionSettingsStore.instance.addListener(_handleSettingsChanged);
    _hostController.addListener(_clearTestResultOnInput);
    _controllerPort.addListener(_clearTestResultOnInput);
    _tokenController.addListener(_clearTestResultOnInput);
    _sshPortController.addListener(_clearTestResultOnInput);
    _sshPasswordController.addListener(_clearTestResultOnInput);
    final store = ConnectionSettingsStore.instance;
    if (store.loadedSettings case final settings?) {
      _applyLoadedSettings(settings, store.activeDevice?.name);
    } else {
      unawaited(_loadSettings());
    }
  }

  @override
  void didUpdateWidget(covariant SettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active && !widget.active) {
      _testRevision++;
      _testing = false;
      _restoreSavedController();
    }
  }

  void _handleSettingsChanged() {
    if (ConnectionSettingsStore.instance.lastChange ==
        ConnectionSettingsChange.routerIdentity) {
      unawaited(_syncRouterIdentity());
    } else {
      final reload = _loadSettings();
      _settingsReload = reload;
      unawaited(reload);
    }
  }

  Future<void> _syncRouterIdentity() async {
    final store = ConnectionSettingsStore.instance;
    final revision = store.revision;
    try {
      final settings = await store.load();
      if (!mounted || store.revision != revision) return;
      setState(() {
        _savedRouterTool = settings.routerTool;
        _savedCore = settings.core;
        if (_detectedInput == _detectionInput) {
          _routerTool = _savedRouterTool;
          _core = _savedCore;
        }
      });
    } catch (_) {
      // Keep the current form if credentials are temporarily unavailable.
    }
  }

  void _clearTestResultOnInput() {
    if (_updatingControllerValues) return;
    if (_detectedInput != null && _detectedInput != _detectionInput) {
      setState(() {
        _detectedInput = null;
        _routerTool = RouterTool.generic;
        _core = ProxyCore.unknown;
      });
    }
    if (_testResult == null) return;
    cancelFeedbackClear('connection_test');
    setState(() => _testResult = null);
  }

  void _setTestResult(String message, {required bool success}) {
    if (!mounted) return;
    setState(() {
      _testSuccess = success;
      _testResult = message;
    });
    scheduleFeedbackClear(
      'connection_test',
      isError: !success,
      clear: () => setState(() => _testResult = null),
    );
  }

  bool get hasUnsavedChanges =>
      !_saving &&
      _hasLoadedSettings &&
      ((_backendChoice != null && _backendChoice != _savedRouterTool) ||
          _savedFields.entries.any((e) => e.key.text != e.value));

  void _restoreSavedController() {
    cancelFeedbackClear('connection_test');
    _updatingControllerValues = true;
    for (final entry in _savedFields.entries) {
      if (entry.key.text != entry.value) entry.key.text = entry.value;
    }
    _updatingControllerValues = false;
    _backendChoice = null;
    _routerTool = _savedRouterTool;
    _core = _savedCore;
    _detectedInput = _detectionInput;
    _testResult = null;
  }

  Future<void> _loadSettings() async {
    final revision = ++_settingsRevision;
    final store = ConnectionSettingsStore.instance;
    try {
      final settings = await store.load();
      if (!mounted || revision != _settingsRevision) return;
      setState(() => _applyLoadedSettings(settings, store.activeDevice?.name));
    } catch (_) {
      if (mounted && revision == _settingsRevision) {
        setState(() => _settingsLoadFailed = true);
      }
    }
  }

  void _applyLoadedSettings(ConnectionSettings settings, String? deviceName) {
    final endpoint = ClashHostValidator.parseEndpoint(settings.host);
    _hasLoadedSettings = true;
    _settingsLoadFailed = false;
    _savedRouterTool = settings.routerTool;
    _savedCore = settings.core;
    _savedFields = {
      _deviceNameController: deviceName ?? '',
      _hostController: endpoint?.hostname ?? '',
      _controllerPort: endpoint?.portText ?? '',
      _tokenController:
          ConnectionSettingsStore.instance.isDemo ? '' : settings.token,
      _sshPasswordController:
          ConnectionSettingsStore.instance.isDemo ? '' : settings.sshPassword,
      _sshPortController: settings.sshPort.toString(),
    };
    _restoreSavedController();
  }

  Future<void> _setTheme(ThemeMode mode) async {
    final prefs = await SharedPreferences.getInstance();
    final str = mode == ThemeMode.light
        ? 'light'
        : mode == ThemeMode.dark
            ? 'dark'
            : 'system';
    if (!await prefs.setString('theme_mode', str)) {
      throw StateError('Theme mode write failed');
    }
    if (mounted) ProxlyApp.setThemeModeOf(context, mode);
  }

  Future<void> _saveSettings() async {
    if (_testing || _saving || _switchingDevice) return;
    if (_settingsLoadFailed) {
      await _loadSettings();
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    final endpoint = ClashHostValidator.connectionEndpoint(
        _hostController.text, _controllerPort.text,
        sshOnly: _passWall, savedPort: _savedFields[_controllerPort]);
    if (endpoint.error case final error?) {
      AppFeedback.showSnackBar(context, error, tone: AppFeedbackTone.error);
      return;
    }
    final sshPort = ConnectionSettings.parseSshPort(_sshPortController.text);
    if (sshPort == null) {
      AppFeedback.showSnackBar(
        context,
        tr('SSH 端口必须为 1–65535 之间的整数'),
        tone: AppFeedbackTone.error,
      );
      return;
    }
    final backendChanged =
        _backendChoice != null && _backendChoice != _savedRouterTool;
    setState(() => _saving = true);
    try {
      await ConnectionSettingsStore.instance.saveController(
        host: endpoint.address,
        deviceName: ConnectionSettingsStore.instance.activeDevice != null ||
                _deviceNameController.text.trim().isNotEmpty
            ? _deviceNameController.text
            : null,
        token: _tokenController.text.trim(),
        sshPassword: _sshPasswordController.text,
        sshPort: sshPort,
        routerTool: _backendChoice ?? _routerTool,
        core: _passWall ? ProxyCore.unknown : _core,
        routerToolConfirmed: _backendChoice != null,
        temporaryBackendSelection: backendChanged,
        routerSelectionPending:
            _backendChoice == null && _routerTool == RouterTool.generic,
      );
      await _settingsReload;
      await ClashService.instance.loadConfig();
      ClashDataHub.instance.resetBaseline(clearSnapshot: true);
      await Future.wait([
        WebPanelSync.instance.reload(),
        WebPanelSync.instance.reloadConnections(force: true),
      ]);
      if (mounted) {
        AppFeedback.showSnackBar(
          context,
          tr(backendChanged ? '已临时切换代理后端，下次冷启动或后台满 5 分钟返回后将重新识别' : '设置已保存'),
          tone: AppFeedbackTone.success,
        );
      }
    } on ArgumentError {
      if (mounted) {
        AppFeedback.showSnackBar(context, tr('设备名称已使用'),
            tone: AppFeedbackTone.error);
      }
    } catch (e) {
      if (mounted) {
        AppFeedback.showSnackBar(
          context,
          tr('保存失败：$e'),
          tone: AppFeedbackTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _testConnection() async {
    if (_testing || _saving || _switchingDevice) return;
    if (ConnectionSettings.parseSshPort(_sshPortController.text) == null) {
      _setTestResult('SSH 端口必须为 1–65535 之间的整数', success: false);
      return;
    }
    final endpoint = ClashHostValidator.connectionEndpoint(
        _hostController.text, _controllerPort.text,
        sshOnly: _passWall, savedPort: _savedFields[_controllerPort]);
    if (endpoint.error case final error?) {
      _setTestResult(error, success: false);
      return;
    }
    cancelFeedbackClear('connection_test');
    setState(() {
      _testing = true;
      _testResult = null;
    });
    final input = _detectionInput;
    final passWall = _passWall;
    final revision = ++_testRevision;
    try {
      if (passWall) {
        await const PassWallAdapter().inspect(ConnectionSettings(
          host: endpoint.address,
          token: '',
          sshPassword: _sshPasswordController.text,
          sshPort: ConnectionSettings.parseSshPort(_sshPortController.text)!,
        ));
      } else {
        await (widget.detectionService ?? RouterDetectionService()).detect(
          host: endpoint.address,
          token: ConnectionSettingsStore.instance.isDemo
              ? (await ConnectionSettingsStore.instance.load()).token
              : _tokenController.text.trim(),
          sshPassword: '',
          sshPort:
              ConnectionSettings.parseSshPort(_sshPortController.text) ?? 22,
        );
      }
      if (!mounted ||
          revision != _testRevision ||
          input != _detectionInput ||
          passWall != _passWall) {
        return;
      }
      _setTestResult('连接正常', success: true);
    } catch (error) {
      if (mounted &&
          revision == _testRevision &&
          input == _detectionInput &&
          passWall == _passWall) {
        _setTestResult(
            passWall
                ? PassWallAdapter.failureMessage(error)
                : ConnectionFeedback.testFailure(error),
            success: false);
      }
    } finally {
      if (mounted && revision == _testRevision) {
        setState(() => _testing = false);
      }
    }
  }

  Future<void> _chooseBackend() async {
    final store = ConnectionSettingsStore.instance;
    final generation = store.deviceGeneration;
    final selected = await showControllerBackendPicker(
        context, _backendChoice ?? _routerTool);
    if (!mounted ||
        !widget.active ||
        selected == null ||
        store.deviceGeneration != generation) {
      return;
    }
    setState(() => _backendChoice = selected);
  }

  Future<void> _openDeviceSwitcher() async {
    if (_saving || _testing || _switchingDevice) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final store = ConnectionSettingsStore.instance;
    setState(() => _switchingDevice = true);
    try {
      final selected = await AppPopup.sheet<DeviceProfile>(
        context: context,
        builder: (_) => const DeviceManagementSheet(),
      );
      if (!mounted ||
          selected == null ||
          selected.id == store.activeDevice?.id) {
        return;
      }

      if (!store.canSwitchDevice) {
        _showSwitchError('远端操作完成后可切换设备。');
        return;
      }
      await store.switchDevice(selected.id);
      await _settingsReload;
    } on SecureStorageUnavailableException {
      _showSwitchError('无法读取目标设备的凭据，请解锁后重试。');
    } catch (_) {
      _showSwitchError('无法切换设备，请稍后重试。');
    } finally {
      if (mounted) setState(() => _switchingDevice = false);
    }
  }

  void _showSwitchError(String message) {
    if (mounted) {
      AppFeedback.showSnackBar(context, tr(message),
          tone: AppFeedbackTone.error);
    }
  }

  void _toggleController() {
    if (_controllerExpanded) FocusScope.of(context).unfocus();
    setState(() => _controllerExpanded = !_controllerExpanded);
  }

  Widget _controllerStatus(AppPalette palette) {
    final connection = ControllerConnectionState.instance;
    return ListenableBuilder(
      listenable: connection,
      builder: (context, _) {
        final phase = connection.phase;
        final message = switch (phase) {
          ControllerConnectionPhase.unknown => '检查中…',
          ControllerConnectionPhase.online => '已连接',
          ControllerConnectionPhase.offline => '设备离线',
          ControllerConnectionPhase.unauthorized => '请检查控制器密钥。',
          ControllerConnectionPhase.restarting => '重启中',
        };
        final failed = phase == ControllerConnectionPhase.offline ||
            phase == ControllerConnectionPhase.unauthorized;
        return Semantics(
          liveRegion: true,
          child: Text(
            tr(message),
            style: TextStyle(
              fontSize: 12,
              color: failed ? palette.error : palette.textSecondary,
            ),
          ),
        );
      },
    );
  }

  Widget _controllerHeading(AppPalette palette) {
    final device = ConnectionSettingsStore.instance.activeDevice;
    final showSummary = !_controllerExpanded && device != null;
    final title = showSummary ? device.name : tr(_passWall ? '设备设置' : '控制器设置');
    final summary = device == null
        ? ''
        : '${ClashHostValidator.parseEndpoint(device.host)?.hostname ?? device.host}'
            ' · ${tr(device.routerTool.label)}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: palette.textPrimary)),
        if (showSummary) ...[
          const SizedBox(height: 3),
          Text(summary,
              key: const ValueKey('settings_controller_summary'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: palette.textSecondary)),
        ] else if (device != null)
          _controllerStatus(palette),
      ],
    );
  }

  Widget _controllerReveal({required Widget child}) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: _controllerExpanded ? 1 : 0),
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 280),
      curve: Curves.easeInOutCubic,
      child: child,
      builder: (context, progress, child) {
        if (progress == 0) return const SizedBox.shrink();
        return ClipRect(
          child: Align(
            alignment: Alignment.topCenter,
            heightFactor: progress,
            child: ExcludeSemantics(
              excluding: !_controllerExpanded || progress < 1,
              child: IgnorePointer(
                ignoring: !_controllerExpanded || progress < 1,
                child: child,
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  void dispose() {
    ConnectionSettingsStore.instance.removeListener(_handleSettingsChanged);
    _hostController.removeListener(_clearTestResultOnInput);
    _controllerPort.removeListener(_clearTestResultOnInput);
    _tokenController.removeListener(_clearTestResultOnInput);
    _sshPortController.removeListener(_clearTestResultOnInput);
    _sshPasswordController.removeListener(_clearTestResultOnInput);
    disposeTransientFeedback();
    _deviceNameController.dispose();
    _hostController.dispose();
    _controllerPort.dispose();
    _tokenController.dispose();
    _sshPasswordController.dispose();
    _sshPortController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    AppLocaleScope.watch(context);
    final palette = AppPalette.of(context);
    final cardBg = palette.surface;
    final bgColor = palette.pageBackground;
    final dividerColor = palette.border;

    return Scaffold(
      backgroundColor: bgColor,
      appBar: AppBar(
        backgroundColor: bgColor,
        elevation: 0,
        scrolledUnderElevation: 0,
        automaticallyImplyLeading: false,
        title: Text(
          tr('设置'),
          style: AppControlLayout.pageTitle,
        ),
        centerTitle: true,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(0.5),
          child: Container(height: 0.5, color: dividerColor),
        ),
      ),
      body: GestureDetector(
        // Clear the focused field from the route's focus history.
        onTap: () => FocusScope.of(context).focusedChild?.unfocus(),
        child: AdaptiveContent(
          child: SingleChildScrollView(
            padding: AdaptiveScrollPadding.page(context, top: 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  key: const ValueKey('settings_connection_card'),
                  decoration: AppControlLayout.group(cardBg),
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: AppInkWell(
                              onTap: _toggleController,
                              child: _controllerHeading(palette),
                            ),
                          ),
                          const SizedBox(width: 8),
                          AppActionButton(
                            variant: AppButtonVariant.text,
                            key: const ValueKey('settings_switch_device'),
                            onPressed: _saving || _testing || _switchingDevice
                                ? null
                                : _openDeviceSwitcher,
                            child: Text(tr('切换')),
                          ),
                          AppIconButton(
                            key: const ValueKey('settings_controller_expand'),
                            tooltip:
                                tr(_controllerExpanded ? '折叠控制器设置' : '展开控制器设置'),
                            icon: Icon(_controllerExpanded
                                ? Icons.expand_less
                                : Icons.expand_more),
                            onPressed: _toggleController,
                          ),
                        ],
                      ),
                      _controllerReveal(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const SizedBox(height: 16),
                            if (_settingsLoadFailed) ...[
                              Text(tr('凭据暂时不可用，请解锁设备后重试。已保存的配置未被删除。')),
                              AppActionButton(
                                variant: AppButtonVariant.text,
                                onPressed: _loadSettings,
                                child: Text(tr('重试')),
                              ),
                            ] else if (!_hasLoadedSettings)
                              const LinearProgressIndicator(),
                            if (_hasLoadedSettings && !_settingsLoadFailed) ...[
                              ControllerFormFields(
                                name: _deviceNameController,
                                address: _hostController,
                                port: _controllerPort,
                                secret: _tokenController,
                                sshPort: _sshPortController,
                                sshSecret: _sshPasswordController,
                                backend: _backendChoice ?? _routerTool,
                                backendEdited: _backendChoice != null &&
                                    _backendChoice != _savedRouterTool,
                                onChooseBackend: _chooseBackend,
                                enabled: !_saving &&
                                    !_switchingDevice &&
                                    !ConnectionSettingsStore.instance.isDemo,
                                fillControllerDefaultsOnBlur: widget.active,
                                editedFields: {
                                  for (final entry in _savedFields.entries)
                                    if (entry.key.text != entry.value)
                                      entry.key,
                                },
                                onChanged: (_) => setState(() {}),
                              ),
                              ControllerFormActions(
                                onTest:
                                    _switchingDevice ? null : _testConnection,
                                testing: _testing,
                                result: _testResult,
                                success: _testSuccess,
                                onSave: _saveSettings,
                                saving: _saving,
                                saveEnabled: !_switchingDevice &&
                                    !ConnectionSettingsStore.instance.isDemo,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                if (ConnectionSettingsStore.instance.activeDevice
                    case final device?) ...[
                  if (device.routerTool.supportsWebPanels &&
                      !device.isDemo) ...[
                    const SizedBox(height: 12),
                    _NavRow(
                      icon: Icons.rule_rounded,
                      title: tr('规则列表'),
                      cardBg: cardBg,
                      onTap: () {
                        FocusScope.of(context).unfocus();
                        Navigator.of(context).push(MaterialPageRoute<void>(
                          builder: (_) => const NativeRulesPage(),
                        ));
                      },
                    ),
                  ],
                  if (device.routerTool.supportsClashApi && !device.isDemo) ...[
                    const SizedBox(height: 12),
                    _NavRow(
                      icon: Icons.article_outlined,
                      title: tr('控制器日志'),
                      cardBg: cardBg,
                      onTap: () {
                        FocusScope.of(context).unfocus();
                        Navigator.of(context).push(MaterialPageRoute<void>(
                          builder: (_) => const ControllerLogsPage(),
                        ));
                      },
                    ),
                  ],
                ],
                const SizedBox(height: 12),
                _NavRow(
                  key: const ValueKey('settings_theme_card'),
                  icon: Icons.palette_outlined,
                  title: tr('外观主题'),
                  cardBg: cardBg,
                  onTap: () {
                    FocusScope.of(context).unfocus();
                    Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (_) => AppearancePage(onMode: _setTheme),
                    ));
                  },
                ),
                const SizedBox(height: 12),
                _NavRow(
                  icon: Icons.code_rounded,
                  title: tr('高级选项'),
                  cardBg: cardBg,
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => const DeveloperOptionsPage()),
                  ),
                ),
                const SizedBox(height: 12),
                _NavRow(
                  icon: Icons.info_outline_rounded,
                  title: tr('关于 Proxly'),
                  cardBg: cardBg,
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const AboutPage()),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NavRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final Color cardBg;
  final VoidCallback onTap;

  const _NavRow({
    super.key,
    required this.icon,
    required this.title,
    required this.cardBg,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Material(
        color: cardBg,
        clipBehavior: Clip.antiAlias,
        shape: AppControlLayout.groupShape,
        child: AppNavigationRow(icon: icon, title: title, onTap: onTap),
      );
}
