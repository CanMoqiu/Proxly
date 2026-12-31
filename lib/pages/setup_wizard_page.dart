import '../widgets/app_buttons.dart';
import '../widgets/app_popup.dart';
import '../features/demo/demo_loader.dart';
import '../l10n/app_locale.dart';
import '../core/proxy_backends/passwall_adapter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../features/app_configuration/app_configuration.dart';
import '../features/app_configuration/router_backup.dart';
import '../features/app_configuration/app_configuration_actions.dart';
import '../features/appearance/appearance_page.dart';
import '../features/panels/panel_selector.dart';
import '../features/onboarding/setup_legal.dart';
import '../features/onboarding/setup_theme_preview.dart';
import '../main.dart';
import '../services/connection_settings_store.dart';
import '../services/clash_host_validator.dart';
import '../services/clash_service.dart';
import '../services/connection_panel_preferences.dart';
import '../services/connection_feedback.dart';
import '../services/router_detection_service.dart';
import '../services/router_tool.dart';
import '../theme/app_theme.dart';
import '../theme/appearance.dart';
import '../widgets/adaptive_ui.dart';
import '../widgets/app_feedback.dart';
import '../widgets/controller_form_fields.dart';
import 'main_shell.dart';

Future<DeviceProfile?> confirmDemoDownload(BuildContext context) =>
    AppPopup.confirmDownload<DeviceProfile>(
      context: context,
      title: tr('演示数据'),
      packageName: 'OpenClash',
      bytes: DemoLoader.packageBytes,
      download: (progress) => ConnectionSettingsStore.instance
          .installDemo(tr('演示数据'), progress: progress),
    );

/// Guides initial Clash connection setup.
/// Shown by AppStartup when no controller address is configured.
class SetupWizardPage extends StatefulWidget {
  const SetupWizardPage(
      {super.key,
      this.detectionService,
      this.readBackup = RouterBackup.readDuringSetup});
  final Future<AppConfiguration?> Function(ConnectionSettings) readBackup;
  final RouterDetectionService? detectionService;

  @override
  State<SetupWizardPage> createState() => _SetupWizardPageState();
}

