import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../theme/appearance.dart';

class NavigationGlass extends StatelessWidget {
  const NavigationGlass({
    super.key,
    required this.level,
    required this.radius,
    required this.child,
  });

  final GlassLevel level;
  final BorderRadius radius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final base = dark ? colors.surfaceContainerHigh : colors.surface;
    if (MediaQuery.highContrastOf(context)) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: base,
          borderRadius: radius,
          border: Border.all(color: theme.dividerColor, width: .8),
        ),
        child: child,
      );
    }
    // Only the background is clipped. A pressed lens can rise past the dock.
    return Stack(fit: StackFit.expand, clipBehavior: Clip.none, children: [
      if (level == GlassLevel.strong)
        const _ClearPane()
      else
        ClipRRect(
          borderRadius: radius,
          child: BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: 16, sigmaY: 16),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: base.withValues(alpha: dark ? .95 : .96),
                borderRadius: radius,
                border: Border.all(
                    color: Colors.white.withValues(alpha: dark ? .18 : .64),
                    width: .8),
              ),
            ),
          ),
        ),
      if (!dark)
        IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: radius,
              border:
                  Border.all(color: colors.onSurface.withValues(alpha: .12)),
            ),
          ),
        ),
      child,
    ]);
  }
}

class NavigationLens extends StatelessWidget {
  const NavigationLens({super.key, required this.lifted, required this.child});
  final bool lifted;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!lifted || MediaQuery.highContrastOf(context)) return child;
    return Stack(fit: StackFit.expand, clipBehavior: Clip.none, children: [
      const Positioned.fill(child: _ClearPane(lens: true)),
      child,
    ]);
  }
}

class _ClearPane extends StatelessWidget {
  const _ClearPane({this.lens = false});
  final bool lens;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    return IgnorePointer(
      child: AdaptiveGlass(
        shape: const LiquidRoundedRectangle(borderRadius: 64),
        quality: GlassQuality.premium,
        settings: LiquidGlassSettings(
          bodyMode: dark || lens ? GlassBodyMode.clear : GlassBodyMode.adaptive,
          glassColor: colors.surface.withValues(
              alpha: lens
                  ? .09
                  : dark
                      ? .38
                      : .32),
          blur: lens
              ? .5
              : dark
                  ? 1.1
                  : 2.5,
          thickness: lens ? 26 : 18,
          refractiveIndex: lens ? 1.28 : 1.18,
          saturation: 1,
          lightIntensity: .2,
          fresnelStrength: .35,
          rimLight: .6,
          shadowElevation: 0,
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}
