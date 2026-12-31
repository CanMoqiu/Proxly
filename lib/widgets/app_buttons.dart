import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../theme/app_theme.dart';

enum AppButtonVariant {
  primary,
  tonal,
  secondary,
  outlined,
  text,
  caution,
  danger,
  dangerText;

  ActionPalette colors(ColorScheme scheme) => switch (this) {
        caution => scheme.restartAction,
        danger || dangerText => scheme.deleteAction,
        _ => scheme.normalAction,
      };
}

/// Keeps popup actions unfilled without changing their layout or callbacks.
class PopupActionScope extends InheritedWidget {
  const PopupActionScope({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PopupActionScope>() != null;

  @override
  bool updateShouldNotify(PopupActionScope oldWidget) => false;
}

class AppActionButton extends StatelessWidget {
  const AppActionButton({
    super.key,
    required this.onPressed,
    required this.child,
    this.icon,
    this.variant = AppButtonVariant.primary,
    this.style,
    this.loading = false,
    this.loadingLabel,
    this.showPressFeedback = true,
  });

  final VoidCallback? onPressed;
  final Widget child;
  final Widget? icon;
  final AppButtonVariant variant;
  final ButtonStyle? style;
  final bool loading;
  final String? loadingLabel;
  final bool showPressFeedback;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = variant.colors(scheme);
    final variantStyle = switch (variant) {
      AppButtonVariant.outlined => ButtonStyle(
          backgroundColor: const WidgetStatePropertyAll(Colors.transparent),
          foregroundColor: WidgetStateProperty.resolveWith((states) =>
              states.contains(WidgetState.disabled)
                  ? theme.disabledColor
                  : colors.text),
          side: WidgetStateProperty.resolveWith((states) => BorderSide(
              color: states.contains(WidgetState.disabled)
                  ? theme.disabledColor
                  : colors.text)),
        ),
      AppButtonVariant.tonal ||
      AppButtonVariant.danger ||
      AppButtonVariant.caution =>
        FilledButton.styleFrom(
            backgroundColor: colors.fill,
            disabledBackgroundColor: scheme.onSurface.withValues(alpha: .10),
            foregroundColor: colors.onFill,
            disabledForegroundColor: AppPalette.of(context).textDisabled),
      AppButtonVariant.dangerText =>
        TextButton.styleFrom(foregroundColor: colors.text),
      _ => null,
    };
    final providedStyle = (style ?? const ButtonStyle()).merge(variantStyle);
    final popup = PopupActionScope.of(context);
    final buttonStyle = providedStyle.copyWith(
      foregroundColor: popup
          ? WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.disabled)) {
                return AppPalette.of(context).textDisabled;
              }
              return colors.text;
            })
          : providedStyle.foregroundColor,
      shape: AppControlLayout.buttonShapeProperty,
      backgroundColor: popup
          ? const WidgetStatePropertyAll(Colors.transparent)
          : providedStyle.backgroundColor,
      side: popup
          ? const WidgetStatePropertyAll(BorderSide.none)
          : providedStyle.side,
      elevation:
          popup ? const WidgetStatePropertyAll(0) : providedStyle.elevation,
      textStyle: providedStyle.textStyle == null
          ? null
          : WidgetStateProperty.resolveWith((states) {
              final text = providedStyle.textStyle!.resolve(states);
              return text?.copyWith(
                fontFamily:
                    text.fontFamily ?? theme.textTheme.labelLarge?.fontFamily,
              );
            }),
      tapTargetSize:
          providedStyle.tapTargetSize ?? MaterialTapTargetSize.padded,
      visualDensity: providedStyle.visualDensity ?? VisualDensity.standard,
    );
    final side = buttonStyle.side?.resolve(const {});
    final background = buttonStyle.backgroundColor?.resolve(const {});
    final textOnly = variant == AppButtonVariant.text ||
        variant == AppButtonVariant.dangerText;
    final filled = background == null ? !textOnly : background.a > 0;
    final ripple = filled
        ? AppRipple.filled
        : side?.style == BorderStyle.solid
            ? AppRipple.outlined
            : AppRipple.plain;
    final effectiveStyle = ripple.apply(buttonStyle, scheme, showPressFeedback);
    final pressed = loading ? null : onPressed;
    final indicatorColor = scheme.onSurface;
    final label = loading && icon == null
        ? Stack(
            alignment: Alignment.center,
            children: [
              Opacity(opacity: 0, child: ExcludeSemantics(child: child)),
              SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  semanticsLabel: loadingLabel,
                  color: indicatorColor,
                ),
              ),
            ],
          )
        : child;
    final leading = icon == null
        ? null
        : SizedBox.square(
            dimension: AppControlLayout.compactIcon,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: loading
                  ? SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        semanticsLabel: loadingLabel,
                        color: indicatorColor,
                      ),
                    )
                  : ExcludeSemantics(child: icon!),
            ),
          );
    return switch (variant) {
      AppButtonVariant.primary ||
      AppButtonVariant.tonal ||
      AppButtonVariant.caution ||
      AppButtonVariant.danger =>
        FilledButton.icon(
          onPressed: pressed,
          style: effectiveStyle,
          icon: leading,
          label: label,
        ),
      AppButtonVariant.outlined ||
      AppButtonVariant.secondary =>
        OutlinedButton.icon(
          onPressed: pressed,
          style: effectiveStyle,
          icon: leading,
          label: label,
        ),
      AppButtonVariant.text || AppButtonVariant.dangerText => TextButton.icon(
          onPressed: pressed,
          style: effectiveStyle,
          icon: leading,
          label: label,
        ),
    };
  }
}

