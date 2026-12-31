import '../app_buttons.dart';
import '../app_popup.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app_route_observer.dart';
import '../../l10n/app_locale.dart';
import '../../services/clash_config_file_service.dart';
import '../../services/clash_data_hub.dart';
import '../../services/clash_service.dart';
import '../../services/connection_settings_store.dart';
import '../../services/openclash_quick_settings_service.dart';
import '../../services/openclash_restart_coordinator.dart';
import '../../services/router_tool.dart';
import '../../services/ssh_service.dart';
import '../../services/ssh_host_trust_service.dart';
import 'ssh_trust_card.dart';
import '../../core/proxy_backends/native_proxy_adapter.dart';
import '../../core/proxy_backends/runtime_log.dart';
import '../../theme/app_theme.dart';
import '../app_feedback.dart';
import '../../pages/clash_config_editor_page.dart';
import '../yaml_config_picker.dart';
import 'current_yaml_card.dart';
import 'clash_operations_card.dart';
import 'quick_settings_card.dart';
import 'dashboard_card_cache.dart';

class DashboardControls extends StatefulWidget {
  final bool autoLoad;
  final bool active;
  final bool refreshConfig;
  final bool refreshQuickSettings;
  final int recoveryRevision;
  final Widget Function(BuildContext, DashboardControlCards) builder;
  final Future<ClashActiveConfig> Function()? loadActiveConfig;
  final Future<List<ClashConfigFile>> Function()? listFiles;
  final Widget Function(ClashConfigFile?)? editorBuilder;
  final Future<void> Function(String)? activateConfig;
  final OpenClashQuickSettingsService? quickSettingsService;
  final OpenClashRestartCoordinator? restartCoordinator;
  @visibleForTesting
  final Future<void> Function(Future<void> Function(OpenClashCommandRunner))?
      readSession;

  const DashboardControls({
    super.key,
    this.autoLoad = true,
    this.active = true,
    this.refreshConfig = true,
    this.refreshQuickSettings = true,
    this.recoveryRevision = 0,
    required this.builder,
    this.loadActiveConfig,
    this.listFiles,
    this.editorBuilder,
    this.activateConfig,
    this.quickSettingsService,
    this.restartCoordinator,
    this.readSession,
  });

  @override
  State<DashboardControls> createState() => _DashboardControlsState();
}

enum _DashboardCache { dns, fakeIp }

