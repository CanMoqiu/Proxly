import '../services/connection_panel_preferences.dart';
import '../features/panels/panel_selector.dart';
import '../widgets/app_buttons.dart';
import '../widgets/app_popup.dart';
import '../l10n/app_locale.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../features/app_configuration/app_configuration.dart';
import '../features/app_configuration/app_configuration_actions.dart';
import '../features/storage_management/cache_cleanup_row.dart';
import '../main.dart';
import '../services/openclash_restart_coordinator.dart';
import '../services/ssh_host_trust_service.dart';
import '../services/web_panel_service.dart';
import '../services/web_panel_update_session.dart';
import '../services/app_platform.dart';
import '../theme/app_theme.dart';
import '../widgets/adaptive_ui.dart';
import '../widgets/app_feedback.dart';

class DeveloperOptionsPage extends StatefulWidget {
  const DeveloperOptionsPage({super.key});

  @override
  State<DeveloperOptionsPage> createState() => _DeveloperOptionsPageState();
}

class _DeveloperOptionsPageState extends State<DeveloperOptionsPage> {
  final _pending = <String>{};
  bool _web = false;
  bool _showBall = false;
  bool _showConsoleButton = false;
  bool _clearLogOnRestart = false;
  bool _savingClearLog = false;
  int _trustedSshHosts = 0;
  bool _clearingSshTrust = false;
  String _webPanelVersion = '—';
  final _panelUpdate = WebPanelUpdateSession.instance;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _panelUpdate.addListener(_handlePanelUpdate);
    _loadSettings();
  }

  void _handlePanelUpdate() {
    if (mounted) {
      setState(() {
        if (_panelUpdate.installedVersion != null) {
          _webPanelVersion = _panelUpdate.installedVersion!;
        }
      });
    }
  }

  @override
  void dispose() {
    _panelUpdate.removeListener(_handlePanelUpdate);
    super.dispose();
  }

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _web = prefs.getBool(ConnectionPanelPreferences.useZashboardTabsKey) ??
          false;
      _showBall = prefs.getBool('show_floating_ball') ?? false;
      _showConsoleButton = prefs.getBool('show_console_button') ?? false;
      _clearLogOnRestart =
          OpenClashRestartCoordinator.readManualLogCleanup(prefs);
      _loaded = true;
    });
    _loadTrustedSshHosts();
    try {
      final version = await WebPanelService.getActiveVersion();
      if (mounted) {
        setState(
            () => _webPanelVersion = _panelUpdate.installedVersion ?? version);
      }
    } catch (_) {
      // A missing version must not prevent access to other preferences.
      if (mounted) {
        setState(() => _webPanelVersion = _panelUpdate.installedVersion ?? '—');
      }
    }
  }

  Future<void> _choosePanel(bool choice) async {
    if (choice == _web) return;
    await _savePreference(ConnectionPanelPreferences.useZashboardTabsKey,
        choice, () => _web = choice);
  }

  Future<void> _loadTrustedSshHosts() async {
    try {
      final count = await SshHostTrustService.instance.trustedHostCount();
      if (mounted) setState(() => _trustedSshHosts = count);
    } catch (_) {
      // Trust metadata is optional UI state and must not block this page.
    }
  }

  Future<void> _savePreference(
      String key, bool value, VoidCallback apply) async {
    if (_pending.contains(key)) return;
    setState(() => _pending.add(key));
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setBool(key, value)) {
        throw StateError('Preference write failed');
      }
      if (mounted) apply();
    } catch (_) {
      if (mounted) {
        AppFeedback.showSnackBar(context, tr('保存设置失败，请重试'),
            tone: AppFeedbackTone.error);
      }
    } finally {
      if (mounted) setState(() => _pending.remove(key));
    }
  }

  Future<void> _importConfiguration(AppConfiguration configuration) async {
    await configuration.apply();
    if (configuration.hasPanelSettings) {
      await WebPanelSync.instance
          .reloadAllWebViews()
          .then<void>((_) {})
          .timeout(
            const Duration(seconds: 5),
            onTimeout: () {},
          );
    }
    final prefs = await SharedPreferences.getInstance();
    await AppLocaleController.instance.load();
    if (!mounted) return;
    final showBall = prefs.getBool('show_floating_ball') ?? false;
    ProxlyApp.setThemeModeOf(
        context, AppTheme.modeFromPreference(prefs.get('theme_mode')));
    ProxlyApp.setBallVisibilityOf(context, showBall);
    setState(() {
      _web = prefs.getBool(ConnectionPanelPreferences.useZashboardTabsKey) ??
          false;
      _showBall = showBall;
      _showConsoleButton = prefs.getBool('show_console_button') ?? false;
      _clearLogOnRestart =
          OpenClashRestartCoordinator.readManualLogCleanup(prefs);
    });
  }

  Future<void> _toggleClearLogOnRestart(bool value) async {
    if (_savingClearLog) return;
    setState(() => _savingClearLog = true);
    try {
      await OpenClashRestartCoordinator.setManualLogCleanup(value);
      if (mounted) setState(() => _clearLogOnRestart = value);
    } catch (_) {
      if (mounted) {
        AppFeedback.showSnackBar(context, tr('设置保存失败'),
            tone: AppFeedbackTone.error);
      }
    } finally {
      if (mounted) setState(() => _savingClearLog = false);
    }
  }

  Future<void> _clearSshTrust() async {
    if (_trustedSshHosts == 0 || _clearingSshTrust) return;
    setState(() => _clearingSshTrust = true);
    try {
      final confirmed = await AppPopup.dialog<bool>(
        context: context,
        builder: (dialogContext) => AppDialog(
          title: Text(tr('清除 SSH 信任？')),
          content: Text(tr('清除后，下次执行 YAML、快捷设置或重启操作时，需要重新确认设备指纹。')),
          actions: [
            AppActionButton(
              variant: AppButtonVariant.text,
              onPressed: () => AppPopup.close(dialogContext, false),
              child: Text(tr('取消')),
            ),
            AppActionButton(
              variant: AppButtonVariant.danger,
              onPressed: () => AppPopup.close(dialogContext, true),
              child: Text(tr('清除信任')),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
      await SshHostTrustService.instance.clearAll();
      if (!mounted) return;
      setState(() => _trustedSshHosts = 0);
      AppFeedback.showSnackBar(
        context,
        tr('SSH 信任已清除'),
        tone: AppFeedbackTone.success,
      );
    } catch (_) {
      if (mounted) {
        AppFeedback.showSnackBar(context, tr('清除 SSH 信任失败，请重试'),
            tone: AppFeedbackTone.error);
      }
    } finally {
      if (mounted) setState(() => _clearingSshTrust = false);
    }
  }

  Future<bool> _confirmWebPanelUpdate() async {
    final confirmed = await AppPopup.dialog<bool>(
      context: context,
      builder: (dialogContext) => AppDialog(
        title: Text(tr('确认更新 Zashboard？')),
        content: Text(
          tr(
            AppPlatform.isIOS
                ? 'Zashboard 是内置 Web 控制面板。新版可能影响页面适配，更新后将重新加载面板。'
                : '更新会替换控制台及 Zashboard 模式下的代理和连接界面。更新完成后，Proxly 会自动重启。',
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

  Future<void> _updateWebPanel() async {
    if (_panelUpdate.busy) return;
    if (!_panelUpdate.hasUpdate) {
      try {
        await _panelUpdate.check();
      } catch (_) {}
      return;
    }
    final confirmed =
        _panelUpdate.activationPending || await _confirmWebPanelUpdate();
    if (!confirmed || !mounted) return;
    try {
      await _panelUpdate.install();
    } catch (_) {}
  }

  Widget _panelUpdateControls(AppPalette palette) {
    final primary = Theme.of(context).colorScheme.primary;
    final textColor = palette.textPrimary;
    final hintColor = palette.textSecondary;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  tr('Zashboard 面板更新'),
                  style: TextStyle(
                    fontSize: 15,
                    color: textColor,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                _webPanelVersion,
                style: TextStyle(
                  fontSize: 11,
                  color: hintColor,
                ),
              ),
            ],
          ),
          if (_panelUpdate.phase == WebPanelUpdatePhase.downloading ||
              _panelUpdate.phase == WebPanelUpdatePhase.installing) ...[
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: _panelUpdate.progress,
                backgroundColor: palette.inputBackground,
                valueColor: AlwaysStoppedAnimation(primary),
                minHeight: 6,
              ),
            ),
          ],
          if (_panelUpdate.message != null) ...[
            const SizedBox(height: 10),
            Text(
              tr(_panelUpdate.message!),
              style: TextStyle(
                fontSize: 12,
                color: _panelUpdate.phase == WebPanelUpdatePhase.failed
                    ? palette.error
                    : palette.success,
              ),
            ),
          ],
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: AppActionButton(
              onPressed: _updateWebPanel,
              loading: _panelUpdate.busy,
              icon: Builder(
                  builder: (context) => SvgPicture.asset(
                        'assets/icons/panel-update.svg',
                        width: AppControlLayout.compactIcon,
                        height: AppControlLayout.compactIcon,
                        colorFilter: ColorFilter.mode(
                          IconTheme.of(context).color ??
                              Theme.of(context).colorScheme.normalAction.onFill,
                          BlendMode.srcIn,
                        ),
                        excludeFromSemantics: true,
                      )),
              child: Text(tr(_panelUpdate.busy
                  ? (_panelUpdate.phase == WebPanelUpdatePhase.checking
                      ? '检测中…'
                      : '更新中')
                  : (_panelUpdate.hasUpdate ? '更新' : '检测版本'))),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    AppLocaleScope.watch(context);
    final palette = AppPalette.of(context);
    final bgColor = palette.pageBackground;
    final dividerColor = palette.border;
    final textColor = palette.textPrimary;
    final hintColor = palette.textSecondary;

    return Scaffold(
      backgroundColor: bgColor,
      appBar: AppBar(
        backgroundColor: bgColor,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: AppIconButton(
          tooltip: MaterialLocalizations.of(context).backButtonTooltip,
          icon: Icon(Icons.arrow_back_rounded, color: textColor),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          tr('高级选项'),
          style: AppControlLayout.pageTitle,
        ),
        centerTitle: true,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(0.5),
          child: Container(height: 0.5, color: dividerColor),
        ),
      ),
      body: !_loaded
          ? const SizedBox.shrink()
          : SafeArea(
              bottom: false,
              child: AdaptiveContent(
                child: SingleChildScrollView(
                  padding:
                      AdaptiveScrollPadding.page(context, top: 0, bottom: 40),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SettingsSection(title: tr('通用设置'), children: [
                        _PreferenceSwitch(
                          title: tr('显示主题悬浮球'),
                          subtitle: tr('点按切换主题，长按拖动'),
                          value: _showBall,
                          onChanged: _pending.contains('show_floating_ball')
                              ? null
                              : (value) => _savePreference(
                                      'show_floating_ball', value, () {
                                    _showBall = value;
                                    ProxlyApp.setBallVisibilityOf(
                                        context, value);
                                  }),
                        ),
                        _PreferenceSwitch(
                          title: tr('显示控制台按钮'),
                          value: _showConsoleButton,
                          onChanged: _pending.contains('show_console_button')
                              ? null
                              : (value) => _savePreference(
                                  'show_console_button',
                                  value,
                                  () => _showConsoleButton = value),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                          child: AppSettingPickerRow(
                            title: tr('应用语言'),
                            picker: const AppLanguagePicker(compact: true),
                          ),
                        ),
                      ]),
                      SettingsSection(title: tr('面板设置'), children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 12),
                          child: ProxyPanelSelect(
                            useZashboard: _web,
                            onChanged: _pending.contains(
                                    ConnectionPanelPreferences
                                        .useZashboardTabsKey)
                                ? null
                                : _choosePanel,
                          ),
                        ),
                        _panelUpdateControls(palette),
                      ]),
                      SettingsSection(title: tr('运行设置'), children: [
                        _PreferenceSwitch(
                          title: tr('重启前清空代理日志'),
                          value: _clearLogOnRestart,
                          onChanged:
                              _savingClearLog ? null : _toggleClearLogOnRestart,
                        ),
                        ListTile(
                          title: Text(
                            tr('SSH 设备信任'),
                            style: TextStyle(fontSize: 15, color: textColor),
                          ),
                          subtitle: Text(
                            tr(_trustedSshHosts == 0
                                ? '尚未信任 SSH 设备'
                                : '已信任 $_trustedSshHosts 台 SSH 设备'),
                            style: TextStyle(fontSize: 11, color: hintColor),
                          ),
                          trailing: AppActionButton(
                            variant: AppButtonVariant.text,
                            onPressed:
                                _trustedSshHosts == 0 || _clearingSshTrust
                                    ? null
                                    : _clearSshTrust,
                            child: AdaptiveSingleLineText(tr('清除信任')),
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 2,
                          ),
                        ),
                      ]),
                      SettingsSection(title: tr('配置管理'), children: [
                        AppConfigurationActions(onImport: _importConfiguration),
                      ]),
                      if (AppPlatform.isMobile)
                        SettingsSection(
                            title: tr('缓存管理'),
                            children: const [CacheCleanupRow()]),
                    ],
                  ),
                ),
              )),
    );
  }
}

class _PreferenceSwitch extends StatelessWidget {
  const _PreferenceSwitch({
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final details = subtitle;
    return MergeSemantics(
      child: ListTile(
        title: Text(
          title,
          style: TextStyle(fontSize: 15, color: palette.textPrimary),
        ),
        subtitle: details == null
            ? null
            : Text(
                details,
                style: TextStyle(fontSize: 11, color: palette.textSecondary),
              ),
        trailing: Switch(value: value, onChanged: onChanged),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      ),
    );
  }
}