class _SetupWizardPageState extends State<SetupWizardPage>
    with TransientFeedbackStateMixin<SetupWizardPage> {
  static const int _setupPageCount = 3;
  static const int _connectionStep = 2;

  final PageController _pageController = PageController();
  late final _initialDeviceId =
      ConnectionSettingsStore.reserveInitialDeviceId();
  int _currentStep = 0;
  bool _acceptedLegal = false;

  final _hostController = TextEditingController();
  final _controllerPort = TextEditingController();
  final _deviceNameController = TextEditingController();
  final _tokenController = TextEditingController();
  final _sshPasswordController = TextEditingController();
  final _sshPortController = TextEditingController();
  final _hostFocusNode = FocusNode();
  bool _testing = false;
  bool _recognizing = false;
  RouterTool _routerTool = RouterTool.generic;
  ProxyCore _core = ProxyCore.unknown;
  String? _routerToolInput;
  bool _manualRouterTool = false;

  // Applying a port default on blur does not change the effective connection.
  String get _detectionInput => [
        _hostController.text,
        _controllerPort.text.trim().isEmpty
            ? (ClashHostValidator.parseEndpoint(_hostController.text)?.port ??
                    ClashHostValidator.defaultPort)
                .toString()
            : _controllerPort.text,
        _tokenController.text,
        ConnectionSettings.parseSshPort(_sshPortController.text)?.toString() ??
            _sshPortController.text,
        _sshPasswordController.text
      ].join("\u0000");
  AppConfiguration? _importedConfiguration;
  bool _importingConfiguration = false;
  String? _testResult;
  bool _testSuccess = false;
  bool _hostRequiredError = false;
  ThemeMode _themeMode = ProxlyApp.activeThemeMode;
  Appearance? _appearanceDraft;
  bool? _panelDraft;
  bool _savedPanel = false;

  @override
  void initState() {
    super.initState();
    _hostController.addListener(_clearHostErrorOnInput);
    _controllerPort.addListener(_clearTestResultOnInput);
    _tokenController.addListener(_clearTestResultOnInput);
    _sshPortController.addListener(_clearTestResultOnInput);
    _sshPasswordController.addListener(_clearTestResultOnInput);
    _loadPanelPreference();
  }

  Future<void> _loadPanelPreference() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (mounted) {
        setState(() => _savedPanel =
            prefs.getBool(ConnectionPanelPreferences.useZashboardTabsKey) ??
                false);
      }
    } catch (_) {
      // Native panels are the default when the stored choice cannot be read.
    }
  }

  void _setAppearance(Appearance value) {
    if (!mounted) return;
    setState(() => _appearanceDraft = value);
    Appearance.current.value = value;
  }

  Future<void> _saveAppearanceAndPanel(SharedPreferences prefs) async {
    if (!await prefs.setString('theme_mode', _themeModeString(_themeMode))) {
      throw StateError('Theme mode write failed');
    }
    if (_appearanceDraft case final appearance?) {
      if (!await prefs.setString(
          Appearance.preferenceKey, appearance.encoded)) {
        throw StateError('Appearance write failed');
      }
    }
    if (_panelDraft case final useZashboard?) {
      if (!await prefs.setBool(
          ConnectionPanelPreferences.useZashboardTabsKey, useZashboard)) {
        throw StateError('Panel preference write failed');
      }
    }
  }

  @override
  void dispose() {
    _hostController.removeListener(_clearHostErrorOnInput);
    _controllerPort.removeListener(_clearTestResultOnInput);
    _tokenController.removeListener(_clearTestResultOnInput);
    _sshPortController.removeListener(_clearTestResultOnInput);
    _sshPasswordController.removeListener(_clearTestResultOnInput);
    disposeTransientFeedback();
    _hostFocusNode.dispose();
    _pageController.dispose();
    _hostController.dispose();
    _controllerPort.dispose();
    _deviceNameController.dispose();
    _tokenController.dispose();
    _sshPasswordController.dispose();
    _sshPortController.dispose();
    super.dispose();
  }

  Future<void> _stageConfiguration(AppConfiguration configuration) async {
    if (configuration.firstDevice case final device?) {
      final endpoint = ClashHostValidator.parseEndpoint(device.host)!;
      _deviceNameController.text = device.name;
      _hostController.text = endpoint.hostname;
      _controllerPort.text = '${endpoint.port}';
      _sshPortController.text = '${device.sshPort}';
      _tokenController.clear();
      _sshPasswordController.clear();
      _routerTool = device.routerTool;
      _manualRouterTool = true;
    } else if (_importedConfiguration?.firstDevice != null) {
      _deviceNameController.clear();
      _hostController.clear();
      _controllerPort.clear();
      _sshPortController.clear();
      _tokenController.clear();
      _sshPasswordController.clear();
      _manualRouterTool = false;
      _routerToolInput = null;
    }
    final theme = configuration.themeMode;
    if (theme != null) _setThemeMode(AppTheme.modeFromPreference(theme));
    if (configuration.encodedAppearance case final appearance?) {
      _setAppearance(Appearance.decode(appearance));
    }
    setState(() {
      _importedConfiguration = configuration;
      _panelDraft = configuration.useZashboardTabs ?? _panelDraft;
    });
  }

  void _goToStep(int step) {
    final next =
        step < 0 ? 0 : (step >= _setupPageCount ? _setupPageCount - 1 : step);
    FocusScope.of(context).unfocus();
    _pageController.animateToPage(
      next,
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeInOut,
    );
    setState(() => _currentStep = next);
  }

  void _nextStep() => _goToStep(_currentStep + 1);

  Future<void> _startSetup() async {
    if (_currentStep != 0) return;
    if (!_acceptedLegal) {
      final accepted = await SetupLegalConsent.confirm(context);
      if (!mounted || accepted != true || _currentStep != 0) return;
      _acceptedLegal = true;
    }
    _nextStep();
  }

  void _previousStep() => _goToStep(_currentStep - 1);

  RouterTool? get _visibleBackend =>
      _manualRouterTool || _routerToolInput == _detectionInput
          ? _routerTool
          : null;
  bool get _passWall => _visibleBackend == RouterTool.passWall;

  void _chooseRouterTool(RouterTool selected) {
    setState(() {
      _routerTool = selected;
      _manualRouterTool = true;
    });
  }

  void _clearHostErrorOnInput() {
    _clearTestResultOnInput();
    final clearRequired =
        _hostRequiredError && _hostController.text.trim().isNotEmpty;
    if (clearRequired || _testResult != null) {
      cancelFeedbackClear('connection_test');
      setState(() {
        if (clearRequired) _hostRequiredError = false;
        _testResult = null;
      });
    }
  }

  void _clearTestResultOnInput() {
    final staleBackend = !_manualRouterTool &&
        _routerToolInput != null &&
        _routerToolInput != _detectionInput;
    if (_testResult == null && !staleBackend) return;
    cancelFeedbackClear('connection_test');
    setState(() {
      if (staleBackend) _routerToolInput = null;
      _testResult = null;
    });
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

  Future<void> _completeSetup() async {
    if (_testing || _recognizing || _currentStep != _connectionStep) return;
    if (_hostController.text.trim().isEmpty) {
      setState(() => _hostRequiredError = true);
      _hostFocusNode.requestFocus();
      return;
    }
    final sshPort = ConnectionSettings.parseSshPort(_sshPortController.text);
    if (sshPort == null) {
      _setTestResult('SSH 端口必须为 1–65535 之间的整数', success: false);
      return;
    }
    final endpoint = ClashHostValidator.connectionEndpoint(
        _hostController.text, _controllerPort.text,
        sshOnly: _passWall,
        savedPort: ClashHostValidator.parseEndpoint(
                _importedConfiguration?.firstDevice?.host ?? '')
            ?.portText);
    if (endpoint.error case final error?) {
      _setTestResult(error, success: false);
      return;
    }
    FocusScope.of(context).unfocus();
    final input = _detectionInput;
    setState(() => _recognizing = true);
    try {
      RouterDetectionResult? result;
      try {
        if (!_passWall) {
          result = await (widget.detectionService ?? RouterDetectionService())
              .detect(
                  host: endpoint.address,
                  token: _tokenController.text.trim(),
                  sshPassword: _sshPasswordController.text,
                  sshDeviceId: _initialDeviceId,
                  sshPort: sshPort);
        }
      } catch (_) {
        // Unidentified or unreachable controllers use the generic adapter.
      }
      if (!mounted ||
          input != _detectionInput ||
          _currentStep != _connectionStep) {
        return;
      }
      setState(() {
        if (!_manualRouterTool) {
          _routerTool = result?.tool ?? RouterTool.generic;
        }
        _core = result?.core ?? ProxyCore.unknown;
        _routerToolInput = input;
      });
      await _finish(endpoint.address, sshPort);
    } finally {
      if (mounted) setState(() => _recognizing = false);
    }
  }

  Future<void> _testConnection() async {
    if (_testing || _recognizing) return;
    final sshPort = ConnectionSettings.parseSshPort(_sshPortController.text);
    if (sshPort == null) {
      _setTestResult('SSH 端口必须为 1–65535 之间的整数', success: false);
      return;
    }
    final endpoint = ClashHostValidator.connectionEndpoint(
        _hostController.text, _controllerPort.text,
        sshOnly: _passWall,
        savedPort: ClashHostValidator.parseEndpoint(
                _importedConfiguration?.firstDevice?.host ?? '')
            ?.portText);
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
    try {
      if (passWall) {
        await const PassWallAdapter().inspect(ConnectionSettings(
          deviceId: _initialDeviceId,
          host: endpoint.address,
          token: '',
          sshPassword: _sshPasswordController.text,
          sshPort: sshPort,
        ));
      } else {
        await (widget.detectionService ?? RouterDetectionService()).detect(
            host: endpoint.address,
            token: _tokenController.text.trim(),
            sshPassword: '',
            sshPort: sshPort);
      }
      if (!mounted || input != _detectionInput || passWall != _passWall) return;
      _setTestResult('连接正常', success: true);
    } catch (error) {
      if (!mounted || input != _detectionInput || passWall != _passWall) return;
      _setTestResult(
          passWall
              ? PassWallAdapter.failureMessage(error)
              : ConnectionFeedback.testFailure(error),
          success: false);
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _installDemo() async {
    if (_recognizing || _testing) return;
    setState(() {
      _recognizing = true;
    });
    try {
      if (await confirmDemoDownload(context) == null || !mounted) return;
      await _saveAppearanceAndPanel(await SharedPreferences.getInstance());
      await ClashService.instance.loadConfig();
      if (mounted) {
        Navigator.of(context).pushReplacement(
            MaterialPageRoute(builder: (_) => const MainShell()));
      }
    } catch (_) {
      if (mounted) {
        AppFeedback.showSnackBar(context, tr('安装演示包失败，请重试。'),
            tone: AppFeedbackTone.error);
      }
    } finally {
      if (mounted) {
        setState(() {
          _recognizing = false;
        });
      }
    }
  }

  Future<AppConfiguration?> _checkBackup(ConnectionSettings device) async {
    try {
      final backup = await widget.readBackup(device);
      if (!mounted || backup == null || _currentStep != _connectionStep) {
        return null;
      }
      final restore = await AppPopup.dialog<bool>(
        context: context,
        builder: (context) => AppDialog(
          title: Text(tr('从软路由恢复')),
          content: Text(
              '${device.host}\n\n${tr("发现 Proxly 备份。恢复应用偏好和其他设备？本次填写的连接信息会保留。")}'),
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
      return restore == true ? backup : null;
    } catch (_) {
      if (mounted) {
        AppFeedback.showSnackBar(context, tr('无法读取软路由备份，已跳过恢复'),
            tone: AppFeedbackTone.warning);
      }
      return null;
    }
  }

  Future<void> _finish(String host, int sshPort) async {
    final deviceName = _deviceNameController.text.trim();
    final device = ConnectionSettings(
      deviceId: _initialDeviceId,
      host: host,
      token: _tokenController.text.trim(),
      sshPassword: _sshPasswordController.text,
      sshPort: sshPort,
      routerTool: _routerTool,
      core: _core,
    );
    final input = _detectionInput;
    final remote =
        _importedConfiguration == null && device.sshPassword.isNotEmpty
            ? await _checkBackup(device)
            : null;
    if (!mounted ||
        _currentStep != _connectionStep ||
        input != _detectionInput) {
      return;
    }
    final themeMode = remote?.themeMode ?? _themeModeString(_themeMode);
    try {
      final prefs = await SharedPreferences.getInstance();
      if ((_importedConfiguration ?? remote) case final configuration?) {
        await configuration.restoreDuringSetup(
          name: deviceName.isEmpty
              ? (remote?.firstDevice?.name ?? host)
              : deviceName,
          device: device,
          themeMode: themeMode,
          appearance: _appearanceDraft,
          useZashboardTabs: _panelDraft,
        );
        await AppLocaleController.instance.load();
        await Appearance.restore(prefs);
        if (mounted) {
          if (remote != null) {
            _setThemeMode(AppTheme.modeFromPreference(themeMode));
          }
          ProxlyApp.setBallVisibilityOf(
            context,
            prefs.getBool('show_floating_ball') ?? false,
          );
        }
      } else {
        await _saveAppearanceAndPanel(prefs);
        await ConnectionSettingsStore.instance.saveController(
          host: device.host,
          deviceName: deviceName,
          initialDeviceId: device.deviceId,
          token: device.token,
          sshPassword: device.sshPassword,
          sshPort: device.sshPort,
          routerTool: device.routerTool,
          routerToolConfirmed: true,
          core: device.core,
        );
      }
      await ClashService.instance.loadConfig();
      if (!mounted) return;
      // Replace the route stack only after settings are persisted.
      Navigator.of(
        context,
      ).pushReplacement(MaterialPageRoute(builder: (_) => const MainShell()));
    } catch (e) {
      if (mounted) {
        AppFeedback.showSnackBar(
          context,
          tr('保存设置失败：$e'),
          tone: AppFeedbackTone.error,
        );
      }
    }
  }

  void _setThemeMode(ThemeMode mode) {
    if (!mounted) return;
    ProxlyApp.setThemeModeOf(context, mode);
    setState(() => _themeMode = mode);
  }

  static String _themeModeString(ThemeMode mode) {
    return mode == ThemeMode.light
        ? 'light'
        : mode == ThemeMode.dark
            ? 'dark'
            : 'system';
  }

  @override
  Widget build(BuildContext context) {
    AppLocaleScope.watch(context);
    final palette = AppPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final bgColor = palette.pageBackground;

    return Scaffold(
      resizeToAvoidBottomInset: false,
      backgroundColor: bgColor,
      body: SafeArea(
        bottom: false,
        child: AdaptiveContent(
            child: PageView(
          controller: _pageController,
          physics: const NeverScrollableScrollPhysics(),
          children: [
            _WelcomePage(
              onNext: _startSetup,
              acceptedLegal: _acceptedLegal,
              onLegalChanged: (value) => setState(() => _acceptedLegal = value),
            ),
            _PreferencesPage(
              busy: _importingConfiguration,
              themeMode: _themeMode,
              onThemeModeChanged: _setThemeMode,
              appearance: _appearanceDraft ?? Appearance.current.value,
              onAppearanceChanged: _setAppearance,
              useZashboard: _panelDraft ?? _savedPanel,
              onPanelChanged: (value) => setState(() => _panelDraft = value),
              onMoreAppearance: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                    builder: (_) => AppearancePage(
                          onMode: (mode) async => _setThemeMode(mode),
                          onAppearance: (style) async => _setAppearance(style),
                        )),
              ),
              onBack: _previousStep,
              onNext: _nextStep,
              onImport: _stageConfiguration,
              onImportBusyChanged: (busy) =>
                  setState(() => _importingConfiguration = busy),
            ),
            _ConfigPage(
              hostController: _hostController,
              controllerPort: _controllerPort,
              backend: _visibleBackend,
              onBackendChanged: _chooseRouterTool,
              deviceNameController: _deviceNameController,
              hostFocusNode: _hostFocusNode,
              tokenController: _tokenController,
              sshPasswordController: _sshPasswordController,
              sshPortController: _sshPortController,
              showHostRequiredError: _hostRequiredError,
              testing: _testing,
              recognizing: _recognizing,
              testResult: _testResult,
              testSuccess: _testSuccess,
              onTest: _testConnection,
              onDemo: _installDemo,
              onBack: _recognizing ? null : _previousStep,
              onNext: _testing || _recognizing ? null : _completeSetup,
            ),
          ],
        )),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        maintainBottomViewPadding: true,
        child: Container(
          height: 36,
          color: bgColor,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(_setupPageCount, (i) {
              final active = i == _currentStep;
              return AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                margin: const EdgeInsets.symmetric(horizontal: 4),
                width: active ? 20 : 6,
                height: 6,
                decoration: BoxDecoration(
                  color: active ? primary : palette.textDisabled,
                  borderRadius: BorderRadius.circular(3),
                ),
              );
            }),
          ),
        ),
      ),
    );
  }
}

