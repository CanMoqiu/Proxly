import 'package:flutter/material.dart';

import '../../l10n/app_locale.dart';
import '../../theme/app_theme.dart';
import '../../widgets/adaptive_ui.dart';
import '../../widgets/sliding_selector.dart';

class ProxyPanelSelect extends StatelessWidget {
  const ProxyPanelSelect(
      {super.key, required this.useZashboard, required this.onChanged});

  final bool useZashboard;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final label = tr('代理与连接面板');
    return AppSettingPickerRow(
      title: label,
      picker: AppSelect<bool>(
        value: useZashboard,
        options: {false: tr('原生'), true: 'Zashboard'},
        fitLongestOption: true,
        tooltip: label,
        compact: true,
        onChanged: onChanged,
      ),
    );
  }
}

class PanelSelector extends StatelessWidget {
  const PanelSelector({
    super.key,
    required this.labels,
    required this.selected,
    required this.onSelected,
    this.count,
    this.counts,
  });

  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelected;
  final String? count;
  final List<int>? counts;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Container(
      height: AppControlLayout.touchTarget,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: palette.inputBackground,
        borderRadius: AppControlLayout.buttonRadius,
        border: Border.all(color: palette.border, width: .5),
      ),
      child: SlidingSelector(
        count: labels.length,
        selected: selected,
        onSelect: onSelected,
        activeColor: scheme.onPrimaryContainer,
        inactiveColor: palette.textSecondary,
        indicatorBuilder: (_) => DecoratedBox(
          decoration: BoxDecoration(
            color: scheme.primaryContainer,
            borderRadius: AppControlLayout.buttonRadius,
            border: Border.all(color: scheme.normalAction.fill, width: 1.2),
          ),
        ),
        itemBuilder: (index, color, _) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(labels[index],
                      style: TextStyle(
                          color: color,
                          fontSize: 12,
                          height: 1.2,
                          fontWeight: selected == index
                              ? FontWeight.w600
                              : FontWeight.normal)),
                  if (counts != null ||
                      (count != null && selected == index)) ...[
                    const SizedBox(width: 4),
                    Text(counts == null ? count! : '${counts![index]}',
                        style:
                            TextStyle(color: color, fontSize: 12, height: 1.2)),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class PanelSearchField extends StatefulWidget {
  const PanelSearchField(
      {super.key,
      this.controller,
      this.active = true,
      this.style,
      required this.decoration,
      required this.onChanged});
  final TextEditingController? controller;
  final bool active;
  final TextStyle? style;
  final InputDecoration decoration;
  final ValueChanged<String> onChanged;

  @override
  State<PanelSearchField> createState() => _PanelSearchFieldState();
}

class _PanelSearchFieldState extends State<PanelSearchField> {
  final _focus = FocusNode();
  bool _keyboardVisible = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = MediaQuery.viewInsetsOf(context).bottom > 0;
    if (_keyboardVisible && !visible) _focus.unfocus();
    _keyboardVisible = visible;
  }

  @override
  void didUpdateWidget(PanelSearchField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.active) _focus.unfocus();
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _focus,
        builder: (_, child) => TextFieldTapRegion(
          consumeOutsideTaps: _focus.hasFocus,
          child: child!,
        ),
        child: TextField(
          focusNode: _focus,
          canRequestFocus: widget.active,
          controller: widget.controller,
          textInputAction: TextInputAction.search,
          onTapOutside: (_) => _focus.unfocus(),
          onSubmitted: (_) => _focus.unfocus(),
          style: widget.style,
          decoration: widget.decoration,
          onChanged: widget.onChanged,
        ),
      );
}

class PanelToolbar extends StatelessWidget {
  const PanelToolbar({super.key, required this.child});
  final Widget child;

  static const shadowHeight = 6.0;

  static SliverAppBar floatingSearch(BuildContext context,
          {required Widget child}) =>
      SliverAppBar(
        primary: false,
        floating: true,
        snap: true,
        toolbarHeight: 60 +
            shadowHeight +
            (MediaQuery.textScalerOf(context).scale(16) - 16)
                .clamp(0.0, double.infinity),
        automaticallyImplyLeading: false,
        titleSpacing: 0,
        scrolledUnderElevation: 0,
        backgroundColor: Colors.transparent,
        flexibleSpace: PanelToolbar(
            child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
          child: child,
        )),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final shadow = theme.colorScheme.shadow;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ColoredBox(color: theme.colorScheme.surface, child: child),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                shadow.withValues(
                    alpha: theme.brightness == Brightness.dark ? .15 : .07),
                shadow.withValues(
                    alpha: theme.brightness == Brightness.dark ? .045 : .02),
                shadow.withValues(alpha: 0),
              ],
              stops: const [0, .42, 1],
            ),
          ),
          child: const SizedBox(height: shadowHeight),
        ),
      ],
    );
  }
}
