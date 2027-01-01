part of '../../pages/clash_config_editor_page.dart';

class YamlEditorSelectionToolbar extends StatelessWidget {
  final TextSelectionToolbarAnchors anchors;
  final CodeLineEditingController controller;
  final bool editable;
  final FocusNode focusNode;
  final VoidCallback onDismiss;

  const YamlEditorSelectionToolbar({
    super.key,
    required this.anchors,
    required this.controller,
    required this.editable,
    required this.focusNode,
    required this.onDismiss,
  });

  void _finish(VoidCallback action) {
    action();
    onDismiss();
    if (!focusNode.hasFocus) focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final hasSelection = !controller.selection.isCollapsed;
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: anchors,
      buttonItems: [
        if (editable && hasSelection)
          ContextMenuButtonItem(
            type: ContextMenuButtonType.cut,
            onPressed: () => _finish(controller.cut),
          ),
        if (hasSelection)
          ContextMenuButtonItem(
            type: ContextMenuButtonType.copy,
            onPressed: () => _finish(() => unawaited(controller.copy())),
          ),
        if (editable)
          ContextMenuButtonItem(
            type: ContextMenuButtonType.paste,
            onPressed: () => _finish(controller.paste),
          ),
        ContextMenuButtonItem(
          type: ContextMenuButtonType.selectAll,
          onPressed: () => _finish(controller.selectAll),
        ),
      ],
    );
  }
}

class YamlEditorShortcutBar extends StatelessWidget {
  final CodeLineEditingController controller;
  final FocusNode focusNode;
  final bool enabled;

  const YamlEditorShortcutBar({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.enabled,
  });

  void _run(VoidCallback action) {
    if (!enabled) return;
    action();
  }

