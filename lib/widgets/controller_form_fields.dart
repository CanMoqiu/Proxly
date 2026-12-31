import 'package:flutter/material.dart';

import 'app_buttons.dart';
import 'dashboard/dashboard_button_style.dart';
import '../core/text/option_label_order.dart';
import '../l10n/app_locale.dart';
import '../services/clash_host_validator.dart';
import '../services/connection_settings_store.dart';
import '../services/router_tool.dart';
import '../theme/app_theme.dart';
import 'adaptive_ui.dart';
import 'app_popup.dart';

String _backendOptionLabel(RouterTool tool) =>
    tr(tool == RouterTool.generic ? 'Mihomo / Clash通用配置' : tool.label);

Future<RouterTool?> showControllerBackendPicker(
  BuildContext context,
  RouterTool? selected,
) {
  FocusScope.of(context).unfocus();
  return AppPopup.sheet<RouterTool>(
    context: context,
    builder: (_) => AppOptionsSheet<RouterTool>(
      title: tr('代理后端'),
      sortByLabel: true,
      selectedValue: selected,
      options: [
        for (final tool in RouterTool.values)
          AppSheetOption(
            value: tool,
            label: _backendOptionLabel(tool),
          ),
      ],
    ),
  );
}

class ControllerFormFields extends StatefulWidget {
  const ControllerFormFields({
    super.key,
    required this.name,
    required this.address,
    required this.port,
    required this.secret,
    required this.sshPort,
    required this.sshSecret,
    required this.backend,
    this.onChooseBackend,
    this.onBackendChanged,
    this.backendPickerEnabled = true,
    this.addressFocus,
    this.enabled = true,
    this.addressError = false,
    this.editedFields = const {},
    this.backendEdited = false,
    this.fillControllerDefaultsOnBlur = false,
    this.fillSshPortDefaultOnBlur = false,
    this.onChanged,
  });

  final TextEditingController name, address, port, secret, sshPort, sshSecret;
  final RouterTool? backend;
  final VoidCallback? onChooseBackend;
  final ValueChanged<RouterTool>? onBackendChanged;
  final bool backendPickerEnabled;
  final FocusNode? addressFocus;
  final bool enabled, addressError;
  final Set<TextEditingController> editedFields;
  final bool backendEdited;
  final bool fillControllerDefaultsOnBlur;
  final bool fillSshPortDefaultOnBlur;
  final ValueChanged<String>? onChanged;

  @override
  State<ControllerFormFields> createState() => _ControllerFormFieldsState();
}

class _ControllerFormFieldsState extends State<ControllerFormFields> {
  bool _showSecret = false;
  bool _showSshSecret = false;