// Keep ink on the visual child. Only taps outside it need redirection.
class AppTouchTarget extends SingleChildRenderObjectWidget {
  const AppTouchTarget(
      {super.key, required super.child, this.alignment = Alignment.center});
  final Alignment alignment;

  @override
  RenderPositionedBox createRenderObject(BuildContext context) =>
      _TouchBox(alignment);

  @override
  void updateRenderObject(
      BuildContext context, RenderPositionedBox renderObject) {
    renderObject.alignment = alignment;
  }
}

class _TouchBox extends RenderPositionedBox {
  _TouchBox(Alignment alignment)
      : super(alignment: alignment, widthFactor: 1, heightFactor: 1);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    if (super.hitTestChildren(result, position: position)) return true;
    final target = child;
    if (target == null) return false;
    final center = target.size.center(Offset.zero);
    return result.addWithRawTransform(
      transform: MatrixUtils.forceToPoint(center),
      position: position,
      hitTest: (result, point) => target.hitTest(result, position: point),
    );
  }
}

class AppIconButton extends StatelessWidget {
  const AppIconButton({
    super.key,
    required this.onPressed,
    required this.icon,
    required this.tooltip,
    this.style,
    this.iconSize,
    this.padding,
    this.alignment,
    this.loading = false,
    this.loadingLabel,
    this.showPressFeedback = true,
  });

  final VoidCallback? onPressed;
  final Widget icon;
  final String tooltip;
  final ButtonStyle? style;
  final double? iconSize;
  final EdgeInsetsGeometry? padding;
  final AlignmentGeometry? alignment;
  final bool loading;
  final String? loadingLabel;
  final bool showPressFeedback;

  @override
  Widget build(BuildContext context) {
    final size = iconSize ?? AppControlLayout.icon;
    final avatar = icon is CircleAvatar ? icon as CircleAvatar : null;
    final badge = avatar != null;
    final ripple =
        badge || (style?.backgroundColor?.resolve(const {})?.a ?? 0) > 0
            ? AppRipple.filled
            : style?.side?.resolve(const {})?.style == BorderStyle.solid
                ? AppRipple.outlined
                : AppRipple.plain;
    final button = IconButton(
      enableFeedback: false,
      onPressed: loading ? null : onPressed,
      tooltip: tooltip,
      style: ripple.apply(
          (badge
                  ? const ButtonStyle(
                      minimumSize: WidgetStatePropertyAll(Size.zero),
                      fixedSize: WidgetStatePropertyAll(Size.square(28)),
                    )
                  : style ?? const ButtonStyle())
              .copyWith(
            enableFeedback: false,
            shape: badge
                ? const WidgetStatePropertyAll(CircleBorder())
                : AppControlLayout.buttonShapeProperty,
            backgroundColor: badge
                ? WidgetStatePropertyAll(avatar.backgroundColor)
                : style?.backgroundColor,
            foregroundColor: badge
                ? WidgetStatePropertyAll(avatar.foregroundColor)
                : style?.foregroundColor,
            tapTargetSize: badge
                ? MaterialTapTargetSize.shrinkWrap
                : style?.tapTargetSize ?? MaterialTapTargetSize.padded,
            visualDensity: style?.visualDensity ?? VisualDensity.standard,
          ),
          Theme.of(context).colorScheme,
          showPressFeedback),
      iconSize: size,
      padding: badge ? EdgeInsets.zero : padding,
      alignment: badge ? Alignment.center : alignment,
      icon: loading
          ? SizedBox.square(
              dimension: size,
              child: Center(
                child: SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    semanticsLabel: loadingLabel,
                  ),
                ),
              ),
            )
          : ExcludeSemantics(child: avatar?.child ?? icon),
    );
    if (!badge) return button;
    return SizedBox.square(
      dimension: AppControlLayout.touchTarget,
      child: Padding(
        padding: padding ?? EdgeInsets.zero,
        child: AppTouchTarget(
            alignment: alignment?.resolve(Directionality.of(context)) ??
                Alignment.center,
            child: button),
      ),
    );
  }
}

