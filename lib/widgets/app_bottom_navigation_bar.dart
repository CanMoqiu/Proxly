import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../l10n/app_locale.dart';
import '../theme/app_theme.dart';

class AppBottomNavigationBar extends StatelessWidget {
  const AppBottomNavigationBar({
    super.key,
    required this.currentIndex,
    required this.onTap,
    this.showProxyTabs = true,
  });

  final int currentIndex;
  final ValueChanged<int> onTap;
  final bool showProxyTabs;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(
        highlightColor: Colors.transparent,
        splashFactory: const NavigationInkFactory(),
      ),
      child: BottomNavigationBar(
        enableFeedback: false,
        // Shifting moves the item while ink remains at the original tap position.
        type: BottomNavigationBarType.fixed,
        showUnselectedLabels: false,
        backgroundColor: palette.surface,
        unselectedItemColor: palette.textSecondary,
        selectedItemColor: theme.colorScheme.primary,
        currentIndex:
            showProxyTabs ? currentIndex : (currentIndex == 3 ? 1 : 0),
        onTap: (index) => onTap(showProxyTabs || index == 0 ? index : 3),
        items: [
          BottomNavigationBarItem(
              icon: const Icon(Icons.home_rounded), label: tr('首页')),
          if (showProxyTabs)
            BottomNavigationBarItem(
                icon: _navigationIcon('assets/icons/proxy.svg'),
                label: tr('代理')),
          if (showProxyTabs)
            BottomNavigationBarItem(
                icon: _navigationIcon('assets/icons/link.svg'),
                label: tr('连接')),
          BottomNavigationBarItem(
              icon: const Icon(Icons.settings_rounded), label: tr('设置')),
        ],
      ),
    );
  }

  Widget _navigationIcon(String asset) => Builder(builder: (context) {
        final style = IconTheme.of(context);
        return SvgPicture.asset(
          asset,
          width: style.size,
          height: style.size,
          colorFilter: ColorFilter.mode(style.color!, BlendMode.srcIn),
          excludeFromSemantics: true,
        );
      });
}

// All destinations share one ink surface, with independent hit targets.
class NavigationInkFactory extends InteractiveInkFeatureFactory {
  const NavigationInkFactory();
  @override
  InteractiveInkFeature create({
    required MaterialInkController controller,
    required RenderBox referenceBox,
    required Offset position,
    required Color color,
    required TextDirection textDirection,
    bool containedInkWell = false,
    RectCallback? rectCallback,
    BorderRadius? borderRadius,
    ShapeBorder? customBorder,
    double? radius,
    VoidCallback? onRemoved,
  }) {
    final bar = controller as RenderBox;
    final origin = referenceBox.localToGlobal(position, ancestor: bar);
    return _NavigationRipple(
      controller: controller,
      referenceBox: bar,
      origin: origin,
      color: color,
      onRemoved: onRemoved,
    );
  }
}

class _NavigationRipple extends InteractiveInkFeature {
  _NavigationRipple({
    required super.controller,
    required super.referenceBox,
    required super.color,
    required super.onRemoved,
    required this.origin,
  }) {
    _progress = AnimationController(
      vsync: controller.vsync,
      duration: const Duration(milliseconds: 420),
    )
      ..addListener(controller.markNeedsPaint)
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) dispose();
      });
    controller.addInkFeature(this);
    _progress.forward();
  }

  final Offset origin;
  late final AnimationController _progress;

  @override
  void paintFeature(Canvas canvas, Matrix4 transform) {
    final t = _progress.value;
    final bounds = Offset.zero & referenceBox.size;
    final reach =
        (origin - bounds.center).distance + bounds.size.longestSide / 2;
    final radius = 24 + reach * Curves.easeOutCubic.transform(t);
    final opacity = 1 - Curves.easeInOut.transform(t);
    final tint = color.withValues(alpha: color.a * opacity);
    final paint = Paint()
      ..shader = ui.Gradient.radial(origin, radius, [
        tint,
        tint.withValues(alpha: tint.a * .45),
        tint.withValues(alpha: 0),
      ], const [
        0,
        .45,
        1
      ]);
    canvas.save();
    canvas.transform(transform.storage);
    canvas.drawRect(bounds, paint);
    canvas.restore();
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }
}
