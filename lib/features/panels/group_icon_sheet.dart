import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

import '../../l10n/app_locale.dart';
import '../../widgets/adaptive_ui.dart';
import '../../widgets/app_buttons.dart';
import '../../widgets/app_feedback.dart';
import '../../widgets/app_popup.dart';
import 'group_icon_import.dart';
import 'group_icons.dart';

class GroupIconSheet extends StatefulWidget {
  const GroupIconSheet({
    super.key,
    required this.groups,
    required this.overrides,
    required this.onApply,
  });

  final List<String> groups;
  final Map<String, Map<String, dynamic>> overrides;
  final Future<Map<String, Map<String, dynamic>>> Function(
      Map<String, String?> changes) onApply;

  @override
  State<GroupIconSheet> createState() => _GroupIconSheetState();
}

class _GroupIconSheetState extends State<GroupIconSheet> {
  final _address = TextEditingController();
  late var _items = Map<String, Map<String, dynamic>>.of(widget.overrides);
  final _edits = <String, String>{};
  String? _group;
  String? _localImage;
  String? _previewAddress;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action, String error) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (_) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _apply(Map<String, String?> changes) async {
    final saved = await widget.onApply(changes);
    if (!mounted) return;
    setState(() {
      _items = saved;
      for (final group in changes.keys) {
        _edits.remove(group);
      }
    });
  }

  Future<void> _pickImage({String? group}) => _run(() async {
        final image = await GroupIconFiles.pickImage();
        if (!mounted || image == null) return;
        if (group != null) {
          await _apply({group: image});
        } else {
          _address.clear();
          setState(() {
            _localImage = image;
            _previewAddress = null;
          });
        }
      }, '无法读取图标，请选择不超过 512 KB 的图片。');

  Future<void> _importZashboard() => _run(() async {
        final result = await GroupIconFiles.pickZashboard();
        if (!mounted || result == null) return;
        if (result.icons.isEmpty) {
          setState(() => _error = '配置中没有可导入的组图标。');
          return;
        }
        final confirmed = await AppPopup.dialog<bool>(
          context: context,
          builder: (context) => AppDialog(
            title: Text(tr('导入组图标')),
            content: Text([
              tr('可导入 {count} 个组图标。同名组的图标会被替换，其他设置保持不变。')
                  .replaceAll('{count}', '${result.icons.length}'),
              if (result.skipped > 0)
                tr('已跳过 {count} 个无效图标。')
                    .replaceAll('{count}', '${result.skipped}'),
            ].join('\n')),
            actions: [
              AppActionButton(
                variant: AppButtonVariant.text,
                onPressed: () => AppPopup.close(context, false),
                child: Text(tr('取消')),
              ),
              AppActionButton(
                onPressed: () => AppPopup.close(context, true),
                child: Text(tr('导入')),
              ),
            ],
          ),
        );
        if (!mounted || confirmed != true) return;
        await _apply(result.icons);
        if (!mounted) return;
        if (_items.containsKey(_group)) setState(() => _group = null);
        AppFeedback.showSnackBar(
          context,
          tr('已导入 {count} 个组图标。')
              .replaceAll('{count}', '${result.icons.length}'),
          tone: AppFeedbackTone.success,
        );
      }, '无法导入组图标，请检查 Zashboard 配置文件。');

  Future<void> _add() async {
    final group = _group;
    if (group == null) return;
    final icon = _localImage ?? _address.text.trim();
    if (_localImage == null && !GroupIcons.isImageUrl(icon)) {
      setState(() => _error = '请输入有效的 HTTPS 图片地址。');
      return;
    }
    await _run(() async {
      await _apply({group: icon});
      if (!mounted) return;
      _address.clear();
      setState(() {
        _group = null;
        _localImage = null;
        _previewAddress = null;
      });
    }, '组图标保存失败，请重试。');
  }

  Future<void> _saveAddress(String group, String value) async {
    final address = value.trim();
    if (!GroupIcons.isImageUrl(address)) {
      setState(() => _error = '请输入有效的 HTTPS 图片地址。');
      return;
    }
    await _run(() => _apply({group: address}), '组图标保存失败，请重试。');
  }

  Future<void> _remove(String group) => _run(() async {
        final confirmed = await AppPopup.dialog<bool>(
          context: context,
          builder: (context) => AppDialog(
            title: Text(tr('移除组图标？')),
            content: Text(group),
            actions: [
              AppActionButton(
                variant: AppButtonVariant.text,
                onPressed: () => AppPopup.close(context, false),
                child: Text(tr('取消')),
              ),
              AppActionButton(
                variant: AppButtonVariant.dangerText,
                onPressed: () => AppPopup.close(context, true),
                child: Text(tr('移除图标')),
              ),
            ],
          ),
        );
        if (mounted && confirmed == true) await _apply({group: null});
      }, '组图标保存失败，请重试。');

  Widget _preview(String? source, {required VoidCallback? onTap}) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: AppControlLayout.buttonRadius,
      ),
      child: AppIconButton(
        tooltip: tr('选择图片'),
        onPressed: onTap,
        icon: GroupIcons.image(
            source, const Icon(Icons.photo_outlined, size: 20),
            size: 28),
      ),
    );
  }

  InputDecoration _addressDecoration({bool local = false}) => InputDecoration(
        labelText: tr('图标地址'),
        hintText: local ? tr('本地图标') : 'https://',
        isDense: true,
      );

  Widget _addRow() {
    final available =
        widget.groups.where((group) => !_items.containsKey(group));
    final colors = Theme.of(context).colorScheme;
    return CustomPaint(
      painter: _DashedIconBorder(colors.outlineVariant),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Row(
          spacing: 8,
          children: [
            _preview(_localImage ?? _previewAddress,
                onTap: _busy ? null : () => _pickImage()),
            Expanded(
              child: Column(
                spacing: 5,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AppSelect<String>(
                    options: {for (final group in available) group: group},
                    value: _group,
                    placeholder: tr('选择代理组'),
                    tooltip: tr('选择代理组'),
                    compact: true,
                    onChanged: _busy
                        ? null
                        : (group) => setState(() => _group = group),
                  ),
                  TextField(
                    controller: _address,
                    enabled: !_busy,
                    keyboardType: TextInputType.url,
                    textInputAction: TextInputAction.done,
                    decoration: _addressDecoration(local: _localImage != null),
                    onChanged: (_) => setState(() {
                      _localImage = null;
                      _previewAddress = null;
                      _error = null;
                    }),
                    onTapOutside: (_) {
                      FocusManager.instance.primaryFocus?.unfocus();
                      final address = _address.text.trim();
                      if (GroupIcons.isImageUrl(address)) {
                        setState(() => _previewAddress = address);
                      }
                    },
                    onSubmitted: (_) => _add(),
                  ),
                ],
              ),
            ),
            AppIconButton(
              tooltip: tr('添加组图标'),
              icon: const Icon(Icons.add_rounded),
              onPressed: _busy ||
                      _group == null ||
                      (_localImage == null && _address.text.trim().isEmpty)
                  ? null
                  : _add,
            ),
          ],
        ),
      ),
    );
  }

  Widget _savedRow(String group, String icon) {
    final colors = Theme.of(context).colorScheme;
    final edit = _edits[group];
    final initialValue = GroupIcons.isImageUrl(icon) ? icon : '';
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        border: Border.all(color: colors.outlineVariant),
        borderRadius: AppControlLayout.buttonRadius,
      ),
      child: Row(
        spacing: 8,
        children: [
          _preview(icon, onTap: _busy ? null : () => _pickImage(group: group)),
          Expanded(
            child: Column(
              spacing: 5,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(group, style: Theme.of(context).textTheme.bodySmall),
                TextFormField(
                  key: ValueKey((group, icon)),
                  initialValue: initialValue,
                  enabled: !_busy,
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.done,
                  decoration: _addressDecoration(local: initialValue.isEmpty),
                  onChanged: (value) => setState(() => _edits[group] = value),
                  onFieldSubmitted: (value) => _saveAddress(group, value),
                ),
              ],
            ),
          ),
          if (edit != null && edit.trim() != initialValue)
            AppIconButton(
              tooltip: tr('保存'),
              icon: const Icon(Icons.check_rounded),
              onPressed: _busy ? null : () => _saveAddress(group, edit),
            ),
          AppIconButton(
            tooltip: tr('移除图标'),
            icon: Icon(Icons.delete_outline_rounded, color: colors.error),
            onPressed: _busy ? null : () => _remove(group),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AppSheetHeader(title: tr('代理组图标')),
        const AppSheetDivider.header(),
        Flexible(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
                16, 12, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                _addRow(),
                if (_error case final error?)
                  Text(tr(error),
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error)),
                for (final item in _items.entries)
                  _savedRow(item.key, item.value['icon'] as String),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: AppActionButton(
                    variant: AppButtonVariant.outlined,
                    icon: const Icon(Icons.upload_file_outlined),
                    onPressed: _busy ? null : _importZashboard,
                    child: Text(tr('导入 Zashboard 配置')),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// The add row mirrors the dashed image drop area in Zashboard's editor.
class _DashedIconBorder extends CustomPainter {
  const _DashedIconBorder(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final outline = Path()
      ..addRRect(AppControlLayout.buttonRadius
          .toRRect((Offset.zero & size).deflate(.75)));
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = color;
    for (final length in outline.computeMetrics()) {
      for (var start = 0.0; start < length.length; start += 10) {
        canvas.drawPath(length.extractPath(start, start + 6), stroke);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedIconBorder oldDelegate) =>
      oldDelegate.color != color;
}
