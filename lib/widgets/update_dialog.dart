import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:permission_handler/permission_handler.dart';
import 'app_buttons.dart';
import '../l10n/app_locale.dart';
import '../services/app_platform.dart';
import '../services/app_version.dart';
import '../services/release_notes.dart';
import '../services/update_service.dart';
import '../theme/app_theme.dart';
import 'app_popup.dart';
import 'app_feedback.dart';

class UpdateDialog extends StatefulWidget {
  final UpdateInfo info;
  final bool autoTriggered;
  final UpdateService? updateService;
  const UpdateDialog({
    super.key,
    required this.info,
    this.autoTriggered = false,
    this.updateService,
  });

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  static const _ipaShareChannel = MethodChannel('proxly/ipa_share');
  bool _busy = false;
  bool _downloading = false;
  String? _savedIpaPath;
  double _progress = 0;
  String? _error;
  final _cancelled = ValueNotifier(false);
  UpdateService get _updateService =>
      widget.updateService ?? UpdateService.instance;

  @override
  void dispose() {
    // Barrier taps and system back must cancel the download too.
    _cancelled.value = true;
    _cancelled.dispose();
    super.dispose();
  }

  Future<void> _perform(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (_) {
      if (mounted) setState(() => _error = tr('操作失败，请重试'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _startDownload() => _perform(() async {
        if (AppPlatform.supportsApkUpdates) {
          final status = await Permission.requestInstallPackages.status;
          if (!mounted || _cancelled.value) return;
          if (!status.isGranted) {
            await Permission.requestInstallPackages.request();
            return;
          }
        }
        if (!mounted || _cancelled.value) return;
        setState(() {
          _downloading = true;
          _progress = 0;
        });
        try {
          final refresh = Stopwatch()..start();
          void onProgress(double progress) {
            if (!mounted || _cancelled.value || progress == _progress) return;
            if (progress > 0 &&
                progress < 1 &&
                _progress > 0 &&
                progress > _progress &&
                refresh.elapsedMilliseconds < 100) {
              return;
            }
            refresh.reset();
            setState(() => _progress = progress);
          }

          final info = widget.info;
          if (AppPlatform.isIOS) {
            final file = await _updateService.downloadIpa(
              info.ipaUrl,
              info.tag,
              info.sha256,
              onProgress,
              _cancelled,
            );
            if (mounted && !_cancelled.value) {
              setState(() {
                _downloading = false;
                _savedIpaPath = file.path;
              });
            }
            return;
          }

          final file = await _updateService.downloadApk(
            info.apkUrl,
            info.tag,
            info.sha256,
            onProgress,
            _cancelled,
          );
          if (_cancelled.value || !mounted) return;
          await _updateService.installApk(file);
          if (mounted && !_cancelled.value) AppPopup.close(context);
        } catch (error) {
          if (mounted && !_cancelled.value) {
            setState(() {
              _downloading = false;
              _error = tr('下载失败：$error');
            });
          }
        }
      });

  Future<void> _shareIpa(String path) => _perform(
        () => _ipaShareChannel.invokeMethod<void>('shareIpa', path),
      );

  Future<void> _skipVersion() => _perform(() async {
        await _updateService.skipVersion(widget.info.tag);
        if (mounted && !_cancelled.value) AppPopup.close(context);
      });

  Future<void> _disableAutomaticChecks() => _perform(() async {
        await _updateService.setAutomaticCheckEnabled(false);
        if (!mounted || _cancelled.value) return;
        AppFeedback.showSnackBar(context, tr('更新检测已关闭，可在关于页重新开启'),
            tone: AppFeedbackTone.success);
        AppPopup.close(context);
      });

  void _cancel() {
    _cancelled.value = true;
    AppPopup.close(context);
  }

  @override
  Widget build(BuildContext context) {
    AppLocaleScope.watch(context);
    final palette = AppPalette.of(context);
    final version = displayAppVersion(widget.info.tag);
    final savedIpa = _savedIpaPath;
    final title = switch ((savedIpa != null, _downloading)) {
      (true, _) => '下载完成',
      (_, true) => '正在下载 $version',
      _ => '发现新版本 $version',
    };
    return PopScope(
        onPopInvokedWithResult: (didPop, result) {
          if (didPop) _cancelled.value = true;
        },
        child: AppDialog(
          title: Text(tr(title)),
          content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (savedIpa != null)
                  Text(tr('已保存到「文件」中的 Proxly/Downloads。请用自签工具安装。'))
                else if (_downloading)
                  _DownloadingContent(
                      progress: _progress, hintColor: palette.textSecondary)
                else
                  _AvailableContent(
                      body: widget.info.body,
                      hintColor: palette.textSecondary,
                      textColor: palette.textPrimary),
                if (_error != null)
                  Text(_error!, style: TextStyle(color: palette.error)),
                if (_busy && !_downloading) const LinearProgressIndicator(),
              ]),
          actions: savedIpa != null
              ? [
                  AppActionButton(
                    variant: AppButtonVariant.text,
                    onPressed: _busy ? null : _cancel,
                    child: Text(tr('完成')),
                  ),
                  AppActionButton(
                    onPressed: _busy ? null : () => _shareIpa(savedIpa),
                    child: Text(tr('分享 IPA')),
                  ),
                ]
              : _downloading
                  ? [
                      AppActionButton(
                          variant: AppButtonVariant.text,
                          onPressed: _cancel,
                          child: Text(tr('取消下载'))),
                    ]
                  : [
                      if (widget.autoTriggered) ...[
                        AppActionButton(
                            variant: AppButtonVariant.text,
                            onPressed: _busy ? null : _disableAutomaticChecks,
                            child: Text(tr('关闭更新检测'))),
                        AppActionButton(
                            variant: AppButtonVariant.text,
                            onPressed: _busy ? null : _skipVersion,
                            child: Text(tr('跳过此版本'))),
                      ] else
                        AppActionButton(
                            variant: AppButtonVariant.text,
                            onPressed: _cancel,
                            child: Text(tr('取消'))),
                      AppActionButton(
                          onPressed: _busy ? null : _startDownload,
                          child:
                              Text(tr(AppPlatform.isIOS ? '下载 IPA' : '立即更新'))),
                    ],
        ));
  }
}

class _AvailableContent extends StatelessWidget {
  final String? body;
  final Color hintColor;
  final Color textColor;
  const _AvailableContent({
    this.body,
    required this.hintColor,
    required this.textColor,
  });

  @override
  Widget build(BuildContext context) {
    final locale = AppLocaleScope.watch(context).effectiveLocale;
    final notes =
        localizedReleaseNotes(body, languageCode: locale.languageCode);
    if (notes.isEmpty) {
      if (AppPlatform.isIOS) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Text(
          tr('是否立即下载并安装？'),
          style: TextStyle(fontSize: 13, color: hintColor),
        ),
      );
    }

    final palette = AppPalette.of(context);

    final code = AppPalette.codeColors(context);
    final codeBackground = code.background;
    final mdStyle = MarkdownStyleSheet(
      p: TextStyle(fontSize: 13, color: hintColor, height: 1.5),
      h1: TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w700,
        color: textColor,
      ),
      h2: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w700,
        color: textColor,
      ),
      h3: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: textColor,
      ),
      strong: TextStyle(fontWeight: FontWeight.w600, color: textColor),
      em: TextStyle(fontStyle: FontStyle.italic, color: hintColor),
      code: TextStyle(
        fontSize: 12,
        fontFamily: 'monospace',
        color: code.text,
        backgroundColor: codeBackground,
      ),
      codeblockDecoration: BoxDecoration(
        color: codeBackground,
        borderRadius: BorderRadius.circular(6),
      ),
      listBullet: TextStyle(fontSize: 13, color: hintColor),
      blockquoteDecoration: BoxDecoration(
        border: Border(
          left: BorderSide(
            color: palette.textDisabled,
            width: 3,
          ),
        ),
      ),
      blockquotePadding: const EdgeInsets.only(left: 12),
      blockquote: TextStyle(
        fontSize: 13,
        color: hintColor,
        fontStyle: FontStyle.italic,
      ),
      horizontalRuleDecoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: hintColor.withValues(alpha: 0.3), width: 1),
        ),
      ),
    );

    return MarkdownBody(
      data: notes,
      styleSheet: mdStyle,
      onTapLink: (_, __, ___) {},
    );
  }
}

class _DownloadingContent extends StatelessWidget {
  final double progress;
  final Color hintColor;
  const _DownloadingContent({required this.progress, required this.hintColor});

  @override
  Widget build(BuildContext context) {
    AppLocaleScope.watch(context);
    final known = progress >= 0;
    final pct = known ? '${(progress * 100).toInt()}%' : '';
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LinearProgressIndicator(
          value: known ? progress : null,
          backgroundColor: hintColor.withValues(alpha: 0.2),
          valueColor: AlwaysStoppedAnimation<Color>(
            Theme.of(context).colorScheme.primary,
          ),
        ),
        if (known) ...[
          const SizedBox(height: 8),
          Text(pct, style: TextStyle(fontSize: 12, color: hintColor)),
        ],
      ],
    );
  }
}