  Widget _backendPicker(BuildContext context, RouterTool? backend) {
    const key = ValueKey('controller_backend_picker');
    final label = tr(switch (backend) {
      null => '自动识别',
      RouterTool.generic => '通用配置',
      _ => backend.label,
    });
    final change = widget.onBackendChanged;
    if (change != null) {
      return AppSelect<RouterTool>(
        key: key,
        value: backend,
        triggerLabel: label,
        options: {
          for (final tool
              in sortOptionsByLabel(RouterTool.values, _backendOptionLabel))
            tool: _backendOptionLabel(tool),
        },
        icon: Icons.dns_outlined,
        tooltip: tr('代理后端'),
        compact: true,
        allowReselect: true,
        onChanged: widget.enabled && widget.backendPickerEnabled
            ? (tool) {
                FocusScope.of(context).unfocus();
                change(tool);
              }
            : null,
      );
    }
    return AppSelectionPicker(
      key: key,
      label: label,
      icon: Icons.dns_outlined,
      tooltip: tr('代理后端'),
      compact: true,
      borderColor: widget.backendEdited ? AppPalette.of(context).warning : null,
      onTap: widget.enabled && widget.backendPickerEnabled
          ? widget.onChooseBackend
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final backend = widget.backend;
    final hasController = backend?.supportsClashApi ?? true;
    final singBox = backend == RouterTool.singBox;
    final sshPortHint = ConnectionSettings.defaultSshPort.toString();
    return Column(
      children: [
        _field('名称', widget.name, '可选', 'controller_name_field'),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: AppSettingPickerRow(
            title: tr('代理后端'),
            picker: _backendPicker(context, backend),
          ),
        ),
        Column(
          spacing: AppControlLayout.rowGap,
          children: [
            _field(
              singBox
                  ? 'API 地址'
                  : hasController
                      ? '控制器地址'
                      : '路由器地址',
              widget.address,
              ClashHostValidator.defaultAddress,
              'controller_address_field',
              focusNode: widget.addressFocus,
              defaultOnBlur: widget.fillControllerDefaultsOnBlur
                  ? () => ClashHostValidator.defaultAddress
                  : null,
              keyboardType: TextInputType.url,
              error: widget.addressError,
            ),
            if (hasController)
              _field(
                singBox ? 'API 端口' : '控制器端口',
                widget.port,
                ClashHostValidator.defaultPort.toString(),
                'controller_port_field',
                defaultOnBlur: widget.fillControllerDefaultsOnBlur
                    ? () =>
                        ClashHostValidator.parseEndpoint(widget.address.text)
                            ?.portText ??
                        ClashHostValidator.defaultPort.toString()
                    : null,
                keyboardType: TextInputType.number,
              ),
            if (hasController)
              _field(
                singBox ? 'API 密钥' : '控制器密钥',
                widget.secret,
                '可选',
                'controller_secret_field',
                obscure: !_showSecret,
                onToggle: () => setState(() => _showSecret = !_showSecret),
              ),
            _field(
              'SSH 端口',
              widget.sshPort,
              sshPortHint,
              'ssh_port_field',
              defaultOnBlur:
                  widget.fillSshPortDefaultOnBlur ? () => sshPortHint : null,
              keyboardType: TextInputType.number,
            ),
            _field(
              'SSH 密钥',
              widget.sshSecret,
              hasController ? '可选' : '连接时需要',
              'ssh_secret_field',
              obscure: !_showSshSecret,
              onToggle: () => setState(() => _showSshSecret = !_showSshSecret),
            ),
          ],
        ),
      ],
    );
  }

