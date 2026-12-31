import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'app_buttons.dart';
import '../services/tablet_layout.dart';
import '../theme/app_theme.dart';

class AdaptiveContent extends StatelessWidget {
  const AdaptiveContent({super.key, required this.child, this.maxWidth = 640});

  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final stretch = size.width >= 900 &&
        size.width > size.height &&
        TabletLayout.isTablet(View.of(context));

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: stretch ? double.infinity : maxWidth,
        ),
        child: child,
      ),
    );
  }
}

class SettingsSection extends StatelessWidget {
  const SettingsSection({
    super.key,
    required this.title,
    required this.children,
    this.dividerIndent = AppControlLayout.inset,
  });
  final String title;
  final List<Widget> children;
  final double dividerIndent;

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    final palette = AppPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding:
              const EdgeInsets.fromLTRB(16, AppControlLayout.sectionGap, 16, 8),
          child: Semantics(
            header: true,
            child: Text(title,
                style: AppControlLayout.heading
                    .copyWith(color: palette.textPrimary)),
          ),
        ),
        Material(
          color: palette.surface,
          shape: AppControlLayout.groupShape,
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (index, child) in children.indexed) ...[
                if (index > 0)
                  Divider(
                      height: 1,
                      thickness: .5,
                      indent: dividerIndent,
                      endIndent: AppControlLayout.inset,
                      color: palette.border),
                child,
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class AdaptiveScrollPadding {
  AdaptiveScrollPadding._();

  static EdgeInsets page(
    BuildContext context, {
    double left = AppControlLayout.inset,
    double top = AppControlLayout.inset,
    double right = AppControlLayout.inset,
    double bottom = AppControlLayout.sectionGap,
  }) {
    final media = MediaQuery.of(context);
    final safeBottom = media.padding.bottom > media.viewPadding.bottom
        ? media.padding.bottom
        : media.viewPadding.bottom;
    return EdgeInsets.fromLTRB(left, top, right, bottom + safeBottom);
  }
}

class AdaptiveSingleLineText extends StatelessWidget {
  final String text;
  final TextStyle? style;
  final TextAlign textAlign;
  final AlignmentGeometry alignment;

  const AdaptiveSingleLineText(
    this.text, {
    super.key,
    this.style,
    this.textAlign = TextAlign.center,
    this.alignment = Alignment.center,
  });

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: alignment,
      child: Text(
        text,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.visible,
        textAlign: textAlign,
        style: style,
      ),
    );
  }
}

class AppPickerChevron extends StatelessWidget {
  const AppPickerChevron({super.key, required this.color, this.size = 18});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => SvgPicture.asset(
        'assets/icons/chevron-right-rounded.svg',
        width: size,
        height: size,
        colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
        excludeFromSemantics: true,
      );
}

class AppSelectionPicker extends StatelessWidget {
  static final _hanText = RegExp(r'\p{Script=Han}', unicode: true);

  const AppSelectionPicker(
      {super.key,
      required this.label,
      this.icon,
      this.leading,
      required this.tooltip,
      required this.onTap,
      this.compact = false,
      this.fillWidth = false,
      this.showSelectIndicator = false,
      this.minVisibleHeight = 0,
      this.borderColor});
  final String label, tooltip;
  final IconData? icon;
  final Widget? leading;
  final VoidCallback? onTap;
  final Color? borderColor;
  final bool compact;
  final bool fillWidth;
  final bool showSelectIndicator;
  final double minVisibleHeight;

