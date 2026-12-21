import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../theme/app_theme.dart';

enum AppButtonVariant { primary, secondary, text, caution, danger, dangerText }

class AppActionButton extends StatelessWidget {
  static const _restartFill = Color(0xFFD97706);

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
    final dark = theme.brightness == Brightness.dark;
    final restartFill = dark ? AppPalette.of(context).warning : _restartFill;
    final restartText = dark ? Colors.black : Colors.white;
    final riskStyle = switch (variant) {
      AppButtonVariant.danger => FilledButton.styleFrom(
          backgroundColor: scheme.error,
          foregroundColor: scheme.onError,
          disabledBackgroundColor: scheme.error.withValues(alpha: .42),
          disabledForegroundColor: scheme.onError.withValues(alpha: .68)),
      AppButtonVariant.caution => FilledButton.styleFrom(
          backgroundColor: restartFill,
          disabledBackgroundColor: restartFill.withValues(alpha: .42),
          disabledForegroundColor: restartText.withValues(alpha: .68),
          foregroundColor: restartText),
      AppButtonVariant.dangerText =>
        TextButton.styleFrom(foregroundColor: scheme.error),
      _ => null,
    };
    final providedStyle = (style ?? const ButtonStyle()).merge(riskStyle);
    final buttonStyle = providedStyle.copyWith(
      tapTargetSize:
          providedStyle.tapTargetSize ?? MaterialTapTargetSize.padded,
      visualDensity: providedStyle.visualDensity ?? VisualDensity.standard,
    );
    final overlay = buttonStyle.overlayColor;
    final effectiveStyle = showPressFeedback
        ? buttonStyle.copyWith(enableFeedback: false)
        : buttonStyle.copyWith(
            enableFeedback: false,
            splashFactory: NoSplash.splashFactory,
            overlayColor: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.pressed)) {
                return Colors.transparent;
              }
              return overlay?.resolve(states);
            }),
          );
    final pressed = loading ? null : onPressed;
    final indicatorColor = switch (variant) {
      AppButtonVariant.primary => scheme.onPrimary,
      AppButtonVariant.caution => restartText,
      AppButtonVariant.danger => scheme.onError,
      AppButtonVariant.dangerText => scheme.error,
      _ => scheme.primary,
    };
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
      AppButtonVariant.caution ||
      AppButtonVariant.danger =>
        FilledButton.icon(
          onPressed: pressed,
          style: effectiveStyle,
          icon: leading,
          label: label,
        ),
      AppButtonVariant.secondary => OutlinedButton.icon(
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

  @override
  Widget build(BuildContext context) {
    final size = iconSize ?? AppControlLayout.icon;
    final avatar = icon is CircleAvatar ? icon as CircleAvatar : null;
    final badge = avatar != null;
    final button = IconButton(
      enableFeedback: false,
      onPressed: loading ? null : onPressed,
      tooltip: tooltip,
      style: (badge
              ? const ButtonStyle(
                  minimumSize: WidgetStatePropertyAll(Size.zero),
                  fixedSize: WidgetStatePropertyAll(Size.square(28)),
                  shape: WidgetStatePropertyAll(CircleBorder()),
                )
              : style ?? const ButtonStyle())
          .copyWith(
        enableFeedback: false,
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
    final primary = Theme.of(context).colorScheme.primary;
    final foreground =
        onTap == null ? palette.textDisabled : palette.textPrimary;
    return Semantics(
      button: true,
      enabled: onTap != null,
      child: AppInkWell(
        onTap: onTap,
        child: Container(
          constraints:
              const BoxConstraints(minHeight: AppControlLayout.actionRowHeight),
          padding: const EdgeInsets.symmetric(
            horizontal: AppControlLayout.inset,
            vertical: AppControlLayout.rowGap,
          ),
          child: Row(
            children: [
              Container(
                width: AppControlLayout.rowIconBox,
                height: AppControlLayout.rowIconBox,
                decoration: BoxDecoration(
                  color: primary.withValues(alpha: .10),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(icon,
                    size: AppControlLayout.compactIcon,
                    color: onTap == null ? palette.textDisabled : primary),
              ),
              const SizedBox(width: AppControlLayout.rowGap),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            color: foreground)),
                    if (subtitle case final details?) ...[
                      const SizedBox(height: 2),
                      Text(details,
                          style: TextStyle(
                              fontSize: 11,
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
      ),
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
    this.showPressFeedback = true,
  });

  final VoidCallback? onTap;
  final Widget child;
  final BorderRadius? borderRadius;
  final bool canRequestFocus;
  final ValueChanged<bool>? onHighlightChanged;
  final bool showPressFeedback;

  @override
  Widget build(BuildContext context) => InkWell(
        enableFeedback: false,
        onTap: onTap,
        borderRadius: borderRadius,
        canRequestFocus: canRequestFocus,
        onHighlightChanged: onHighlightChanged,
        splashFactory: showPressFeedback ? null : NoSplash.splashFactory,
        highlightColor: showPressFeedback ? null : Colors.transparent,
        child: child,
      );
}