  Widget _field(
    String label,
    TextEditingController controller,
    String hint,
    String fieldKey, {
    TextInputType? keyboardType,
    FocusNode? focusNode,
    String Function()? defaultOnBlur,
    bool error = false,
    bool obscure = false,
    VoidCallback? onToggle,
  }) {
    final palette = AppPalette.of(context);
    final labelColor = error ? palette.error : palette.textPrimary;
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    final decoration = theme.inputDecorationTheme;
    final border = decoration.border ?? const OutlineInputBorder();

    InputBorder? editedBorder(InputBorder? themedBorder) {
      if (!widget.editedFields.contains(controller)) return null;
      final shape = themedBorder ?? border;
      return shape.copyWith(
        borderSide: shape.borderSide.copyWith(color: palette.warning),
      );
    }

    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (focused) {
        if (focused) {
          controller.selection =
              TextSelection.collapsed(offset: controller.text.length);
        } else if (defaultOnBlur != null &&
            widget.enabled &&
            controller.text.trim().isEmpty) {
          final value = defaultOnBlur();
          controller.text = value;
          widget.onChanged?.call(value);
        }
      },
      child: TextField(
        key: ValueKey(fieldKey),
        controller: controller,
        focusNode: focusNode,
        enabled: widget.enabled,
        keyboardType: keyboardType,
        textInputAction: fieldKey == 'ssh_secret_field'
            ? TextInputAction.done
            : TextInputAction.next,
        textAlign: TextAlign.start,
        obscureText: obscure,
        autocorrect: false,
        enableSuggestions: false,
        onChanged: widget.onChanged,
        style: TextStyle(fontSize: 14, color: palette.textPrimary),
        decoration: InputDecoration(
          labelText: tr(label),
          labelStyle: TextStyle(fontSize: 14, color: labelColor),
          floatingLabelStyle: WidgetStateTextStyle.resolveWith(
            (states) => TextStyle(
              fontSize: 14,
              color: error
                  ? palette.error
                  : states.contains(WidgetState.focused)
                      ? primary
                      : palette.textSecondary,
            ),
          ),
          floatingLabelBehavior: FloatingLabelBehavior.auto,
          maintainHintSize: false,
          hintFadeDuration: Duration.zero,
          hint: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: const Duration(milliseconds: 240),
            // Let the Material label finish moving before revealing the hint.
            curve: const Interval(.7, 1, curve: Curves.easeOut),
            builder: (context, opacity, child) =>
                Opacity(opacity: opacity, child: child),
            child: Text(
              tr(hint),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.start,
              style: TextStyle(
                fontSize: 14,
                color: Color.alphaBlend(
                  palette.textSecondary.withValues(alpha: .84),
                  palette.surface,
                ),
              ),
            ),
          ),
          isDense: true,
          filled: true,
          border: border,
          enabledBorder: editedBorder(decoration.enabledBorder),
          focusedBorder: editedBorder(decoration.focusedBorder),
          disabledBorder: editedBorder(decoration.disabledBorder),
          constraints: const BoxConstraints(minHeight: 52),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          suffixIconConstraints: const BoxConstraints.tightFor(
              width: AppControlLayout.touchTarget,
              height: AppControlLayout.touchTarget),
          suffixIcon: onToggle == null
              ? null
              : AppIconButton(
                  tooltip: tr(obscure ? '显示' : '隐藏'),
                  iconSize: 17,
                  padding: EdgeInsets.zero,
                  onPressed: widget.enabled ? onToggle : null,
                  icon: Icon(
                    obscure
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                    color: palette.textSecondary,
                  ),
                ),
        ),
      ),
    );
  }
}

class ControllerFormActions extends StatelessWidget {
  const ControllerFormActions({
    super.key,
    required this.onTest,
    required this.testing,
    required this.result,
    required this.success,
    this.onSave,
    this.saving = false,
    this.saveEnabled = true,
  });

  final VoidCallback? onTest;
  final VoidCallback? onSave;
  final bool testing;
  final bool saving;
  final bool saveEnabled;
  final String? result;
  final bool success;

  @override
  Widget build(BuildContext context) {
    final testButton = AppActionButton(
      variant: AppButtonVariant.outlined,
      loading: testing,
      loadingLabel: tr('测试连接'),
      onPressed: saving ? null : onTest,
      style: DashboardButtonStyle.action,
      child: AdaptiveSingleLineText(tr('测试连接')),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        if (onSave == null)
          testButton
        else
          Row(children: [
            Expanded(child: testButton),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: AppActionButton(
                loading: saving,
                loadingLabel: tr('保存'),
                onPressed: testing || !saveEnabled ? null : onSave,
                style: DashboardButtonStyle.action,
                child: AdaptiveSingleLineText(tr('保存')),
              ),
            ),
          ]),
        if (result case final message?)
          ControllerTestFeedback(message: message, success: success),
      ],
    );
  }
}

class ControllerTestFeedback extends StatefulWidget {
  const ControllerTestFeedback({
    super.key,
    required this.message,
    required this.success,
  });

  final String message;
  final bool success;

  @override
  State<ControllerTestFeedback> createState() => _ControllerTestFeedbackState();
}

class _ControllerTestFeedbackState extends State<ControllerTestFeedback> {
  @override
  void initState() {
    super.initState();
    _reveal();
  }

  @override
  void didUpdateWidget(covariant ControllerTestFeedback oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.message != oldWidget.message) _reveal();
  }

  void _reveal() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Scrollable.ensureVisible(
        context,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final color = widget.success ? palette.success : palette.error;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Semantics(
        liveRegion: true,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                widget.success
                    ? Icons.check_circle_outline
                    : Icons.error_outline,
                size: 17,
                color: color,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  tr(widget.message),
                  style: TextStyle(fontSize: 13, color: color),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