  @override
  Widget build(BuildContext context) {
    final foreground = onTap == null
        ? AppPalette.of(context).textDisabled
        : Theme.of(context).colorScheme.onSurface;
    return Tooltip(
        message: tooltip,
        child: ConstrainedBox(
          constraints:
              const BoxConstraints(minHeight: AppControlLayout.touchTarget),
          child: AppTouchTarget(
            child: Material(
              type: MaterialType.transparency,
              child: AppInkWell(
                ripple: AppRipple.outlined,
                borderRadius: BorderRadius.circular(12),
                onTap: onTap,
                child: Container(
                  width: fillWidth ? double.infinity : null,
                  constraints: BoxConstraints(minHeight: minVisibleHeight),
                  padding: EdgeInsets.symmetric(
                      horizontal: compact ? 8 : 10, vertical: compact ? 8 : 9),
                  decoration: BoxDecoration(
                      border: Border.all(
                          color: borderColor ??
                              foreground.withValues(alpha: 0.18)),
                      borderRadius: BorderRadius.circular(12)),
                  child: Row(
                      mainAxisAlignment: fillWidth
                          ? MainAxisAlignment.spaceBetween
                          : MainAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (leading != null || icon != null) ...[
                          leading ??
                              Icon(icon,
                                  size: AppControlLayout.compactIcon,
                                  color: foreground),
                          const SizedBox(width: AppControlLayout.inlineGap),
                        ],
                        Flexible(
                            child: Transform.translate(
                          // Offset the CJK fallback glyphs within their line box.
                          offset: Offset(0, _hanText.hasMatch(label) ? -1 : 0),
                          child: AdaptiveSingleLineText(label,
                              style: TextStyle(
                                  fontSize: 12,
                                  letterSpacing: 0,
                                  color: foreground),
                              alignment: AlignmentDirectional.centerStart,
                              textAlign: TextAlign.start),
                        )),
                        const SizedBox(width: AppControlLayout.compactGap),
                        if (showSelectIndicator)
                          Icon(Icons.unfold_more_rounded,
                              size: 18, color: foreground)
                        else
                          AppPickerChevron(color: foreground),
                      ]),
                ),
              ),
            ),
          ),
        ));
  }
}

/// A single-value picker with a nearby menu and a checked current option.

class AppSelect<T extends Object> extends StatelessWidget {
  const AppSelect({
    super.key,
    required this.options,
    required this.value,
    required this.tooltip,
    required this.onChanged,
    this.placeholder = '',
    this.triggerLabel,
    this.icon,
    this.compact = false,
    this.fillWidth = false,
    this.fitLongestOption = false,
    this.allowReselect = false,
    this.minVisibleHeight = 0,
  });

  final Map<T, String> options;
  final T? value;
  final String tooltip, placeholder;
  final String? triggerLabel;
  final ValueChanged<T>? onChanged;
  final IconData? icon;
  final bool compact, fillWidth, fitLongestOption;
  final bool allowReselect;
  final double minVisibleHeight;

  double _longestLabelWidth(BuildContext context, TextStyle style) {
    final painter = TextPainter(
      maxLines: 1,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    );
    var width = 0.0;
    for (final label in [placeholder, ...options.values]) {
      painter.text = TextSpan(text: label, style: style);
      painter.layout();
      width = math.max(width, painter.width);
    }
    painter.dispose();
    return width.ceilToDouble();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final enabled = onChanged != null && options.isNotEmpty;
    final screen = MediaQuery.sizeOf(context);
    final insets = MediaQuery.paddingOf(context);
    final maximumMenuWidth =
        math.max(0.0, math.min(280.0, screen.width - insets.horizontal - 16));
    final menuWidth = (_longestLabelWidth(context,
                theme.textTheme.labelLarge ?? const TextStyle(fontSize: 14)) +
            64)
        .clamp(math.min(148.0, maximumMenuWidth), maximumMenuWidth)
        .toDouble();
    final maxHeight = (screen.height * .45).clamp(72.0, 320.0);
    return MenuAnchor(
      consumeOutsideTap: true,
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(scheme.surface),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        padding: const WidgetStatePropertyAll(EdgeInsets.zero),
        shadowColor:
            WidgetStatePropertyAll(scheme.shadow.withValues(alpha: .23)),
        elevation: const WidgetStatePropertyAll(3),
        shape: const WidgetStatePropertyAll(AppControlLayout.buttonShape),
      ),
      menuChildren: [
        SizedBox(
          width: menuWidth,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: SingleChildScrollView(
              primary: false,
              padding: const EdgeInsets.all(4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final entry in options.entries)
                    Semantics(
                      selected: entry.key == value,
                      child: MenuItemButton(
                        style: ButtonStyle(
                          minimumSize:
                              const WidgetStatePropertyAll(Size(0, 48)),
                          foregroundColor: WidgetStatePropertyAll(
                              entry.key == value
                                  ? scheme.primary
                                  : scheme.onSurface),
                          enableFeedback: false,
                        ),
                        onPressed: () {
                          if (allowReselect || entry.key != value) {
                            onChanged?.call(entry.key);
                          }
                        },
                        trailingIcon: entry.key == value
                            ? Icon(Icons.check_rounded,
                                size: 16, color: scheme.primary)
                            : null,
                        child: Text(entry.value,
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
      builder: (anchorContext, controller, _) {
        final picker = AppSelectionPicker(
          label: triggerLabel ?? options[value] ?? placeholder,
          tooltip: tooltip,
          icon: icon,
          compact: compact,
          fillWidth: fillWidth || fitLongestOption,
          minVisibleHeight: minVisibleHeight,
          showSelectIndicator: true,
          onTap: enabled
              ? () {
                  if (controller.isOpen) {
                    controller.close();
                    return;
                  }
                  final anchor = anchorContext.findRenderObject()! as RenderBox;
                  final center =
                      anchor.localToGlobal(anchor.size.center(Offset.zero));
                  final alignRight = center.dx >= screen.width / 2;
                  controller.open(
                      position: Offset(
                          alignRight ? anchor.size.width - menuWidth : 0,
                          anchor.size.height + 4));
                }
              : null,
        );
        if (!fitLongestOption) return picker;
        final labelWidth = _longestLabelWidth(
            context,
            DefaultTextStyle.of(context)
                .style
                .copyWith(fontSize: 12, letterSpacing: 0));
        final iconWidth = icon == null
            ? 0
            : AppControlLayout.compactIcon + AppControlLayout.inlineGap;
        return SizedBox(
          width: labelWidth +
              iconWidth +
              18 +
              AppControlLayout.compactGap +
              (compact ? 16 : 20),
          child: picker,
        );
      },
    );
  }
}

class AppSettingPickerRow extends StatelessWidget {
  const AppSettingPickerRow({
    super.key,
    required this.title,
    required this.picker,
  });

  final String title;
  final Widget picker;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: palette.textPrimary,
            ),
          ),
        ),
        const SizedBox(width: AppControlLayout.rowGap),
        Expanded(
            child: Align(
                alignment: AlignmentDirectional.centerEnd, child: picker)),
      ],
    );
  }
}