class _WelcomePage extends StatelessWidget {
  final VoidCallback onNext;
  final bool acceptedLegal;
  final ValueChanged<bool> onLegalChanged;

  const _WelcomePage({
    required this.onNext,
    required this.acceptedLegal,
    required this.onLegalChanged,
  });

  @override
  Widget build(BuildContext context) {
    AppLocaleScope.watch(context);
    final palette = AppPalette.of(context);
    final textColor = palette.textPrimary;
    final hintColor = palette.textSecondary;
    final primary = Theme.of(context).colorScheme.primary;

    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 16, 32, 24),
      child: Column(
        children: [
          const Align(
            alignment: Alignment.centerRight,
            child: AppLanguagePicker(compact: true),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, viewport) {
                final compact = viewport.maxHeight < 490;
                final logoSize = compact ? 64.0 : 88.0;
                return SingleChildScrollView(
                  key: const ValueKey('setup_welcome_scroll'),
                  padding: EdgeInsets.only(
                    top: (viewport.maxHeight * .055).clamp(12.0, 36.0),
                    bottom: 12,
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(logoSize * .25),
                            child: Image.asset(
                              'assets/app_icon.png',
                              width: logoSize,
                              height: logoSize,
                              fit: BoxFit.cover,
                            ),
                          ),
                          SizedBox(height: compact ? 10 : 16),
                          Text(
                            tr('欢迎使用 Proxly'),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: compact ? 25 : 30,
                              fontWeight: FontWeight.w700,
                              color: textColor,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            tr('Proxly 帮你管理软路由代理工具，查看运行状态、流量、连接和 YAML 配置。'),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 14,
                              color: hintColor,
                              height: 1.45,
                            ),
                          ),
                          SizedBox(height: compact ? 16 : 24),
                          for (final highlight in _highlights)
                            Padding(
                              padding: EdgeInsets.symmetric(
                                  vertical: compact ? 4 : 6),
                              child: Row(
                                children: [
                                  Container(
                                    width: 36,
                                    height: 36,
                                    decoration: BoxDecoration(
                                      color: primary.withValues(alpha: .10),
                                      borderRadius: BorderRadius.circular(11),
                                    ),
                                    child: Center(
                                      child: highlight.asset != null
                                          ? SvgPicture.asset(
                                              highlight.asset!,
                                              width: 20,
                                              height: 20,
                                              colorFilter: ColorFilter.mode(
                                                  primary, BlendMode.srcIn),
                                              excludeFromSemantics: true,
                                            )
                                          : Icon(highlight.icon,
                                              size: 20, color: primary),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          tr(highlight.title),
                                          style: TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w600,
                                            color: textColor,
                                          ),
                                        ),
                                        Text(
                                          tr(highlight.desc),
                                          style: TextStyle(
                                            fontSize: 12,
                                            height: 1.4,
                                            color: hintColor,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 12),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SetupLegalConsent(
                  accepted: acceptedLegal,
                  onChanged: onLegalChanged,
                ),
                const SizedBox(height: 4),
                AppActionButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 48),
                    padding: const EdgeInsets.symmetric(
                        vertical: 12, horizontal: 16),
                  ),
                  onPressed: onNext,
                  child: Text(tr('开始设置'), textAlign: TextAlign.center),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static const _highlights = [
    _Highlight(
      icon: Icons.bar_chart_rounded,
      title: '实时流量',
      desc: '查看速率曲线与上传、下载用量',
    ),
    _Highlight(
        asset: 'assets/icons/link.svg', title: '连接详情', desc: '查看活跃连接和完整代理链路'),
    _Highlight(
      asset: 'assets/icons/proxy.svg',
      title: '代理控制',
      desc: '切换代理节点并测试延迟',
    ),
    _Highlight(
      icon: Icons.description_outlined,
      title: '配置文件',
      desc: '读取、编辑并上传代理 YAML',
    ),
  ];
}

class _Highlight {
  final IconData? icon;
  final String? asset;
  final String title;
  final String desc;
  const _Highlight({
    this.icon,
    this.asset,
    required this.title,
    required this.desc,
  });
}

class _ConfigPage extends StatelessWidget {
  final TextEditingController hostController;
  final TextEditingController controllerPort;
  final RouterTool? backend;
  final ValueChanged<RouterTool> onBackendChanged;
  final TextEditingController deviceNameController;
  final FocusNode hostFocusNode;
  final TextEditingController tokenController;
  final TextEditingController sshPasswordController;
  final TextEditingController sshPortController;
  final bool showHostRequiredError;
  final bool testing;
  final bool recognizing;
  final String? testResult;
  final bool testSuccess;
  final VoidCallback onTest, onDemo;
  final VoidCallback? onBack;
  final VoidCallback? onNext;

  const _ConfigPage({
    required this.hostController,
    required this.controllerPort,
    required this.backend,
    required this.onBackendChanged,
    required this.deviceNameController,
    required this.hostFocusNode,
    required this.tokenController,
    required this.sshPasswordController,
    required this.sshPortController,
    required this.showHostRequiredError,
    required this.testing,
    required this.recognizing,
    required this.testResult,
    required this.testSuccess,
    required this.onTest,
    required this.onDemo,
    required this.onBack,
    required this.onNext,
  });

  @override
  Widget build(BuildContext context) {
    AppLocaleScope.watch(context);
    final palette = AppPalette.of(context);
    final cardBg = palette.surface;
    final textColor = palette.textPrimary;

    return GestureDetector(
      onTap: () => FocusScope.of(context).unfocus(),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 18),
        child: LayoutBuilder(
          builder: (context, constraints) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Padding(
                  // Only shrink the form viewport; navigation stays behind the
                  // keyboard. Account for the fixed footer outside this area.
                  padding: EdgeInsets.only(
                    bottom: (MediaQuery.viewInsetsOf(context).bottom -
                            MediaQuery.viewPaddingOf(context).bottom -
                            36 -
                            18 -
                            64)
                        .clamp(0.0, double.infinity),
                  ),
                  child: SingleChildScrollView(
                    key: const ValueKey('setup_config_scroll'),
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    child: SizedBox(
                      width: constraints.maxWidth,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(children: [
                            Expanded(
                                child: Text(
                              tr('连接设置'),
                              style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w700,
                                color: textColor,
                              ),
                            )),
                            const SizedBox(width: 8),
                            AppActionButton(
                                variant: AppButtonVariant.outlined,
                                onPressed:
                                    testing || recognizing ? null : onDemo,
                                child: Text(tr('演示数据')))
                          ]),
                          const SizedBox(height: 18),
                          Container(
                            key: const ValueKey('setup_connection_card'),
                            decoration: AppControlLayout.group(cardBg),
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                ControllerFormFields(
                                  name: deviceNameController,
                                  address: hostController,
                                  port: controllerPort,
                                  secret: tokenController,
                                  sshPort: sshPortController,
                                  sshSecret: sshPasswordController,
                                  backend: backend,
                                  onBackendChanged: onBackendChanged,
                                  backendPickerEnabled: !recognizing,
                                  addressFocus: hostFocusNode,
                                  addressError: showHostRequiredError,
                                  fillControllerDefaultsOnBlur: true,
                                  fillSshPortDefaultOnBlur: true,
                                ),
                                ControllerFormActions(
                                  onTest: recognizing ? null : onTest,
                                  testing: testing,
                                  result: testResult,
                                  success: testSuccess,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              _WizardNavButtons(
                onBack: onBack,
                onNext: onNext,
                busy: recognizing,
                nextLabel: '完成设置',
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WizardNavButtons extends StatelessWidget {
  final VoidCallback? onBack;
  final VoidCallback? onNext;
  final String nextLabel;
  final bool busy;

  const _WizardNavButtons({
    required this.onBack,
    required this.onNext,
    this.nextLabel = '继续',
    this.busy = false,
  });

  @override
  Widget build(BuildContext context) {
    AppLocaleScope.watch(context);
    const shape = AppControlLayout.buttonShape;
    const textStyle = TextStyle(fontSize: 15, fontWeight: FontWeight.w600);

    return Row(
      children: [
        Expanded(
          child: SizedBox(
            height: 52,
            child: AppActionButton(
              variant: AppButtonVariant.outlined,
              onPressed: onBack,
              style: const ButtonStyle(
                  textStyle: WidgetStatePropertyAll(textStyle)),
              child: AdaptiveSingleLineText(tr('返回')),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: SizedBox(
            height: 52,
            child: AppActionButton(
              onPressed: onNext,
              loading: busy,
              loadingLabel: tr(nextLabel),
              style: FilledButton.styleFrom(shape: shape, textStyle: textStyle),
              child: AdaptiveSingleLineText(tr(nextLabel)),
            ),
          ),
        ),
      ],
    );
  }
}

class _PreferencesPage extends StatelessWidget {
  final bool busy;
  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeModeChanged;
  final VoidCallback onMoreAppearance;
  final Appearance appearance;
  final ValueChanged<Appearance> onAppearanceChanged;
  final bool useZashboard;
  final ValueChanged<bool> onPanelChanged;
  final VoidCallback onBack;
  final VoidCallback onNext;
  final Future<void> Function(AppConfiguration) onImport;
  final ValueChanged<bool> onImportBusyChanged;

  const _PreferencesPage({
    required this.busy,
    required this.themeMode,
    required this.onThemeModeChanged,
    required this.onMoreAppearance,
    required this.appearance,
    required this.onAppearanceChanged,
    required this.useZashboard,
    required this.onPanelChanged,
    required this.onBack,
    required this.onNext,
    required this.onImport,
    required this.onImportBusyChanged,
  });

  @override
  Widget build(BuildContext context) {
    AppLocaleScope.watch(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = AppPalette.of(context);
    final textColor = palette.textPrimary;

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 18),
      child: LayoutBuilder(
        builder: (context, constraints) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: SingleChildScrollView(
                key: const ValueKey('setup_preferences_scroll'),
                child: SizedBox(
                  width: constraints.maxWidth,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr('使用偏好'),
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          color: textColor,
                        ),
                      ),
                      const SizedBox(height: 16),
                      _PreferenceSection(
                        title: tr('外观模式'),
                        action: AppActionButton(
                          variant: AppButtonVariant.text,
                          onPressed: busy ? null : onMoreAppearance,
                          child: Text(tr('更多')),
                        ),
                        child: Column(
                          spacing: 4,
                          children: [
                            ThemeModeSelector(
                              mode: themeMode,
                              isDark: isDark,
                              lightLabel: tr('浅色'),
                              darkLabel: tr('深色'),
                              followSystemLabel: tr('跟随系统'),
                              onChanged: onThemeModeChanged,
                              previewBuilder: (mode) => SetupThemePreview(mode,
                                  appearance: appearance),
                            ),
                            Divider(height: 12, color: palette.border),
                            Row(
                              children: [
                                Expanded(
                                    child: Text(tr('深色使用纯黑背景'),
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall)),
                                Switch(
                                  value: appearance.black,
                                  onChanged: busy
                                      ? null
                                      : (value) => onAppearanceChanged(
                                          appearance.copyWith(black: value)),
                                ),
                              ],
                            ),
                            AppSettingPickerRow(
                              title: tr('底栏样式'),
                              picker: AppSelect<bool>(
                                value: appearance.floating,
                                options: {false: tr('固定'), true: tr('悬浮')},
                                tooltip: tr('底栏样式'),
                                fitLongestOption: true,
                                compact: true,
                                onChanged: busy
                                    ? null
                                    : (value) => onAppearanceChanged(
                                        appearance.copyWith(floating: value)),
                              ),
                            ),
                            AppSettingPickerRow(
                              title: tr('切换动画'),
                              picker: AppSelect<TabMotion>(
                                value: appearance.motion,
                                options: {
                                  for (final motion in TabMotion.values)
                                    motion: tr(motion.label)
                                },
                                tooltip: tr('切换动画'),
                                fitLongestOption: true,
                                compact: true,
                                onChanged: busy
                                    ? null
                                    : (value) => onAppearanceChanged(
                                        appearance.copyWith(motion: value)),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      Container(
                        decoration: AppControlLayout.group(palette.surface),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 8),
                        child: ProxyPanelSelect(
                          useZashboard: useZashboard,
                          onChanged: busy ? null : onPanelChanged,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Material(
                        color: palette.surface,
                        clipBehavior: Clip.antiAlias,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(18),
                          side: BorderSide(color: palette.border, width: 0.5),
                        ),
                        child: AppConfigurationActions.forSetup(
                          onImport: onImport,
                          onBusyChanged: onImportBusyChanged,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            _WizardNavButtons(
              onBack: busy ? null : onBack,
              onNext: busy ? null : onNext,
            ),
          ],
        ),
      ),
    );
  }
}

class _PreferenceSection extends StatelessWidget {
  final String title;
  final Widget action;
  final Widget child;

  const _PreferenceSection({
    required this.title,
    required this.action,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    AppLocaleScope.watch(context);
    final palette = AppPalette.of(context);
    final cardBg = palette.surface;
    final textColor = palette.textPrimary;

    return Container(
      decoration: AppControlLayout.group(cardBg),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                  child: Text(title,
                      style:
                          AppControlLayout.heading.copyWith(color: textColor))),
              action,
            ],
          ),
          const SizedBox(height: 6),
          child,
        ],
      ),
    );
  }
}
