import '../widgets/app_buttons.dart';
import '../widgets/app_popup.dart';
import 'dart:async';
import 'dart:collection';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:re_editor/re_editor.dart';
import 'package:re_highlight/languages/yaml.dart';
import 'package:re_highlight/styles/atom-one-dark.dart';
import 'package:re_highlight/styles/atom-one-light.dart';

import '../l10n/app_locale.dart';
import '../services/app_platform.dart';
import '../services/clash_config_file_service.dart';
import '../services/openclash_restart_coordinator.dart';
import '../services/sftp_support_service.dart';
import '../widgets/sftp_support_notice.dart';
import '../theme/app_theme.dart';
import '../widgets/adaptive_ui.dart';
import '../widgets/app_feedback.dart';
import '../widgets/yaml_file_dialogs.dart';
import '../widgets/yaml_file_actions.dart';
import '../widgets/yaml_config_picker.dart';

part '../features/yaml_config/document_metrics.dart';
part '../features/yaml_config/editor_painting.dart';
part '../features/yaml_config/editor_toolbar.dart';

enum _ExitChoice { cancel, discard, save }

class ClashConfigEditorPage extends StatefulWidget {
  final ClashConfigFile? file;
  final Future<List<ClashConfigFile>> Function()? listFiles;
  final Future<ClashActiveConfig> Function()? loadActiveConfig;
  final YamlFileActions? fileActions;
  final OpenClashRestartCoordinator? restartCoordinator;
  final Future<String> Function(String path)? readFile;
  final Future<void> Function(String path, String content)? writeFile;
  final Future<void> Function(SftpSupportIssue)? installSftp;
  final Future<void> Function(SftpSupportIssue)? verifySftp;

  const ClashConfigEditorPage({
    super.key,
    this.file,
    this.listFiles,
    this.loadActiveConfig,
    this.fileActions,
    this.restartCoordinator,
    this.readFile,
    this.writeFile,
    this.installSftp,
    this.verifySftp,
  });

  @override
  State<ClashConfigEditorPage> createState() => _ClashConfigEditorPageState();
}

({int line, int column}) yamlCursorPosition(CodeLineSelection selection) {
  return (
    line: selection.extentIndex + 1,
    column: selection.extentOffset + 1,
  );
}