class AdaptiveMarqueeText extends StatefulWidget {
  final String text;
  final TextStyle? style;
  final TextAlign textAlign;
  final double gap;
  final double velocity;
  final Duration startDelay;

  const AdaptiveMarqueeText(
    this.text, {
    super.key,
    this.style,
    this.textAlign = TextAlign.left,
    this.gap = 28,
    this.velocity = 32,
    this.startDelay = Duration.zero,
  });

  @override
  State<AdaptiveMarqueeText> createState() => _AdaptiveMarqueeTextState();
}

class _AdaptiveMarqueeTextState extends State<AdaptiveMarqueeText>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
  );

  @override
  void didUpdateWidget(covariant AdaptiveMarqueeText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text ||
        oldWidget.style != widget.style ||
        oldWidget.gap != widget.gap ||
        oldWidget.velocity != widget.velocity ||
        oldWidget.startDelay != widget.startDelay) {
      _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Duration _travelDuration(double distance) {
    final speed = widget.velocity <= 0 ? 32.0 : widget.velocity;
    final milliseconds =
        ((distance / speed) * 1000).round().clamp(2400, 16000).toInt();
    return Duration(milliseconds: milliseconds);
  }

  void _syncAnimation(bool shouldScroll, Duration duration) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!shouldScroll || !TickerMode.valuesOf(context).enabled) {
        _controller.stop();
        _controller.value = 0;
        return;
      }

      if (_controller.duration != duration) {
        _controller.duration = duration;
        _controller.value = 0;
      }
      if (!_controller.isAnimating) {
        _controller.repeat();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final defaultStyle = DefaultTextStyle.of(context).style;
    final style = defaultStyle.merge(widget.style);
    final direction = Directionality.of(context);
    final textScaler = MediaQuery.textScalerOf(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(text: widget.text, style: style),
          maxLines: 1,
          textDirection: direction,
          textScaler: textScaler,
        )..layout();
        final textWidth = painter.width;
        final maxWidth = constraints.maxWidth;
        final shouldScroll = maxWidth.isFinite && textWidth > maxWidth + 0.5;

        if (!shouldScroll) {
          _syncAnimation(false, Duration.zero);
          return Text(
            widget.text,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.visible,
            textAlign: widget.textAlign,
            style: style,
          );
        }

        final distance = textWidth + widget.gap;
        final fullWidth = textWidth * 2 + widget.gap;
        final travelDuration = _travelDuration(distance);
        final totalDuration = travelDuration + widget.startDelay;
        final delayFraction = totalDuration.inMicroseconds == 0
            ? 0.0
            : widget.startDelay.inMicroseconds / totalDuration.inMicroseconds;
        _syncAnimation(true, totalDuration);

        return ClipRect(
          child: SizedBox(
            height: painter.height,
            child: AnimatedBuilder(
              animation: _controller,
              child: SizedBox(
                width: fullWidth,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: textWidth,
                      child: Text(
                        widget.text,
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.visible,
                        textAlign: widget.textAlign,
                        style: style,
                      ),
                    ),
                    SizedBox(width: widget.gap),
                    SizedBox(
                      width: textWidth,
                      child: Text(
                        widget.text,
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.visible,
                        textAlign: widget.textAlign,
                        style: style,
                      ),
                    ),
                  ],
                ),
              ),
              builder: (context, child) {
                final progress = _controller.value <= delayFraction
                    ? 0.0
                    : (_controller.value - delayFraction) / (1 - delayFraction);
                return Stack(
                  fit: StackFit.expand,
                  clipBehavior: Clip.none,
                  children: [
                    Positioned(
                      left: -distance * progress,
                      top: 0,
                      width: fullWidth,
                      child: child!,
                    ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }
}

class AdaptiveOptionGroup extends StatelessWidget {
  final List<String> labels;
  final List<Widget> children;
  final double spacing;
  final double minimumFontSize;
  final double reservedItemWidth;
  final WidgetBuilder? horizontalBuilder;

  const AdaptiveOptionGroup({
    super.key,
    required this.labels,
    required this.children,
    this.spacing = 8,
    this.minimumFontSize = 10.5,
    this.reservedItemWidth = 54,
    this.horizontalBuilder,
  }) : assert(labels.length == children.length);

  bool _fitsHorizontally(BuildContext context, double maxWidth) {
    if (!maxWidth.isFinite || children.length < 2) return true;
    final itemWidth =
        (maxWidth - spacing * (children.length - 1)) / children.length;
    final scaler = MediaQuery.textScalerOf(context);
    for (final label in labels) {
      final painter = TextPainter(
        text: TextSpan(
          text: label,
          style: TextStyle(fontSize: minimumFontSize),
        ),
        maxLines: 1,
        textDirection: Directionality.of(context),
        textScaler: scaler,
      )..layout();
      if (painter.width + reservedItemWidth > itemWidth) return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (_fitsHorizontally(context, constraints.maxWidth)) {
          if (horizontalBuilder case final builder?) return builder(context);
          return Row(
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0) SizedBox(width: spacing),
                Expanded(child: children[i]),
              ],
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) SizedBox(height: spacing),
              children[i],
            ],
          ],
        );
      },
    );
  }
}

class AdaptiveSelectionButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;
  final EdgeInsetsGeometry padding;
  final double minimumHeight;
  final double cornerRadius;
  final bool showUnselectedBorder;

  const AdaptiveSelectionButton({
    super.key,
    required this.label,
    this.icon,
    required this.selected,
    this.enabled = true,
    required this.onTap,
    this.padding = const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
    this.minimumHeight = 0,
    this.cornerRadius = 8,
    this.showUnselectedBorder = true,
  });

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final palette = AppPalette.of(context);
    final foreground = selected
        ? Theme.of(context).colorScheme.onPrimaryContainer
        : enabled
            ? palette.textSecondary
            : palette.textDisabled;

    return Semantics(
      button: true,
      selected: selected,
      enabled: enabled,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        constraints: BoxConstraints(
          minHeight: minimumHeight < AppControlLayout.touchTarget
              ? AppControlLayout.touchTarget
              : minimumHeight,
        ),
        decoration: BoxDecoration(
          color: selected
              ? Theme.of(context).colorScheme.primaryContainer
              : enabled
                  ? Colors.transparent
                  : palette.inputBackground,
          border: Border.all(
            color: !showUnselectedBorder
                ? Colors.transparent
                : selected
                    ? primary
                    : palette.border,
            width: selected ? 1.2 : 1,
          ),
          borderRadius: BorderRadius.circular(cornerRadius),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: AppInkWell(
            ripple: AppRipple.outlined,
            onTap: enabled ? onTap : null,
            borderRadius: BorderRadius.circular(cornerRadius),
            child: Padding(
              padding: padding,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (icon != null) ...[
                    Icon(icon,
                        size: AppControlLayout.compactIcon, color: foreground),
                    const SizedBox(width: AppControlLayout.inlineGap),
                  ],
                  Flexible(
                    child: AdaptiveSingleLineText(
                      label,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight:
                            selected ? FontWeight.w600 : FontWeight.normal,
                        color: foreground,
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

class ThemeModeSelector extends StatelessWidget {
  final ThemeMode mode;
  final bool isDark;
  final String lightLabel;
  final String darkLabel;
  final String? followSystemLabel;
  final ValueChanged<ThemeMode> onChanged;
  final Widget Function(ThemeMode)? previewBuilder;

  const ThemeModeSelector({
    super.key,
    required this.mode,
    required this.isDark,
    required this.lightLabel,
    required this.darkLabel,
    this.followSystemLabel,
    required this.onChanged,
    this.previewBuilder,
  });

  @override
  Widget build(BuildContext context) {
    final followsSystem = mode == ThemeMode.system;
    final systemLabel = followSystemLabel;
    final disableManualChoices =
        followsSystem && systemLabel != null && previewBuilder == null;
    final visualMode = followsSystem && systemLabel == null
        ? (isDark ? ThemeMode.dark : ThemeMode.light)
        : mode;
    final textColor = AppPalette.of(context).textPrimary;
    final buildPreview = previewBuilder;

    Widget option(ThemeMode value, String label, IconData icon, String key) {
      final selected = visualMode == value;
      void select() => onChanged(value);
      if (buildPreview != null) {
        return _ThemePreviewButton(
          key: ValueKey(key),
          label: label,
          selected: selected,
          onTap: select,
          preview: buildPreview(value),
        );
      }
      return AdaptiveSelectionButton(
        key: ValueKey(key),
        label: label,
        icon: icon,
        selected: selected,
        enabled: !disableManualChoices,
        onTap: select,
      );
    }

    final light = option(ThemeMode.light, lightLabel, Icons.light_mode_rounded,
        'theme_mode_light');
    final dark = option(
        ThemeMode.dark, darkLabel, Icons.dark_mode_rounded, 'theme_mode_dark');

    return Column(
      children: [
        if (buildPreview == null)
          AdaptiveOptionGroup(
            labels: [lightLabel, darkLabel],
            spacing: 10,
            children: [light, dark],
          )
        else
          Row(
            children: [
              Expanded(child: light),
              const SizedBox(width: 10),
              Expanded(child: dark),
            ],
          ),
        if (systemLabel != null) ...[
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: Text(
                  systemLabel,
                  style: TextStyle(fontSize: 13, color: textColor),
                ),
              ),
              Switch(
                key: const ValueKey('theme_mode_system_switch'),
                value: followsSystem,
                onChanged: (value) =>
                    onChanged(value ? ThemeMode.system : ThemeMode.light),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _ThemePreviewButton extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final Widget preview;

  const _ThemePreviewButton({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    required this.preview,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final palette = AppPalette.of(context);
    final enabled = onTap != null;
    final foreground = selected
        ? scheme.primary
        : enabled
            ? palette.textPrimary
            : palette.textDisabled;
    return Semantics(
      label: label,
      button: true,
      selected: selected,
      enabled: enabled,
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        color: palette.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(11),
          side: BorderSide(
            color: selected ? scheme.primary : palette.border,
            width: selected ? 1.5 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AspectRatio(
                  aspectRatio: 16 / 9,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      preview,
                      if (selected)
                        PositionedDirectional(
                          top: 6,
                          end: 6,
                          child: CircleAvatar(
                            radius: 8,
                            backgroundColor: scheme.primary,
                            foregroundColor: scheme.controlInk,
                            child: const Icon(Icons.check_rounded, size: 12),
                          ),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 5, 8, 6),
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: foreground,
                      fontSize: 12,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
            Positioned.fill(
              child: Material(
                type: MaterialType.transparency,
                child: AppInkWell(onTap: onTap, child: const SizedBox.expand()),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class LabeledInputField extends StatelessWidget {
  final String title;
  final String description;
  final Color titleColor;
  final Color descriptionColor;
  final Widget child;

  const LabeledInputField({
    super.key,
    required this.title,
    required this.description,
    required this.titleColor,
    required this.descriptionColor,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: titleColor,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          description,
          style: TextStyle(fontSize: 11, height: 1.35, color: descriptionColor),
        ),
        const SizedBox(height: 8),
        child,
      ],
    );
  }
}