class AppNavigationRow extends StatelessWidget {
  const AppNavigationRow({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final foreground =
        onTap == null ? palette.textDisabled : palette.textPrimary;
    return Semantics(
      button: true,
      enabled: onTap != null,
      child: Material(
          type: MaterialType.transparency,
          child: AppInkWell(
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(
                  minHeight: AppControlLayout.actionRowHeight),
              padding: const EdgeInsets.symmetric(
                horizontal: AppControlLayout.inset,
                vertical: AppControlLayout.rowGap,
              ),
              child: Row(
                children: [
                  AppFeatureIcon(
                      enabled: onTap != null,
                      builder: (color) => Icon(icon,
                          size: AppControlLayout.compactIcon, color: color)),
                  const SizedBox(width: AppControlLayout.rowGap),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title,
                            style: TextStyle(
                                fontSize: 15,
                                height: 1.34,
                                fontWeight: FontWeight.w500,
                                color: foreground)),
                        if (subtitle case final details?) ...[
                          const SizedBox(height: 2),
                          Text(details,
                              style: TextStyle(
                                  fontSize: 13,
                                  height: 1.38,
                                  color: onTap == null
                                      ? palette.textDisabled
                                      : palette.textSecondary)),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: AppControlLayout.inlineGap),
                  ExcludeSemantics(
                      child: Icon(Icons.chevron_right_rounded,
                          size: AppControlLayout.compactIcon,
                          color: palette.textSecondary)),
                ],
              ),
            ),
          )),
    );
  }
}

class AppInkWell extends StatelessWidget {
  const AppInkWell({
    super.key,
    required this.onTap,
    required this.child,
    this.borderRadius,
    this.canRequestFocus = true,
    this.onHighlightChanged,
    this.ripple = AppRipple.row,
    this.showPressFeedback = true,
  });

  final VoidCallback? onTap;
  final Widget child;
  final BorderRadius? borderRadius;
  final bool canRequestFocus;
  final ValueChanged<bool>? onHighlightChanged;
  final AppRipple ripple;
  final bool showPressFeedback;

  @override
  Widget build(BuildContext context) => InkWell(
        enableFeedback: false,
        onTap: onTap,
        borderRadius: borderRadius,
        canRequestFocus: canRequestFocus,
        onHighlightChanged: onHighlightChanged,
        splashFactory:
            ripple.factory(Theme.of(context).colorScheme, showPressFeedback),
        highlightColor: Colors.transparent,
        child: child,
      );
}

class AppFeatureIcon extends StatelessWidget {
  const AppFeatureIcon({super.key, required this.builder, this.enabled = true});
  final Widget Function(Color) builder;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final ink = enabled
        ? Theme.of(context).colorScheme.primary
        : AppPalette.of(context).textDisabled;
    return Container(
        width: AppControlLayout.rowIconBox,
        height: AppControlLayout.rowIconBox,
        decoration: BoxDecoration(
            color: ink.withValues(alpha: .10),
            borderRadius: BorderRadius.circular(10)),
        alignment: Alignment.center,
        child: builder(ink));
  }
}