class _ClashConfigEditorPageState extends State<ClashConfigEditorPage>
    with TransientFeedbackStateMixin<ClashConfigEditorPage> {
  final _editorController = CodeLineEditingController.fromText(
    '',
    const CodeLineOptions(indentSize: 1),
  );
  late final YamlDocumentHorizontalScrollController
      _editorHorizontalScrollController;
  late final ScrollController _editorVerticalScrollController;
  late final CodeScrollController _editorScrollController;
  final _editorFocusNode = FocusNode();
  late final SelectionToolbarController _selectionToolbarController;

  ClashConfigFile? _file;
  bool _managing = false;
  late final YamlFileActions _fileActions;
  late final OpenClashRestartCoordinator _restartCoordinator;
  bool _loading = true;
  bool _fileLoaded = false;
  bool _saving = false;
  bool _saved = false;
  Timer? _savedTimer;
  bool _offeringSftp = false;

  void _resetSaved() {
    _savedTimer?.cancel();
    _saved = false;
  }

  bool _dirty = false;
  bool _savedDuringSession = false;
  final Set<String> _modifiedPaths = {};
  bool _updatingEditorText = false;
  int _lineCount = 1;
  int _cursorLine = 1;
  int _cursorColumn = 1;
  String _savedText = '';
  String? _error;
  String? _message;
  SftpSupportIssue? _sftpIssue;

  @override
  void initState() {
    super.initState();
    _file = widget.file;
    _fileActions = widget.fileActions ?? YamlFileActions();
    _restartCoordinator =
        widget.restartCoordinator ?? OpenClashRestartCoordinator.instance;
    _editorHorizontalScrollController =
        YamlDocumentHorizontalScrollController();
    _editorVerticalScrollController = ScrollController();
    _editorScrollController = CodeScrollController(
      horizontalScroller: _editorHorizontalScrollController,
      verticalScroller: _editorVerticalScrollController,
    );
    _selectionToolbarController = MobileSelectionToolbarController(
      builder: (
          {required context,
          required anchors,
          required controller,
          required onDismiss,
          required onRefresh}) {
        return YamlEditorSelectionToolbar(
          anchors: anchors,
          controller: controller,
          editable: _fileLoaded && !_loading && !_saving && !_managing,
          focusNode: _editorFocusNode,
          onDismiss: onDismiss,
        );
      },
    );
    _editorController.addListener(_handleEditorChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _dismissKeyboard();
      _loadFile();
    });
  }

  @override
  void dispose() {
    _selectionToolbarController.hide(context);
    _resetSaved();
    disposeTransientFeedback();
    _editorController.dispose();
    _editorScrollController.dispose();
    _editorHorizontalScrollController.dispose();
    _editorVerticalScrollController.dispose();
    _editorFocusNode.dispose();
    super.dispose();
  }

  void _clearEditorFeedback() {
    cancelFeedbackClear('editor_operation');
    _error = null;
    _message = null;
  }

  void _scheduleEditorFeedback({required bool isError}) {
    scheduleFeedbackClear(
      'editor_operation',
      isError: isError,
      clear: () => setState(() {
        _error = null;
        _message = null;
      }),
    );
  }

  void _handleEditorChanged() {
    if (_updatingEditorText) return;
    final text = _editorController.text;
    final nextLineCount = _editorController.lineCount;
    final cursor = yamlCursorPosition(_editorController.selection);
    final nextDirty = text != _savedText;

    if (nextLineCount == _lineCount &&
        cursor.line == _cursorLine &&
        cursor.column == _cursorColumn &&
        nextDirty == _dirty) {
      return;
    }

    setState(() {
      _lineCount = nextLineCount;
      _cursorLine = cursor.line;
      _cursorColumn = cursor.column;
      if (nextDirty) _resetSaved();
      _dirty = nextDirty;
    });
  }

  void _setEditorText(String value) {
    _resetSaved();
    _updatingEditorText = true;
    _editorController.text = value;
    _editorController.clearHistory();
    // re_editor normalizes CRLF/CR to its configured line break. Compare
    // future edits with that loaded representation, not the raw file bytes.
    _savedText = _editorController.text;
    _lineCount = _editorController.lineCount;
    final cursor = yamlCursorPosition(_editorController.selection);
    _cursorLine = cursor.line;
    _cursorColumn = cursor.column;
    _updatingEditorText = false;
  }

  void _dismissKeyboard() {
    if (!mounted) return;
    FocusScope.of(context).unfocus();
    FocusManager.instance.primaryFocus?.unfocus();
    SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
  }

  Future<void> _loadFile() async {
    if (!mounted) return;
    final file = _file;
    if (file == null) {
      setState(() => _loading = false);
      return;
    }
    setState(() {
      _fileLoaded = false;
      _dirty = false;
      _setEditorText('');
      _loading = true;
      _clearEditorFeedback();
      _sftpIssue = null;
    });
    try {
      final content =
          await (widget.readFile ?? ClashConfigFileService.readFile)(
        _file!.path,
      );
      if (!mounted) return;
      setState(() {
        _setEditorText(content);
        _sftpIssue = null;
        _dirty = false;
        _fileLoaded = true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = _formatError('读取文件', e));
    } finally {
      if (mounted) {
        setState(() => _loading = false);
        WidgetsBinding.instance.addPostFrameCallback((_) => _dismissKeyboard());
      }
    }
  }

  Future<bool> _saveFile() async {
    if (_saving || _loading || !_fileLoaded || !_dirty) return false;
    final written = _editorController.text;
    setState(() {
      _saving = true;
      _clearEditorFeedback();
    });
    try {
      await (widget.writeFile ?? ClashConfigFileService.writeTextFile)(
        _file!.path,
        written,
      );
      if (!mounted) return true;
      setState(() {
        _savedText = written;
        _sftpIssue = null;
        _dirty = _editorController.text != written;
        _savedDuringSession = true;
        _modifiedPaths.add(_file!.path);
        _resetSaved();
        _saved = !_dirty;
      });
      if (_dirty) return false;
      _savedTimer = Timer(const Duration(seconds: 3), () {
        if (mounted) setState(() => _saved = false);
      });
      return true;
    } catch (e) {
      if (!mounted) return false;
      setState(() => _error = _formatError('保存', e));
      _scheduleEditorFeedback(isError: true);
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _chooseFileAction() async {
    final action = await AppPopup.sheet<String>(
        context: context,
        builder: (_) => AppOptionsSheet<String>(title: tr('文件管理'), options: [
              AppSheetOption(
                  value: 'upload',
                  label: tr('上传新配置'),
                  icon: Icons.upload_file_outlined),
              AppSheetOption(
                  value: 'rename',
                  label: tr('重命名'),
                  icon: Icons.drive_file_rename_outline,
                  enabled: _file != null),
              AppSheetOption(
                  value: 'export',
                  label: tr('导出当前内容'),
                  icon: Icons.ios_share_rounded,
                  enabled: _fileLoaded),
              AppSheetOption(
                  value: 'delete',
                  label: tr('删除配置'),
                  icon: Icons.delete_outline,
                  enabled: _file != null,
                  destructive: true),
            ]));
    if (!mounted || _saving || _loading || _managing) return;
    switch (action) {
      case 'upload':
        await _uploadFile();
      case 'rename':
        await _renameFile();
      case 'export':
        await _exportFile();
      case 'delete':
        await _deleteFile();
    }
  }

  Future<bool> _confirmPendingChanges({bool exiting = false}) async {
    if (!_dirty) return true;

    final choice = await AppPopup.dialog<_ExitChoice>(
      context: context,
      builder: (context) => AppDialog(
        title: Text(tr('保存对配置的修改？')),
        content: Text('${_file!.name}\n${tr('放弃后将无法恢复未保存的修改。')}'),
        actions: [
          SizedBox(
              width: double.maxFinite,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  OverflowBar(
                    alignment: MainAxisAlignment.spaceEvenly,
                    overflowAlignment: OverflowBarAlignment.center,
                    children: [
                      AppActionButton(
                        variant: AppButtonVariant.text,
                        onPressed: () =>
                            AppPopup.close(context, _ExitChoice.cancel),
                        child: Text(tr('继续编辑')),
                      ),
                      AppActionButton(
                        variant: AppButtonVariant.dangerText,
                        onPressed: () =>
                            AppPopup.close(context, _ExitChoice.discard),
                        child: Text(tr('放弃修改')),
                      ),
                    ],
                  ),
                  AppActionButton(
                    onPressed: () => AppPopup.close(context, _ExitChoice.save),
                    child: Text(tr(exiting ? '保存并退出' : '保存并切换')),
                  ),
                ],
              )),
        ],
      ),
    );

    if (!mounted || choice == null || choice == _ExitChoice.cancel) {
      return false;
    }
    if (choice == _ExitChoice.discard) return true;
    return _saveFile();
  }

  Future<void> _handleExit() async {
    if (_saving || _managing) return;
    setState(() => _managing = true);
    try {
      if (!await _confirmPendingChanges(exiting: true) || !mounted) return;
      if (await _needsRestartReminder()) {
        if (!mounted) return;
        final restart = await AppPopup.dialog<bool>(
            context: context,
            builder: (_) => const YamlRestartAfterSaveDialog());
        if (!mounted || restart == null) return;
        if (restart) {
          setState(() => _message = '正在重启代理服务...');
          final result = await _restartCoordinator.restart(
              reason: OpenClashRestartReason.yamlEditor);
          if (!mounted) return;
          if (!result.success) {
            setState(() {
              _message = null;
              _error = _formatError('重启代理服务', result.error ?? '未知错误');
            });
            return;
          }
        }
      }
      if (mounted) Navigator.of(context).pop(_savedDuringSession);
    } finally {
      if (mounted) setState(() => _managing = false);
    }
  }

  Future<bool> _needsRestartReminder() async {
    if (_modifiedPaths.isEmpty) return false;
    setState(() => _message = '正在检查当前配置...');
    try {
      // The edited file can change during a session. Resolve the running
      // configuration at exit instead of treating every saved file as active.
      final active = await (widget.loadActiveConfig ??
          ClashConfigFileService.getActiveConfig)();
      if (active.subscriptionMode || active.file == null) return false;
      final activePath =
          ClashConfigFileService.normalizeConfigFilePath(active.file!.path);
      return _modifiedPaths.any((path) =>
          ClashConfigFileService.normalizeConfigFilePath(path) == activePath);
    } catch (_) {
      if (mounted) {
        AppFeedback.showSnackBar(context, tr('无法确认当前配置；若修改了运行配置，请稍后手动重启代理服务'),
            tone: AppFeedbackTone.error);
      }
      return false;
    } finally {
      if (mounted && _message == '正在检查当前配置...') {
        setState(() => _message = null);
      }
    }
  }

  Future<void> _manage(Future<void> Function() action) async {
    if (_loading || _saving || _managing) return;
    _dismissKeyboard();
    setState(() {
      _managing = true;
      _clearEditorFeedback();
    });
    try {
      await action();
    } catch (error) {
      if (mounted) {
        setState(() => _error = _formatError('文件操作', error));
        _scheduleEditorFeedback(isError: true);
      }
    } finally {
      if (mounted) setState(() => _managing = false);
    }
  }

  Future<void> _chooseFile() => _manage(() async {
        final files =
            await (widget.listFiles ?? ClashConfigFileService.listFiles)();
        if (!mounted) return;
        if (files.isEmpty) {
          setState(() => _message = '没有找到 YAML 配置文件，可上传新配置。');
          return;
        }
        final selected = await AppPopup.sheet<ClashConfigFile>(
            context: context,
            builder: (_) => YamlConfigPickerSheet(
                files: files, activePath: _file?.path, activate: false));
        if (!mounted || selected == null || selected.path == _file?.path) {
          return;
        }
        if (!await _confirmPendingChanges() || !mounted) return;
        _file = selected;
        await _loadFile();
      });

  Future<void> _uploadFile() => _manage(() async {
        if (!await _confirmPendingChanges() || !mounted) return;
        final uploaded = await _fileActions.upload(context);
        if (!mounted || uploaded == null) return;
        _file = uploaded;
        _savedDuringSession = true;
        _modifiedPaths.add(uploaded.path);
        await _loadFile();
      });

  Future<void> _renameFile() => _manage(() async {
        final file = _file;
        if (file == null) return;
        final renamed = await _fileActions.rename(context, file);
        if (!mounted || renamed == null) return;
        setState(() {
          if (_modifiedPaths.remove(file.path)) {
            _modifiedPaths.add(renamed.path);
          }
          _file = renamed;
          _message = '已重命名为 ${renamed.name}';
        });
        _scheduleEditorFeedback(isError: false);
      });

  Future<void> _exportFile() => _manage(() async {
        final file = _file;
        if (file == null || !_fileLoaded) return;
        if (await _fileActions.export(context, file, _editorController.text) &&
            mounted) {
          setState(() => _message = '已导出 ${file.name}');
          _scheduleEditorFeedback(isError: false);
        }
      });

  Future<void> _deleteFile() => _manage(() async {
        final file = _file;
        if (file == null) return;
        if (!await _fileActions.delete(context, file,
                hasUnsavedChanges: _dirty) ||
            !mounted) {
          return;
        }
        setState(() {
          _modifiedPaths.remove(file.path);
          _savedDuringSession = true;
          _file = null;
          _fileLoaded = false;
          _dirty = false;
          _setEditorText('');
          _message = '已删除 ${file.name}';
        });
        _scheduleEditorFeedback(isError: false);
      });

  String _formatError(String action, Object error) {
    if (error is SftpSupportIssue) {
      _sftpIssue = error;
      if (error.canInstall && !_offeringSftp) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _offerSftp(error));
      }
    }
    if (error is SshPasswordRequiredException) {
      return '请先在设置页填写 SSH 密码';
    }
    final detail = error is FormatException ? error.message : error;
    return '$action失败：$detail';
  }

  Future<void> _offerSftp(SftpSupportIssue issue) async {
    if (!mounted ||
        _offeringSftp ||
        _managing ||
        _loading ||
        _saving ||
        !identical(issue, _sftpIssue) ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    _offeringSftp = true;
    try {
      if (await SftpSupportNotice.offer(context, issue) &&
          mounted &&
          identical(issue, _sftpIssue) &&
          await SftpSupportNotice.confirm(context, issue) &&
          mounted &&
          identical(issue, _sftpIssue)) {
        await _recoverSftp(install: true);
      }
    } finally {
      _offeringSftp = false;
    }
  }

  Future<void> _recoverSftp({required bool install}) => _manage(() async {
        final issue = _sftpIssue;
        if (issue == null) return;
        if (install) {
          if (!issue.canInstall) return;
          await (widget.installSftp ??
              ClashConfigFileService.installSftpSupport)(issue);
        } else {
          await (widget.verifySftp ??
              ClashConfigFileService.verifySftpSupport)(issue);
        }
        if (!mounted) return;
        setState(() {
          _sftpIssue = null;
          _clearEditorFeedback();
        });
        if (!_fileLoaded) {
          await _loadFile();
        } else {
          // Never replace an unsaved buffer or replay a failed mutation implicitly.
          setState(() => _message = 'SFTP 已可用，请重新执行刚才的文件操作。');
          _scheduleEditorFeedback(isError: false);
        }
      });

  @override
  Widget build(BuildContext context) {
    AppLocaleScope.watch(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    final systemBottomInset = MediaQuery.paddingOf(context).bottom;
    final editorBottomInset =
        keyboardInset > 0 ? keyboardInset : systemBottomInset;

    return PopScope(
      // Dirty or saved sessions use the explicit back action so neither the
      // save/discard choice nor the restart reminder can be bypassed on iOS.
      canPop: AppPlatform.isIOS &&
          !_dirty &&
          !_saving &&
          !_managing &&
          !_savedDuringSession,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _handleExit();
      },
      child: Scaffold(
        backgroundColor: AppPalette.of(context).surface,
        resizeToAvoidBottomInset: false,
        appBar: AppBar(
          backgroundColor: AppPalette.of(context).pageBackground,
          foregroundColor: AppPalette.of(context).textPrimary,
          systemOverlayStyle: SystemUiOverlayStyle(
            statusBarColor: AppPalette.of(context).pageBackground,
            statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
            statusBarBrightness: Theme.of(context).brightness,
          ),
          elevation: 0,
          scrolledUnderElevation: 0,
          leading: AppIconButton(
            tooltip: MaterialLocalizations.of(context).backButtonTooltip,
            icon: Icon(
              Icons.arrow_back_rounded,
              color: AppPalette.of(context).textPrimary,
            ),
            onPressed: _handleExit,
          ),
          title: AppActionButton(
            variant: AppButtonVariant.text,
            key: const ValueKey('yaml_editor_file_picker'),
            onPressed: _loading || _saving || _managing ? null : _chooseFile,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Flexible(
                  child: Text(_file?.name ?? tr('选择 YAML 配置'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: AppPalette.of(context).textPrimary))),
              Icon(Icons.expand_more_rounded,
                  size: 18, color: AppPalette.of(context).textPrimary),
            ]),
          ),
          centerTitle: true,
          actions: [
            YamlEditorSaveButton(
              dirty: _dirty,
              loading: _loading,
              saving: _saving,
              saved: _saved,
              enabled: _fileLoaded && !_managing,
              onSave: _saveFile,
            ),
            AppIconButton(
              key: const ValueKey('yaml_editor_file_actions'),
              tooltip: tr('文件管理'),
              icon: const Icon(Icons.more_vert_rounded),
              onPressed:
                  _saving || _loading || _managing ? null : _chooseFileAction,
            ),
          ],
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(31),
            child: YamlEditorHeaderInfo(
              lineCount: _lineCount,
              cursorLine: _cursorLine,
              cursorColumn: _cursorColumn,
            ),
          ),
        ),
        body: ColoredBox(
          color: AppPalette.of(context).inputBackground,
          child: AnimatedPadding(
            key: const ValueKey('yaml_editor_keyboard_inset'),
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            padding: EdgeInsets.only(bottom: editorBottomInset),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_file == null && !_loading)
                  _InfoBanner(
                      message: '选择 YAML 或上传新配置开始编辑',
                      color: AppPalette.of(context).textSecondary,
                      actionLabel: '上传',
                      onAction: _managing ? null : _uploadFile,
                      compact: true),
                if (_sftpIssue != null)
                  SftpSupportNotice(
                    issue: _sftpIssue!,
                    busy: _managing || _loading || _saving,
                    onRetry: () => _recoverSftp(install: false),
                  ),
                if (_error != null &&
                    (_sftpIssue == null ||
                        !_error!.contains(tr(_sftpIssue!.message))))
                  _InfoBanner(
                    message: _error!,
                    color: AppPalette.of(context).error,
                    actionLabel:
                        !_fileLoaded && !_loading && !_managing ? '重试' : null,
                    onAction: !_fileLoaded && !_loading && !_managing
                        ? _loadFile
                        : null,
                    compact: true,
                  ),
                if (_message != null)
                  _InfoBanner(
                    message: _message!,
                    color: AppPalette.of(context).success,
                    compact: true,
                  ),
                Expanded(
                  // The outer padding already consumes the bottom safe area.
                  child: MediaQuery.removePadding(
                      context: context,
                      removeBottom: AppPlatform.isIOS,
                      child: _YamlEditorSurface(
                        controller: _editorController,
                        scrollController: _editorScrollController,
                        horizontalScrollController:
                            _editorHorizontalScrollController,
                        focusNode: _editorFocusNode,
                        toolbarController: _selectionToolbarController,
                        loading: _loading,
                        enabled: _fileLoaded && !_saving && !_managing,
                        cursorLine: _cursorLine,
                      )),
                ),
                YamlEditorShortcutBar(
                  controller: _editorController,
                  focusNode: _editorFocusNode,
                  enabled: _fileLoaded && !_loading && !_saving && !_managing,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class YamlEditorHeaderInfo extends StatelessWidget {
  final int lineCount;
  final int cursorLine;
  final int cursorColumn;

  const YamlEditorHeaderInfo({
    super.key,
    required this.lineCount,
    required this.cursorLine,
    required this.cursorColumn,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('yaml_editor_header_info'),
      height: 31,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: AppPalette.of(context).pageBackground,
        border: Border(
          top: BorderSide(color: AppPalette.of(context).border, width: 0.5),
          bottom: BorderSide(color: AppPalette.of(context).border, width: 1),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: AdaptiveSingleLineText(
              tr('总行数：$lineCount'),
              alignment: Alignment.centerLeft,
              style: TextStyle(
                fontSize: 11,
                color: AppPalette.of(context).textSecondary,
              ),
            ),
          ),
          Expanded(
            child: AdaptiveSingleLineText(
              tr('行 $cursorLine，列 $cursorColumn'),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 11,
                color: AppPalette.of(context).textPrimary,
              ),
            ),
          ),
          Expanded(
            child: AdaptiveSingleLineText(
              tr('编码：UTF-8'),
              textAlign: TextAlign.right,
              alignment: Alignment.centerRight,
              style: TextStyle(
                fontSize: 11,
                color: AppPalette.of(context).textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class YamlEditorSaveButton extends StatelessWidget {
  final bool dirty;
  final bool loading;
  final bool saving;
  final bool saved;
  final bool enabled;
  final VoidCallback onSave;

  const YamlEditorSaveButton({
    super.key,
    required this.dirty,
    required this.loading,
    required this.saving,
    this.saved = false,
    required this.enabled,
    required this.onSave,
  });

  @override
  Widget build(BuildContext context) {
    final canSave = dirty && !loading && !saving && enabled;
    return Semantics(
        liveRegion: saved,
        child: AppIconButton(
          key: const ValueKey('yaml_editor_save'),
          tooltip: tr(saved ? '已保存' : '保存'),
          icon: AnimatedSwitcher(
            duration: const Duration(milliseconds: 160),
            child: saving
                ? SizedBox(
                    key: const ValueKey('yaml_editor_saving'),
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  )
                : saved
                    ? Icon(
                        Icons.check_rounded,
                        key: const ValueKey('yaml_editor_saved'),
                        color: AppPalette.of(context).success,
                      )
                    : Icon(
                        Icons.save_rounded,
                        key: const ValueKey('yaml_editor_save_icon'),
                        color: canSave
                            ? AppPalette.of(context).textPrimary
                            : AppPalette.of(context).textDisabled,
                      ),
          ),
          onPressed: canSave ? onSave : null,
        ));
  }
}

class _YamlEditorSurface extends StatefulWidget {
  final CodeLineEditingController controller;
  final CodeScrollController scrollController;
  final YamlDocumentHorizontalScrollController horizontalScrollController;
  final FocusNode focusNode;
  final SelectionToolbarController toolbarController;
  final bool loading;
  final bool enabled;
  final int cursorLine;

  const _YamlEditorSurface({
    required this.controller,
    required this.scrollController,
    required this.horizontalScrollController,
    required this.focusNode,
    required this.toolbarController,
    required this.loading,
    required this.enabled,
    required this.cursorLine,
  });

  @override
  State<_YamlEditorSurface> createState() => _YamlEditorSurfaceState();
}

class _YamlEditorSurfaceState extends State<_YamlEditorSurface> {
  late YamlDocumentMetricsController _document;
  late YamlDocumentWidthCache _widthCache;
  bool _extentUpdateScheduled = false;
  int _extentRevision = 0;

  @override
  void initState() {
    super.initState();
    _document = YamlDocumentMetricsController(widget.controller.text);
    _widthCache = YamlDocumentWidthCache(document: _document);
    widget.controller.addListener(_scheduleExtentUpdate);
  }

  @override
  void didUpdateWidget(covariant _YamlEditorSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_scheduleExtentUpdate);
      widget.controller.addListener(_scheduleExtentUpdate);
      _document = YamlDocumentMetricsController(widget.controller.text);
      _widthCache = YamlDocumentWidthCache(document: _document);
    }
    _scheduleExtentUpdate();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _widthCache.clear();
    _scheduleExtentUpdate();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_scheduleExtentUpdate);
    super.dispose();
  }

  void _scheduleExtentUpdate() {
    if (_extentUpdateScheduled) return;
    _extentUpdateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _extentUpdateScheduled = false;
      if (!mounted) return;
      final metrics =
          YamlEditorLayoutMetrics.forLineCount(widget.controller.lineCount);
      final contentWidth = _widthCache.update(
        text: widget.controller.text,
        style: const TextStyle(
          fontSize: YamlEditorLayoutMetrics.codeFontSize,
          fontFamily: 'ProxlyMono',
        ),
        textScaler: MediaQuery.textScalerOf(context),
        horizontalPadding: metrics.codeLeftPadding + 16,
      );
      if (widget.horizontalScrollController.updateDocumentWidth(contentWidth)) {
        setState(() => _extentRevision++);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    AppLocaleScope.watch(context);
    final metrics =
        YamlEditorLayoutMetrics.forLineCount(widget.controller.lineCount);
    _scheduleExtentUpdate();
    return ColoredBox(
      key: const ValueKey('yaml_editor_fullscreen_surface'),
      color: AppPalette.of(context).surface,
      child: widget.loading
          ? const Center(
              child: CircularProgressIndicator(),
            )
          : Stack(
              clipBehavior: Clip.hardEdge,
              children: [
                Positioned.fill(
                  child: CodeEditor(
                    controller: widget.controller,
                    scrollController: widget.scrollController,
                    focusNode: widget.focusNode,
                    toolbarController: widget.toolbarController,
                    autofocus: false,
                    readOnly: !widget.enabled,
                    showCursorWhenReadOnly: true,
                    wordWrap: false,
                    hint: tr('编辑 YAML 配置'),
                    padding: EdgeInsets.fromLTRB(
                      metrics.codeLeftPadding,
                      10,
                      16 + (_extentRevision.isOdd ? 0.001 : 0),
                      16,
                    ),
                    verticalScrollbarWidth: 8,
                    horizontalScrollbarHeight: 8,
                    chunkAnalyzer: NonCodeChunkAnalyzer(),
                    style: CodeEditorStyle(
                      fontSize: 13,
                      fontHeight: 1.46,
                      fontFamily: 'ProxlyMono',
                      textColor: AppPalette.of(context).textPrimary,
                      hintTextColor: AppPalette.of(context).textSecondary,
                      backgroundColor: AppPalette.of(context).surface,
                      selectionColor: Theme.of(context)
                          .colorScheme
                          .primary
                          .withValues(alpha: .28),
                      cursorColor: AppPalette.of(context).textPrimary,
                      cursorLineColor: AppPalette.of(context).inputBackground,
                      codeTheme: CodeHighlightTheme(
                        languages: {
                          'yaml': CodeHighlightThemeMode(mode: langYaml),
                          'yml': CodeHighlightThemeMode(mode: langYaml),
                        },
                        theme: Theme.of(context).brightness == Brightness.dark
                            ? atomOneDarkTheme
                            : atomOneLightTheme,
                      ),
                    ),
                  ),
                ),
                Positioned.fill(
                  bottom: 8,
                  child: YamlIndentGuideLayer(
                    controller: widget.controller,
                    scrollController: widget.scrollController,
                    metrics: metrics,
                    document: _document,
                  ),
                ),
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 8,
                  width: metrics.gutterWidth,
                  child: YamlLineNumberLayer(
                    controller: widget.controller,
                    scrollController: widget.scrollController,
                    cursorLine: widget.cursorLine,
                    gutterWidth: metrics.gutterWidth,
                  ),
                ),
              ],
            ),
    );
  }
}

class _InfoBanner extends StatelessWidget {
  final String message;
  final Color color;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool compact;

  const _InfoBanner({
    required this.message,
    required this.color,
    this.actionLabel,
    this.onAction,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    AppLocaleScope.watch(context);
    return Container(
      margin: compact ? EdgeInsets.zero : const EdgeInsets.only(bottom: 12),
      padding: EdgeInsets.symmetric(
        horizontal: 14,
        vertical: compact ? 8 : 11,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: compact ? BorderRadius.zero : BorderRadius.circular(12),
        border: compact
            ? Border(
                bottom: BorderSide(
                  color: color.withValues(alpha: 0.32),
                  width: 0.6,
                ),
              )
            : Border.all(
                color: color.withValues(alpha: 0.32),
                width: 0.6,
              ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Text(
              tr(message),
              style: TextStyle(fontSize: 12, color: color),
            ),
          ),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(width: 10),
            AppActionButton(
              variant: AppButtonVariant.text,
              onPressed: onAction,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, AppControlLayout.touchTarget),
              ),
              child: AdaptiveSingleLineText(tr(actionLabel!)),
            ),
          ],
        ],
      ),
    );
  }
}