  @override
  Widget build(BuildContext context) {
    AppLocaleScope.watch(context);
    return CodeEditorTapRegion(
      child: TextFieldTapRegion(
        child: ExcludeFocus(
          child: Container(
            key: const ValueKey('yaml_editor_shortcut_bar'),
            height: 80,
            decoration: BoxDecoration(
              color: AppPalette.of(context).inputBackground,
              border: Border(
                top: BorderSide(color: AppPalette.of(context).border, width: 1),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
              child: Row(
                children: [
                  _EditorFunctionPad(
                    enabled: enabled,
                    onIndent: () => _run(() {
                      controller.applyIndent();
                      controller.applyIndent();
                    }),
                  ),
                  const _ShortcutDivider(),
                  _EditorArrowPad(
                    enabled: enabled,
                    onMove: (direction) => _run(
                      () => controller.moveCursor(direction),
                    ),
                  ),
                  const _ShortcutDivider(),
                  Expanded(
                    child: _EditorSymbolPad(
                      enabled: enabled,
                      onInsert: (symbol) => _run(
                        () => controller.replaceSelection(symbol),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EditorFunctionPad extends StatelessWidget {
  final bool enabled;
  final VoidCallback onIndent;

  const _EditorFunctionPad({
    required this.enabled,
    required this.onIndent,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 42,
      height: 68,
      child: Center(
        child: _EditorTextKey(
          key: const ValueKey('yaml_key_tab'),
          label: 'TAB',
          tooltip: tr('增加缩进'),
          enabled: enabled,
          onPressed: onIndent,
        ),
      ),
    );
  }
}

class _EditorArrowPad extends StatelessWidget {
  final bool enabled;
  final ValueChanged<AxisDirection> onMove;

  const _EditorArrowPad({required this.enabled, required this.onMove});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 108,
      height: 68,
      child: Stack(
        children: [
          Positioned(
            left: 36,
            top: 0,
            child: _EditorRepeatIconKey(
              key: const ValueKey('yaml_key_up'),
              icon: Icons.keyboard_arrow_up_rounded,
              tooltip: tr('光标上移'),
              enabled: enabled,
              onPressed: () => onMove(AxisDirection.up),
            ),
          ),
          Positioned(
            left: 0,
            bottom: 0,
            child: _EditorRepeatIconKey(
              key: const ValueKey('yaml_key_left'),
              icon: Icons.keyboard_arrow_left_rounded,
              tooltip: tr('光标左移'),
              enabled: enabled,
              onPressed: () => onMove(AxisDirection.left),
            ),
          ),
          Positioned(
            left: 36,
            bottom: 0,
            child: _EditorRepeatIconKey(
              key: const ValueKey('yaml_key_down'),
              icon: Icons.keyboard_arrow_down_rounded,
              tooltip: tr('光标下移'),
              enabled: enabled,
              onPressed: () => onMove(AxisDirection.down),
            ),
          ),
          Positioned(
            right: 0,
            bottom: 0,
            child: _EditorRepeatIconKey(
              key: const ValueKey('yaml_key_right'),
              icon: Icons.keyboard_arrow_right_rounded,
              tooltip: tr('光标右移'),
              enabled: enabled,
              onPressed: () => onMove(AxisDirection.right),
            ),
          ),
        ],
      ),
    );
  }
}

class _EditorSymbolPad extends StatelessWidget {
  static const _topRow = ['-', ':', '"', "'"];
  static const _bottomRow = ['[', ']', '#', '|'];

  final bool enabled;
  final ValueChanged<String> onInsert;

  const _EditorSymbolPad({required this.enabled, required this.onInsert});

  Widget _row(Iterable<String> symbols) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final symbol in symbols)
          Expanded(
            child: _EditorTextKey(
              key: ValueKey('yaml_key_$symbol'),
              label: symbol,
              tooltip: tr('插入 $symbol'),
              enabled: enabled,
              onPressed: () => onInsert(symbol),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 68,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [_row(_topRow), _row(_bottomRow)],
      ),
    );
  }
}

class _EditorTextKey extends StatelessWidget {
  final String label;
  final String tooltip;
  final bool enabled;
  final VoidCallback onPressed;

  const _EditorTextKey({
    super.key,
    required this.label,
    required this.tooltip,
    required this.enabled,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: Material(
          color: Colors.transparent,
          child: AppInkWell(
            canRequestFocus: false,
            onTap: enabled ? onPressed : null,
            borderRadius: BorderRadius.circular(4),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 38, minHeight: 34),
              child: Center(
                child: Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    color: enabled
                        ? AppPalette.of(context).textPrimary
                        : AppPalette.of(context).textSecondary,
                    fontSize: label == 'TAB' ? 12 : 16,
                    fontFamily: 'ProxlyMono',
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EditorRepeatIconKey extends StatefulWidget {
  final IconData icon;
  final String tooltip;
  final bool enabled;
  final VoidCallback onPressed;

  const _EditorRepeatIconKey({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.enabled,
    required this.onPressed,
  });

  @override
  State<_EditorRepeatIconKey> createState() => _EditorRepeatIconKeyState();
}

class _EditorRepeatIconKeyState extends State<_EditorRepeatIconKey> {
  Timer? _repeatTimer;

  @override
  void didUpdateWidget(covariant _EditorRepeatIconKey oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled && !widget.enabled) _stopRepeating();
  }

  @override
  void dispose() {
    _stopRepeating();
    super.dispose();
  }

  void _startRepeating() {
    if (!widget.enabled) return;
    widget.onPressed();
    _repeatTimer?.cancel();
    _repeatTimer = Timer.periodic(
      const Duration(milliseconds: 75),
      (_) => widget.onPressed(),
    );
  }

  void _stopRepeating() {
    _repeatTimer?.cancel();
    _repeatTimer = null;
  }

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.tooltip,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.enabled ? widget.onPressed : null,
        onLongPressStart: widget.enabled ? (_) => _startRepeating() : null,
        onLongPressEnd: widget.enabled ? (_) => _stopRepeating() : null,
        onLongPressCancel: widget.enabled ? _stopRepeating : null,
        child: SizedBox(
          width: 36,
          height: 34,
          child: Icon(
            widget.icon,
            size: 22,
            color: widget.enabled
                ? AppPalette.of(context).textPrimary
                : AppPalette.of(context).textSecondary,
          ),
        ),
      ),
    );
  }
}

class _ShortcutDivider extends StatelessWidget {
  const _ShortcutDivider();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 1,
      height: 52,
      margin: const EdgeInsets.symmetric(horizontal: 4),
      color: AppPalette.of(context).border,
    );
  }
}