class _DashboardControlsState extends State<DashboardControls>
    with
        WidgetsBindingObserver,
        RouteAware,
        TransientFeedbackStateMixin<DashboardControls> {
  static const _autoSyncInterval = Duration(seconds: 5);
  final _yamlCard = DashboardCardCache();
  final _operationsCard = DashboardCardCache();
  final _quickCard = DashboardCardCache();
  int _stableTicks = 0;
  int _lastTimerTick = 0;
  Future<void>? _refreshFuture;

  late final OpenClashQuickSettingsService _quickSettingsService;
  late final OpenClashRestartCoordinator _restartCoordinator;
  ModalRoute<void>? _route;
  Timer? _autoSyncTimer;
  ClashActiveConfig? _activeConfig;
  OpenClashQuickSettings? _quickSettings;
  OpenClashQuickSettingKey? _applyingQuickSetting;
  int _quickSettingsMutationEpoch = 0;
  int _configMutationEpoch = 0;
  bool _loadingConfig = false;
  bool _loadingQuickSettings = false;
  bool _readingQuickSettings = false;
  bool _quickSettingsReadFailed = false;
  bool _readingConfig = false;
  bool _configReadFailed = false;
  int _connectionEpoch = 0;
  bool _switchingConfig = false;
  _DashboardCache? _flushingCache;
  bool _closingConnections = false;
  late OpenClashRestartPhase _lastRestartPhase;
  String? _configMessage;
  bool _configMessageIsError = false;
  bool _routeVisible = false;
  bool _appForeground = true;
  bool _sshRejected = false;
  RouterTool _routerTool = RouterTool.openClash;
  bool _reviewingTrust = false;
  int _trustRevision = 0;

  Future<void> _syncTrustState() async {
    final revision = ++_trustRevision;
    try {
      final tool = await ConnectionSettingsStore.instance.loadRouterTool();
      if (!mounted || revision != _trustRevision) return;
      setState(() => _routerTool = tool);
      final trust = SshHostTrustService.instance;
      await trust.loadRejections();
      final target = await ClashConfigFileService.routerTarget();
      if (!mounted || revision != _trustRevision) return;
      final rejected = tool.supportsSshManagement &&
          trust.isRejected(target.host, target.port);
      if (_sshRejected == rejected) return;
      setState(() => _sshRejected = rejected);
      _syncAutoSyncTimer();
      if (!rejected) _refreshVisibleStatus();
    } catch (_) {
      // Storage errors remain retryable through the existing read path.
    }
  }

  void _trustChanged() => unawaited(_syncTrustState());

  Future<void> _reviewTrust() async {
    if (_reviewingTrust) return;
    var declined = false;
    setState(() => _reviewingTrust = true);
    try {
      final settings = await ClashConfigFileService.loadSettings();
      await SshService.withClient(
          settings.host, settings.password, (_) async {},
          username: settings.username,
          port: settings.port, onVerifyHostKey: (algorithm, fingerprint) async {
        final accepted = await SshHostTrustService.instance.verify(
            settings.host, settings.port, algorithm, fingerprint,
            requestTrust: true);
        declined = !accepted;
        return accepted;
      });
    } catch (_) {
      if (mounted && !declined) {
        _showSnack('SSH 连接未建立，请检查设备和凭据后重试', success: false);
      }
    } finally {
      if (mounted) setState(() => _reviewingTrust = false);
      await _syncTrustState();
    }
  }

  bool get _operationBusy =>
      _switchingConfig ||
      _restartCoordinator.isBusy ||
      _flushingCache != null ||
      _closingConnections ||
      _applyingQuickSetting != null;

  bool get _autoSyncEnabled =>
      !_sshRejected &&
      widget.autoLoad &&
      (widget.refreshConfig || widget.refreshQuickSettings) &&
      widget.active &&
      _routeVisible &&
      _appForeground &&
      mounted;

  @override
  void initState() {
    super.initState();
    _restartCoordinator =
        widget.restartCoordinator ?? OpenClashRestartCoordinator.instance;
    _quickSettingsService = widget.quickSettingsService ??
        OpenClashQuickSettingsService(
          restartCoordinator: _restartCoordinator,
        );
    _lastRestartPhase = _restartCoordinator.phase;
    WidgetsBinding.instance.addObserver(this);
    _restartCoordinator.addListener(_handleRestartStateChanged);
    ConnectionSettingsStore.instance.addListener(_handleConnectionChanged);
    SshHostTrustService.instance.addListener(_trustChanged);
    unawaited(_syncTrustState());
    if (widget.autoLoad) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _routeVisible = ModalRoute.of<void>(context)?.isCurrent ?? true;
        _syncAutoSyncTimer();
        if (_autoSyncEnabled) unawaited(_refreshPage(silent: true));
      });
    }
  }

  @override
  void didUpdateWidget(covariant DashboardControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.recoveryRevision != widget.recoveryRevision) {
      // Invalidate reads started offline; their finally blocks queue one fresh
      // read after completion instead of opening overlapping SSH sessions.
      _configMutationEpoch++;
      _quickSettingsMutationEpoch++;
      _refreshVisibleStatus();
    }
    if (oldWidget.active != widget.active ||
        oldWidget.refreshConfig != widget.refreshConfig ||
        oldWidget.refreshQuickSettings != widget.refreshQuickSettings) {
      _syncAutoSyncTimer();
      if (widget.active) _refreshVisibleStatus();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of<void>(context);
    if (identical(_route, route)) return;
    if (_route != null) shellRouteObserver.unsubscribe(this);
    _route = route;
    if (route != null) {
      shellRouteObserver.subscribe(this, route);
      _routeVisible = route.isCurrent;
      _syncAutoSyncTimer();
    }
  }

  @override
  void dispose() {
    _autoSyncTimer?.cancel();
    if (_route != null) shellRouteObserver.unsubscribe(this);
    WidgetsBinding.instance.removeObserver(this);
    _restartCoordinator.removeListener(_handleRestartStateChanged);
    ConnectionSettingsStore.instance.removeListener(_handleConnectionChanged);
    SshHostTrustService.instance.removeListener(_trustChanged);
    disposeTransientFeedback();
    super.dispose();
  }

  @override
  void didPush() {
    _routeVisible = true;
    _syncAutoSyncTimer();
  }

  @override
  void didPopNext() {
    _routeVisible = true;
    _syncAutoSyncTimer();
    _refreshVisibleStatus();
  }

  @override
  void didPushNext() {
    _routeVisible = false;
    _syncAutoSyncTimer();
  }

  @override
  void didPop() {
    _routeVisible = false;
    _syncAutoSyncTimer();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (_appForeground == foreground) return;
    _appForeground = foreground;
    _syncAutoSyncTimer();
    if (foreground) _refreshVisibleStatus();
  }

  void _syncAutoSyncTimer() {
    if (!_autoSyncEnabled) {
      _autoSyncTimer?.cancel();
      _autoSyncTimer = null;
      _lastTimerTick = 0;
      return;
    }
    _autoSyncTimer ??= Timer.periodic(
      _autoSyncInterval,
      (timer) {
        final elapsedTicks = timer.tick - _lastTimerTick;
        _lastTimerTick = timer.tick;
        final stable = (!widget.refreshConfig ||
                !_configReadFailed && _activeConfig != null) &&
            (!widget.refreshQuickSettings ||
                !_quickSettingsReadFailed && _quickSettings != null);
        _stableTicks += elapsedTicks;
        if (stable && _stableTicks < 3) return;
        _refreshVisibleStatus();
      },
    );
  }

  void _refreshVisibleStatus() {
    _stableTicks = 0;
    if (!_autoSyncEnabled) return;
    unawaited(_refreshPage(silent: true));
  }

  void _handleConnectionChanged() {
    if (!mounted) return;
    unawaited(_syncTrustState());
    _connectionEpoch++;
    _quickSettingsMutationEpoch++;
    _configMutationEpoch++;
    setState(() {
      _activeConfig = null;
      _quickSettings = null;
      _configMessage = null;
      _configReadFailed = false;
      _quickSettingsReadFailed = false;
    });
    _refreshVisibleStatus();
  }

  void _handleRestartStateChanged() {
    if (!mounted) return;
    final previous = _lastRestartPhase;
    final current = _restartCoordinator.phase;
    setState(() => _lastRestartPhase = current);
    if (current != previous &&
        (current == OpenClashRestartPhase.succeeded ||
            current == OpenClashRestartPhase.failed)) {
      _refreshVisibleStatus();
    }
  }

  Future<void> _refreshPage({bool silent = false}) async {
    if (_sshRejected) return;
    if (_operationBusy && silent) return;
    if (_refreshFuture != null) return _refreshFuture;
    final revision =
        (_connectionEpoch, _configMutationEpoch, _quickSettingsMutationEpoch);
    final next = _readPage(silent: silent);
    _refreshFuture = next;
    try {
      await next;
    } finally {
      _refreshFuture = null;
      if (_autoSyncEnabled &&
          revision !=
              (
                _connectionEpoch,
                _configMutationEpoch,
                _quickSettingsMutationEpoch
              )) {
        _refreshVisibleStatus();
      }
    }
  }

  Future<void> _readPage({required bool silent}) async {
    final tool = await ConnectionSettingsStore.instance.loadRouterTool();
    if (!mounted || !tool.supportsClashQuickSettings) return;
    if (tool == RouterTool.generic) {
      if (widget.refreshQuickSettings) await _loadQuickSettings(silent: silent);
      return;
    }
    if (widget.refreshConfig &&
        widget.refreshQuickSettings &&
        (widget.readSession != null ||
            widget.loadActiveConfig == null &&
                widget.quickSettingsService == null) &&
        !_readingConfig &&
        !_readingQuickSettings &&
        !_operationBusy) {
      final epoch = _connectionEpoch;
      final revision = (_configMutationEpoch, _quickSettingsMutationEpoch);
      final showConfigLoading =
          !silent || (_activeConfig == null && !_configReadFailed);
      final showQuickLoading =
          !silent || (_quickSettings == null && !_quickSettingsReadFailed);
      if (showConfigLoading || showQuickLoading) {
        setState(() {
          if (showConfigLoading) _loadingConfig = true;
          if (showQuickLoading) _loadingQuickSettings = true;
        });
      }
      try {
        Future<void> read(OpenClashCommandRunner run) async {
          if (!mounted ||
              epoch != _connectionEpoch ||
              _operationBusy ||
              revision != (_configMutationEpoch, _quickSettingsMutationEpoch)) {
            return;
          }
          await Future.wait([
            _loadQuickSettings(silent: silent, readRunner: run),
            _loadActiveConfig(silent: silent, readRunner: run),
          ]);
        }

        if (ConnectionSettingsStore.instance.isDemo) {
          await read((_) => throw StateError('Offline device'));
        } else if (widget.readSession != null) {
          await widget.readSession!(read);
        } else {
          final settings = await ClashConfigFileService.loadSettings();
          if (!mounted || epoch != _connectionEpoch || _operationBusy) return;
          await SshService.withClient(
              settings.host,
              settings.password,
              (client) => read((command) async =>
                  (await SshService.runCommandOnClient(client, command))
                      .stdout),
              username: settings.username,
              port: settings.port,
              operationTimeout: const Duration(seconds: 35));
        }
      } catch (error) {
        if (!mounted ||
            epoch != _connectionEpoch ||
            revision != (_configMutationEpoch, _quickSettingsMutationEpoch)) {
          return;
        }
        Future<String> failed(String _) async => throw error;
        await Future.wait([
          _loadQuickSettings(silent: silent, readRunner: failed),
          _loadActiveConfig(silent: silent, readRunner: failed),
        ]);
      } finally {
        if (mounted && (showConfigLoading || showQuickLoading)) {
          setState(() {
            if (showConfigLoading) _loadingConfig = false;
            if (showQuickLoading) _loadingQuickSettings = false;
          });
        }
      }
      return;
    }
    await Future.wait([
      if (widget.refreshQuickSettings) _loadQuickSettings(silent: silent),
      if (widget.refreshConfig) _loadActiveConfig(silent: silent),
    ]);
  }

  Future<void> _loadQuickSettings(
      {bool silent = false, OpenClashCommandRunner? readRunner}) async {
    if (_readingQuickSettings || _operationBusy) return;
    _readingQuickSettings = true;
    final connectionEpoch = _connectionEpoch;
    final startedEpoch = _quickSettingsMutationEpoch;
    final showLoading =
        !silent || (_quickSettings == null && !_quickSettingsReadFailed);
    if (showLoading) setState(() => _loadingQuickSettings = true);
    try {
      final settings = await _quickSettingsService.load(readRunner: readRunner);
      if (!mounted || connectionEpoch != _connectionEpoch) return;
      if (_applyingQuickSetting != null ||
          startedEpoch != _quickSettingsMutationEpoch) {
        return;
      }
      setState(() {
        _quickSettings = settings;
        _quickSettingsReadFailed = false;
        if (showLoading) _loadingQuickSettings = false;
      });
    } catch (error) {
      if (!mounted ||
          connectionEpoch != _connectionEpoch ||
          startedEpoch != _quickSettingsMutationEpoch ||
          _operationBusy) {
        return;
      }
      setState(() => _quickSettingsReadFailed = true);
      if (!silent) {
        setState(() => _loadingQuickSettings = false);
        AppFeedback.showSnackBar(
          context,
          tr(_formatConfigError('读取快捷设置', error)),
          tone: AppFeedbackTone.error,
        );
      }
    } finally {
      _readingQuickSettings = false;
      if (showLoading && mounted && _loadingQuickSettings) {
        setState(() => _loadingQuickSettings = false);
      }
      if ((connectionEpoch != _connectionEpoch ||
              startedEpoch != _quickSettingsMutationEpoch) &&
          _autoSyncEnabled &&
          widget.refreshQuickSettings &&
          _refreshFuture == null) {
        unawaited(_loadQuickSettings(silent: true));
      }
    }
  }

  Future<void> _loadActiveConfig(
      {bool silent = false, OpenClashCommandRunner? readRunner}) async {
    if (_readingConfig || _operationBusy) return;
    _readingConfig = true;
    final connectionEpoch = _connectionEpoch;
    final mutationEpoch = _configMutationEpoch;
    final showLoading =
        !silent || (_activeConfig == null && !_configReadFailed);
    if (showLoading) {
      cancelFeedbackClear('config');
      setState(() {
        _loadingConfig = true;
        _configMessage = null;
        _configMessageIsError = false;
      });
    }
    try {
      final active = await (widget.loadActiveConfig?.call() ??
          ClashConfigFileService.getActiveConfig(readRunner: readRunner));
      if (!mounted ||
          connectionEpoch != _connectionEpoch ||
          mutationEpoch != _configMutationEpoch ||
          _operationBusy) {
        return;
      }
      setState(() {
        _activeConfig = active;
        if (_configReadFailed) {
          cancelFeedbackClear('config');
          _configMessage = null;
          _configMessageIsError = false;
        }
        _configReadFailed = false;
      });
    } catch (error) {
      if (!mounted ||
          connectionEpoch != _connectionEpoch ||
          mutationEpoch != _configMutationEpoch ||
          _operationBusy) {
        return;
      }
      if (!silent || _activeConfig == null) {
        setState(() {
          _configMessage = silent
              ? error is SshPasswordRequiredException
                  ? '请先在设置页填写并保存 SSH 密码'
                  : '当前配置暂时无法读取，请检查软路由连接和 SSH 设置。'
              : _formatConfigError('读取当前配置', error);
          _configMessageIsError = true;
        });
        if (!silent) _scheduleConfigMessageClear(isError: true);
      }
      _configReadFailed = true;
    } finally {
      _readingConfig = false;
      if (showLoading && mounted) setState(() => _loadingConfig = false);
      if ((connectionEpoch != _connectionEpoch ||
              mutationEpoch != _configMutationEpoch) &&
          _autoSyncEnabled &&
          widget.refreshConfig &&
          _refreshFuture == null) {
        unawaited(_loadActiveConfig(silent: true));
      }
    }
  }

  Future<void> _chooseActiveConfig() async {
    if (_operationBusy || _loadingConfig) return;
    _configMutationEpoch++;
    cancelFeedbackClear('config');
    setState(() {
      _switchingConfig = true;
      _configMessage = null;
      _configMessageIsError = false;
    });

    try {
      final files =
          await (widget.listFiles ?? ClashConfigFileService.listFiles)();
      if (!mounted) return;
      if (files.isEmpty) {
        setState(() {
          _configMessage = '没有找到可切换的 YAML 配置文件';
          _configMessageIsError = true;
        });
        _scheduleConfigMessageClear(isError: true);
        return;
      }

      final selected = await AppPopup.sheet<ClashConfigFile>(
        context: context,
        builder: (context) => YamlConfigPickerSheet(
          files: files,
          activePath: _activeConfig?.file?.path,
        ),
      );
      if (selected == null ||
          !mounted ||
          selected.path == _activeConfig?.file?.path) {
        return;
      }

      final confirmed = await AppPopup.dialog<bool>(
        context: context,
        builder: (dialogContext) => AppDialog(
          title: Text(tr('切换当前配置？')),
          content: Text(tr('将切换到 ${selected.name} 并重启代理服务。重启期间代理会短暂断开。')),
          actions: [
            AppActionButton(
              variant: AppButtonVariant.text,
              onPressed: () => AppPopup.close(dialogContext, false),
              child: Text(tr('取消')),
            ),
            AppActionButton(
              variant: AppButtonVariant.caution,
              onPressed: () => AppPopup.close(dialogContext, true),
              child: Text(tr('切换并重启')),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;

      setState(() {
        _configMessage = '正在切换配置并重启代理服务...';
        _configMessageIsError = false;
      });
      final result = await _restartCoordinator.restart(
        reason: OpenClashRestartReason.activeConfig,
        beforeRestart: () => (widget.activateConfig ??
            ClashConfigFileService.setActiveConfigFile)(selected.path),
        verify: () async {
          final active = await (widget.loadActiveConfig ??
              ClashConfigFileService.getActiveConfig)();
          if (active.file?.path != selected.path) {
            throw StateError('OpenClash did not activate ${selected.name}');
          }
        },
      );
      final active = await (widget.loadActiveConfig ??
          ClashConfigFileService.getActiveConfig)();
      if (!mounted) return;
      final switchConfirmed =
          result.success && active.file?.path == selected.path;
      setState(() {
        _activeConfig = active;
        _configMessage = switchConfirmed
            ? '已切换到 ${selected.name}'
            : result.changesPersisted
                ? '配置已切换，但 代理服务重启失败：${_exceptionMessage(result.error ?? '')}'
                : active.subscriptionMode
                    ? '已发送切换命令，但当前仍显示为订阅模式，请检查 代理服务配置'
                    : '已发送切换命令，但未能确认当前配置已变更';
        _configMessageIsError = !switchConfirmed;
      });
      _scheduleConfigMessageClear(isError: !switchConfirmed);
      ClashDataHub.instance.resetBaseline(clearSnapshot: true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _configMessage = _formatConfigError('切换配置', error);
        _configMessageIsError = true;
      });
      _scheduleConfigMessageClear(isError: true);
    } finally {
      if (mounted) {
        setState(() => _switchingConfig = false);
        unawaited(_refreshPage(silent: true));
      }
    }
  }

  Future<void> _editConfig() async {
    if (_operationBusy) return;
    _configMutationEpoch++;
    await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) =>
              widget.editorBuilder?.call(_activeConfig?.file) ??
              ClashConfigEditorPage(
                file: _activeConfig?.file,
                restartCoordinator: _restartCoordinator,
              ),
        ));
    if (mounted) {
      _configMutationEpoch++;
      await _refreshPage();
    }
  }

  Future<void> _restartOpenClash() async {
    if (_operationBusy) return;
    final store = ConnectionSettingsStore.instance;
    final generation = store.deviceGeneration;
    final tool = store.activeDevice?.routerTool ?? _routerTool;
    final clearRuntimeLog = RuntimeLog.files(tool).isNotEmpty &&
        OpenClashRestartCoordinator.readManualLogCleanup(
            await SharedPreferences.getInstance());
    if (!mounted || generation != store.deviceGeneration || _operationBusy) {
      return;
    }
    final password =
        await _requestRestartPassword(clearRuntimeLog: clearRuntimeLog);
    if (password == null ||
        !mounted ||
        _operationBusy ||
        generation != store.deviceGeneration) {
      return;
    }

    final result = _restartCoordinator.canRetry
        ? await _restartCoordinator.retryLast(
            password: password, clearRuntimeLog: clearRuntimeLog)
        : await _restartCoordinator.restart(
            password: password,
            reason: OpenClashRestartReason.manual,
            clearRuntimeLog: clearRuntimeLog,
          );
    if (!mounted) return;
    _showRestartResult(result);
    unawaited(_refreshPage(silent: true));
  }

  Future<String?> _requestRestartPassword(
      {required bool clearRuntimeLog}) async {
    final routerIp = await ClashConfigFileService.routerHost();
    if (routerIp.isEmpty) {
      _showSnack('请先在设置页填写控制器地址', success: false);
      return null;
    }
    final savedPassword = await ClashConfigFileService.savedPassword();
    if (!mounted) return null;
    FocusManager.instance.primaryFocus?.unfocus();
    return AppPopup.dialog<String>(
      context: context,
      builder: (_) => _SshPasswordDialog(
        routerIp: routerIp,
        savedPassword: savedPassword,
        clearRuntimeLog: clearRuntimeLog,
      ),
    );
  }

  void _showRestartResult(OpenClashRestartResult result) {
    if (result.success) {
      _showSnack('代理服务重启成功', success: true);
      return;
    }
    final detail = _exceptionMessage(result.error ?? '未知错误');
    _showSnack(
      result.changesPersisted ? '设置已保存但重启失败：$detail' : '重启失败：$detail',
      success: false,
    );
  }

  Future<void> _flushCache(_DashboardCache cache) async {
    if (_operationBusy) return;
    final store = ConnectionSettingsStore.instance;
    final generation = store.deviceGeneration;
    final service = ClashService.instance;
    final (title, action, message, success, timeout, flush) = switch (cache) {
      _DashboardCache.dns => (
          '清理 DNS 缓存？',
          '清理 DNS 缓存',
          '将清理内核的 DNS 解析缓存。确定继续？',
          'DNS 缓存已清理',
          '清理 DNS 缓存超时，请检查控制器连接',
          service.flushDnsCache,
        ),
      _DashboardCache.fakeIp => (
          '清空 Fake IP 缓存？',
          '清空 Fake IP 缓存',
          '清空后，内核会在下一次 DNS 查询时重新建立 Fake IP 映射。',
          'Fake IP 缓存已清空',
          '清空 Fake IP 缓存超时，请检查控制器连接',
          service.flushFakeIpCache,
        ),
    };
    final confirmed = await _confirmMaintenanceAction(
      title: title,
      confirmText: action,
      message: message,
    );
    if (!confirmed ||
        !mounted ||
        _operationBusy ||
        generation != store.deviceGeneration) {
      return;
    }
    setState(() => _flushingCache = cache);
    try {
      if ((store.activeDevice?.routerTool ?? _routerTool) ==
          RouterTool.singBox) {
        const adapter = SingBoxProxyAdapter();
        await (cache == _DashboardCache.dns
            ? adapter.flushDns(generation)
            : adapter.flushFakeIp(generation));
      } else {
        await flush();
      }
      _showSnack(success, success: true);
    } on TimeoutException {
      _showSnack(timeout, success: false);
    } catch (error) {
      _showSnack('清理失败：${_exceptionMessage(error)}', success: false);
    } finally {
      if (mounted) {
        setState(() => _flushingCache = null);
        unawaited(_refreshPage(silent: true));
      }
    }
  }

  Future<void> _closeAllConnections() async {
    if (_operationBusy) return;
    final store = ConnectionSettingsStore.instance;
    final generation = store.deviceGeneration;
    final confirmed = await _confirmMaintenanceAction(
      title: '关闭所有连接？',
      confirmText: '关闭连接',
      message: '将立即关闭当前所有代理连接，部分应用可能会自动重新连接。确定继续？',
    );
    if (!confirmed ||
        !mounted ||
        _operationBusy ||
        generation != store.deviceGeneration) {
      return;
    }
    setState(() => _closingConnections = true);
    try {
      if ((store.activeDevice?.routerTool ?? _routerTool) ==
          RouterTool.singBox) {
        await const SingBoxProxyAdapter().closeConnections(generation);
      } else {
        await ClashService.instance.closeAllConnections();
      }
      ClashDataHub.instance.resetBaseline(clearSnapshot: true);
      unawaited(
        ClashDataHub.instance
            .refresh(
                force: true,
                includeConnections: false,
                includeProviders: _routerTool.supportsProviderTraffic)
            .then<void>((_) {}, onError: (_) {}),
      );
      _showSnack('所有代理连接已关闭', success: true);
    } on TimeoutException {
      _showSnack('关闭连接超时，请检查控制器连接', success: false);
    } catch (error) {
      _showSnack('关闭连接失败：${_exceptionMessage(error)}', success: false);
    } finally {
      if (mounted) {
        setState(() => _closingConnections = false);
        unawaited(_refreshPage(silent: true));
      }
    }
  }

  Future<bool> _confirmMaintenanceAction({
    required String title,
    required String message,
    required String confirmText,
  }) async {
    if (!mounted) return false;
    final confirmed = await AppPopup.dialog<bool>(
      context: context,
      builder: (dialogContext) => AppDialog(
        title: Text(tr(title)),
        content: Text(tr(message)),
        actions: [
          AppActionButton(
            variant: AppButtonVariant.text,
            onPressed: () => AppPopup.close(dialogContext, false),
            child: Text(tr('取消')),
          ),
          AppActionButton(
            onPressed: () => AppPopup.close(dialogContext, true),
            child: Text(tr(confirmText)),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  Future<void> _changeBaseMode(OpenClashBaseMode mode) async {
    final current = _quickSettings;
    if (current == null ||
        current.baseMode == mode ||
        current.baseMode == OpenClashBaseMode.unknown ||
        mode == OpenClashBaseMode.unknown ||
        current.runVariant == null) {
      return;
    }
    await _applyQuickSetting(
      key: OpenClashQuickSettingKey.baseMode,
      desired: current.copyWith(baseMode: mode),
    );
  }

  Future<void> _changeRunVariant(OpenClashRunVariant variant) async {
    final current = _quickSettings;
    if (current == null ||
        current.runVariant == variant ||
        current.baseMode == OpenClashBaseMode.unknown) {
      return;
    }
    await _applyQuickSetting(
      key: OpenClashQuickSettingKey.runVariant,
      desired: current.copyWith(runVariant: variant),
    );
  }

  Future<void> _changeProxyMode(OpenClashProxyMode mode) async {
    final current = _quickSettings;
    if (current == null || current.proxyMode == mode) return;
    if (mode != OpenClashProxyMode.rule && current.streamUnlockEnabled) {
      _showSnack('请先关闭流媒体解锁', success: false);
      return;
    }
    await _applyQuickSetting(
      key: OpenClashQuickSettingKey.proxyMode,
      desired: current.copyWith(proxyMode: mode),
    );
  }

  Future<void> _changeAreaBypass(OpenClashAreaBypass area) async {
    final current = _quickSettings;
    if (current == null || current.areaBypass == area) return;
    await _applyQuickSetting(
      key: OpenClashQuickSettingKey.areaBypass,
      desired: current.copyWith(areaBypass: area),
    );
  }

  Future<void> _changeSniffer(bool enabled) async {
    final current = _quickSettings;
    if (current == null || current.snifferEnabled == enabled) return;
    await _applyQuickSetting(
      key: OpenClashQuickSettingKey.sniffer,
      desired: current.copyWith(snifferEnabled: enabled),
    );
  }

  Future<void> _changeDnsProxy(bool enabled) async {
    final current = _quickSettings;
    if (current == null || current.dnsProxyEnabled == enabled) return;
    await _applyQuickSetting(
      key: OpenClashQuickSettingKey.dnsProxy,
      desired: current.copyWith(dnsProxyEnabled: enabled),
    );
  }

  Future<void> _changeStreamUnlock(bool enabled) async {
    final current = _quickSettings;
    if (current == null || current.streamUnlockEnabled == enabled) return;
    if (enabled && current.proxyMode != OpenClashProxyMode.rule) {
      _showSnack('流媒体解锁仅支持规则代理模式', success: false);
      return;
    }
    if (enabled && !current.routerSelfProxyEnabled) {
      _showSnack('请先在 OpenClash 中启用路由器本机代理', success: false);
      return;
    }
    if (enabled && !current.streamUnlockSupported) {
      _showSnack('当前 OpenClash 未提供流媒体解锁组件', success: false);
      return;
    }
    await _applyQuickSetting(
      key: OpenClashQuickSettingKey.streamUnlock,
      desired: current.copyWith(streamUnlockEnabled: enabled),
    );
  }

  Future<void> _applyQuickSetting({
    required OpenClashQuickSettingKey key,
    required OpenClashQuickSettings desired,
  }) async {
    final original = _quickSettings;
    if (original == null || _operationBusy) return;
    final connectionEpoch = _connectionEpoch;
    _quickSettingsMutationEpoch++;
    setState(() {
      _applyingQuickSetting = key;
      _quickSettings = desired;
    });

    try {
      final result = await _quickSettingsService.applyChange(
        original: original,
        desired: desired,
        key: key,
      );
      if (!mounted || connectionEpoch != _connectionEpoch) return;
      setState(() =>
          _quickSettings = result.stateUncertain ? null : result.settings);
      if (!result.success) {
        AppFeedback.showSnackBar(
          context,
          tr(_quickSettingFailureMessage(result)),
          tone: AppFeedbackTone.error,
        );
      }
    } catch (error) {
      if (!mounted || connectionEpoch != _connectionEpoch) return;
      setState(() => _quickSettings = original);
      AppFeedback.showSnackBar(
        context,
        tr('应用失败：${_exceptionMessage(error)}'),
        tone: AppFeedbackTone.error,
      );
    } finally {
      if (mounted) {
        _quickSettingsMutationEpoch++;
        setState(() => _applyingQuickSetting = null);
        unawaited(_refreshPage(silent: true));
      }
    }
  }

  String _quickSettingFailureMessage(
    OpenClashQuickSettingApplyResult result,
  ) {
    if (result.stateUncertain) {
      return '应用结果未确认，请检查代理服务状态后重试';
    }
    final reason = switch (result.errorCode) {
      'unsupported_feature' => '当前代理软件尚不支持此功能',
      'settings_changed' => '配置可能已改变，请刷新状态后重试',
      'ssh_password_required' => '请先在设置页填写并保存 SSH 密码',
      'uci_missing' => '当前环境缺少 UCI 工具',
      'curl_missing' => '当前环境缺少 Curl 工具',
      'ruby_missing' => '当前环境缺少 Ruby，无法安全修改运行时配置',
      'core_offline' => 'Mihomo 当前未运行',
      'runtime_config_missing' => '未找到 OpenClash 生成的运行时配置',
      'restart_unavailable' => '当前环境无法重启代理服务',
      'firewall_reload_missing' => '当前环境不支持 OpenClash 防火墙重载',
      'unsupported_run_mode' => '当前运行模式不支持快捷切换',
      'stream_requires_rule' => '流媒体解锁仅支持规则代理模式',
      'stream_requires_router_proxy' => '请先在 OpenClash 中启用路由器本机代理',
      'stream_component_missing' => '当前 OpenClash 未提供流媒体解锁组件',
      'backup_failed' => '无法创建设置备份',
      'runtime_modify_failed' => '运行时配置修改失败',
      'hot_reload_failed' => 'Mihomo 热重载失败',
      'controller_not_configured' => '请先在设置页填写 Clash 控制器地址',
      'controller_unauthorized' => 'Clash 控制器 Token 错误',
      'controller_bad_request' => 'Mihomo 拒绝了配置请求',
      'controller_rejected' => 'Clash 控制器拒绝了请求',
      'controller_timeout' => '连接 Clash 控制器超时',
      'controller_unreachable' => '无法连接 Clash 控制器',
      'controller_api_failed' => 'Clash 控制器 API 调用失败，请检查控制器地址与 Token',
      'firewall_reload_failed' => 'OpenClash 防火墙重载失败',
      'persist_failed' => 'OpenClash 设置保存失败',
      'verification_failed' => '重新读取后设置未生效',
      'core_health_failed' => 'Mihomo 未能连续通过健康检查',
      'restart_failed' => '代理服务重启或上线验证失败',
      'pid_changed' => '检测到 Mihomo 进程发生变化',
      'backup_missing' => '设置事务备份已丢失',
      'incomplete_response' => '路由器没有返回完整操作结果',
      'rollback_failed' => '实际状态可能不完整，请检查 OpenClash',
      _ => '当前环境无法完成设置',
    };
    final detail = result.errorDetail?.trim();
    final reasonWithDetail =
        detail == null || detail.isEmpty ? reason : '$reason（$detail）';
    if (result.changesPersisted) {
      return result.canRetry
          ? '设置已保存，但代理服务未恢复正常：$reasonWithDetail。可使用重启按钮重试'
          : '设置已保存，但代理服务未恢复正常：$reasonWithDetail';
    }
    if (result.rollbackAttempted && result.rollbackSucceeded) {
      return '应用失败，已恢复原设置：$reasonWithDetail';
    }
    if (result.rollbackAttempted) {
      return '应用失败且未能完整回滚：$reasonWithDetail';
    }
    return '应用失败：$reasonWithDetail';
  }

  String get _restartStatusLabel => switch (_restartCoordinator.phase) {
        OpenClashRestartPhase.saving => '正在保存设置...',
        OpenClashRestartPhase.restarting => '正在重启代理服务...',
        OpenClashRestartPhase.waitingForOnline => '等待代理服务上线...',
        OpenClashRestartPhase.verifying => '正在验证设置...',
        OpenClashRestartPhase.failed when _restartCoordinator.canRetry =>
          '重试重启',
        _ => '重启代理服务',
      };

  bool get _showAppBarActivity =>
      _operationBusy ||
      (widget.refreshConfig && _loadingConfig) ||
      (widget.refreshQuickSettings && _loadingQuickSettings);

  String get _appBarActivityLabel {
    if (_restartCoordinator.isBusy) return _restartStatusLabel;
    if (_applyingQuickSetting != null) return '正在应用设置...';
    if (_switchingConfig) return '处理中';
    if (_flushingCache != null) return '清理中';
    if (_closingConnections) return '关闭中';
    return '正在读取...';
  }

  String _formatConfigError(String action, Object error) {
    if (error is SshPasswordRequiredException) {
      return '$action失败：请先在设置页填写并保存 SSH 密码';
    }
    return '$action失败：${_exceptionMessage(error)}';
  }

  String _exceptionMessage(Object error) =>
      error.toString().replaceFirst(RegExp(r'^Exception: '), '');

  void _showSnack(String message, {required bool success}) {
    if (!mounted) return;
    AppFeedback.showSnackBar(
      context,
      tr(message),
      tone: success ? AppFeedbackTone.success : AppFeedbackTone.error,
    );
  }

  void _scheduleConfigMessageClear({required bool isError}) {
    scheduleFeedbackClear(
      'config',
      isError: isError,
      clear: () => setState(() {
        _configMessage = null;
        _configMessageIsError = false;
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final language = AppLocaleScope.watch(context).language;
    final palette = AppPalette.of(context);
    return widget.builder(
        context,
        DashboardControlCards(
          trustNotice: _sshRejected
              ? SshTrustCard(busy: _reviewingTrust, onReview: _reviewTrust)
              : null,
          activityLabel: _showAppBarActivity ? tr(_appBarActivityLabel) : null,
          refresh: _refreshPage,
          supportsYaml: _routerTool.supportsSshManagement,
          supportsQuickSettings: _routerTool.supportsClashQuickSettings &&
              (_quickSettings == null ||
                  OpenClashQuickSettingKey.values
                      .any(_quickSettings!.supports)),
          currentYaml: _yamlCard.resolve(
              (
                language,
                palette,
                _activeConfig,
                _loadingConfig,
                _switchingConfig,
                _operationBusy,
                _configMessage,
                _configMessageIsError
              ),
              () => CurrentYamlCard(
                    activeConfig: _activeConfig,
                    loading: _loadingConfig,
                    switching: _switchingConfig,
                    operationBusy: _operationBusy,
                    message: _configMessage,
                    messageIsError: _configMessageIsError,
                    cardBg: palette.surface,
                    cardBorder: palette.border,
                    textColor: palette.textPrimary,
                    hintColor: palette.textSecondary,
                    onRefresh: () => unawaited(_loadActiveConfig()),
                    onSwitch: _chooseActiveConfig,
                    onEdit: _editConfig,
                  )),
          operations: _operationsCard.resolve(
              (
                language,
                _restartStatusLabel,
                _routerTool,
                _operationBusy,
                _flushingCache,
                _closingConnections
              ),
              () => ClashOperationsCard(
                    restartLabel: _restartStatusLabel,
                    canRestart: _routerTool.supportsServiceRestart,
                    busy: _operationBusy,
                    flushingDns: _flushingCache == _DashboardCache.dns,
                    flushingFakeIp: _flushingCache == _DashboardCache.fakeIp,
                    closingConnections: _closingConnections,
                    onRestart: _restartOpenClash,
                    onFlushDns: () => _flushCache(_DashboardCache.dns),
                    onFlushFakeIp: () => _flushCache(_DashboardCache.fakeIp),
                    onCloseConnections: _closeAllConnections,
                  )),
          quickSettings: _quickCard.resolve(
              (
                language,
                palette,
                _quickSettings,
                _quickSettingsReadFailed,
                _routerTool,
                _operationBusy
              ),
              () => OpenClashQuickSettingsCard(
                    settings: _quickSettings,
                    routerTool: _routerTool,
                    readFailed: _quickSettingsReadFailed,
                    busy: _operationBusy,
                    cardBg: palette.surface,
                    cardBorder: palette.border,
                    textColor: palette.textPrimary,
                    hintColor: palette.textSecondary,
                    onBaseModeChanged: _changeBaseMode,
                    onRunVariantChanged: _changeRunVariant,
                    onProxyModeChanged: _changeProxyMode,
                    onAreaBypassChanged: _changeAreaBypass,
                    onSnifferChanged: _changeSniffer,
                    onDnsProxyChanged: _changeDnsProxy,
                    onStreamUnlockChanged: _changeStreamUnlock,
                  )),
        ));
  }
}

class DashboardControlCards {
  final Widget? trustNotice;
  final Widget currentYaml, operations, quickSettings;
  final bool supportsYaml;
  final bool supportsQuickSettings;
  final String? activityLabel;
  final Future<void> Function() refresh;
  const DashboardControlCards(
      {this.trustNotice,
      this.supportsYaml = true,
      this.supportsQuickSettings = true,
      required this.currentYaml,
      required this.operations,
      required this.quickSettings,
      required this.activityLabel,
      required this.refresh});
}

class _SshPasswordDialog extends StatefulWidget {
  final String routerIp;
  final String savedPassword;
  final bool clearRuntimeLog;

  const _SshPasswordDialog({
    required this.routerIp,
    required this.savedPassword,
    required this.clearRuntimeLog,
  });

  @override
  State<_SshPasswordDialog> createState() => _SshPasswordDialogState();
}

class _SshPasswordDialogState extends State<_SshPasswordDialog> {
  final _generation = ConnectionSettingsStore.instance.deviceGeneration;
  late final TextEditingController _controller = TextEditingController(
    text: widget.savedPassword,
  );
  bool _obscure = true;
  bool _saving = false;
  String? _error;

  bool get _hasSavedPassword => widget.savedPassword.isNotEmpty;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    if (_saving) return;
    final password = _controller.text;
    if (password.isEmpty) {
      setState(() => _error = '请填写路由器 SSH 密码');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      ConnectionSettingsStore.instance.requireDeviceGeneration(_generation);
      if (!_hasSavedPassword) {
        await ClashConfigFileService.savePassword(password,
            expectedGeneration: _generation);
      }
      if (mounted) {
        setState(() => _saving = false);
        AppPopup.close(context, password);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '无法保存这台设备的 SSH 密码，请重试';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
        canPop: !_saving,
        child: AppDialog(
          title: Text(tr('重启代理服务？')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Text(
                '@${widget.routerIp}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              Text(tr('重启期间，代理连接会短暂中断。')),
              if (widget.clearRuntimeLog) Text(tr('本次会先清空代理运行日志。')),
              if (_hasSavedPassword)
                Text(tr('将使用当前设备已保存的 SSH 密码。'))
              else ...[
                Text(tr('输入的密码会保存在 Proxly 的设备设置中。')),
                TextField(
                  controller: _controller,
                  autofocus: true,
                  obscureText: _obscure,
                  onSubmitted: (_) => _confirm(),
                  decoration: InputDecoration(
                    labelText: tr('路由器 SSH 密码'),
                    errorText: _error == null ? null : tr(_error!),
                    suffixIcon: AppIconButton(
                      tooltip: tr(_obscure ? '显示密码' : '隐藏密码'),
                      onPressed: () => setState(() => _obscure = !_obscure),
                      icon: Icon(
                        _obscure
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          actions: [
            AppActionButton(
              variant: AppButtonVariant.text,
              onPressed: _saving ? null : () => AppPopup.close(context),
              child: Text(tr('取消')),
            ),
            AppActionButton(
              variant: AppButtonVariant.caution,
              loading: _saving,
              loadingLabel: tr('正在保存路由器密码'),
              onPressed: _confirm,
              child: Text(tr('立即重启')),
            ),
          ],
        ));
  }
}
