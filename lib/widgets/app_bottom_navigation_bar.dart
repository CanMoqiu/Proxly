import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../l10n/app_locale.dart';
import '../theme/app_theme.dart';
import '../theme/appearance.dart';
import 'navigation_glass.dart';
import 'sliding_selector.dart';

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
    final style = Appearance.current.value;
    final floating = style.floating;
    final glass = style.glass;
    final selected = showProxyTabs ? currentIndex : (currentIndex == 3 ? 1 : 0);
    void select(int index) => onTap(showProxyTabs || index == 0 ? index : 3);
    final scheme = theme.colorScheme;
    final items = [
      BottomNavigationBarItem(
          icon: const Icon(Icons.home_rounded), label: tr('首页')),
      if (showProxyTabs) ...[
        BottomNavigationBarItem(
            icon: _navigationIcon('assets/icons/proxy.svg'), label: tr('代理')),
        BottomNavigationBarItem(
            icon: _navigationIcon('assets/icons/link.svg'), label: tr('连接')),
      ],
      BottomNavigationBarItem(
          icon: const Icon(Icons.settings_rounded), label: tr('设置')),
    ];
    final navigationTheme = theme.copyWith(
        splashColor: scheme.primary.withValues(alpha: .14),
        highlightColor: Colors.transparent,
        splashFactory: const NavigationInkFactory());
    if (!floating) {
      return Theme(
          data: navigationTheme,
          child: BottomNavigationBar(
            enableFeedback: false,
            type: BottomNavigationBarType.fixed,
            showUnselectedLabels: false,
            backgroundColor: palette.surface,
            unselectedItemColor: palette.textSecondary,
            selectedItemColor: scheme.primary,
            currentIndex: selected,
            onTap: select,
            items: items,
          ));
    }
    final dark = scheme.brightness == Brightness.dark;
    final radius = BorderRadius.circular(60);
    return SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(20, 0, 20, 10),
        child: Align(
            heightFactor: 1,
            child: SizedBox(
                width: 8 + items.length * 86.0,
                height: 62 +
                    (MediaQuery.textScalerOf(context).scale(11) - 11)
                        .clamp(0, 12),
                child: _DockMotion(
                    child: DecoratedBox(
                        decoration: BoxDecoration(
                            borderRadius: radius,
                            boxShadow: dark && glass == GlassLevel.strong
                                ? null
                                : [
                                    BoxShadow(
                                        color: scheme.shadow.withValues(
                                            alpha: dark ? .24 : .14),
                                        blurStyle: BlurStyle.outer,
                                        blurRadius: 14),
                                  ]),
                        child: NavigationGlass(
                            level: glass,
                            radius: radius,
                            child: Padding(
                                padding: const EdgeInsets.all(4),
                                child: _FloatingSelector(
                                    items: items,
                                    selected: selected,
                                    glass: glass,
                                    onSelect: select))))))));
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

/// Keep pointer coordinates independent of the dock's visual transform.
class _DockMotion extends StatefulWidget {
  const _DockMotion({required this.child});
  final Widget child;

  @override
  State<_DockMotion> createState() => _DockMotionState();
}

class _DockMotionState extends State<_DockMotion>
    with TickerProviderStateMixin {
  final _pressSpring =
      SpringDescription.withDampingRatio(mass: 1, stiffness: 520, ratio: .74);
  late final _press = AnimationController.unbounded(vsync: this);
  late final _pull = AnimationController.unbounded(vsync: this);
  late final _motion = Listenable.merge([_press, _pull]);
  final _pullSpring = SelectorSpring();
  int? _pointer;

  void _swell(double target) {
    _press.animateWith(ScrollSpringSimulation(
        _pressSpring, _press.value, target, _press.velocity));
  }

  void _release(PointerEvent event) {
    if (_pointer != event.pointer) return;
    _pointer = null;
    _pullSpring.follow(_pull, _pressSpring, 0);
    _swell(0);
  }

  @override
  void dispose() {
    _press.dispose();
    _pull.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return widget.child;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (event) {
        if (_pointer != null) return;
        _pointer = event.pointer;
        _swell(1);
      },
      onPointerMove: (event) {
        if (_pointer != event.pointer) return;
        final x = event.localPosition.dx;
        final excess = x - x.clamp(0.0, context.size!.width);
        if (excess != 0 || _pull.value != 0 || _pull.isAnimating) {
          _pullSpring.follow(
              _pull, _pressSpring, 10 * excess / (32 + excess.abs()));
        }
      },
      onPointerUp: _release,
      onPointerCancel: _release,
      child: AnimatedBuilder(
        animation: _motion,
        child: widget.child,
        builder: (context, child) {
          final scale = 1 + .022 * _press.value;
          return Transform.translate(
            offset: Offset(_pull.value, -1.5 * _press.value),
            transformHitTests: false,
            child: Transform.scale(
              scaleX: scale + _pull.value.abs() * .0015,
              scaleY: scale,
              transformHitTests: false,
              child: child,
            ),
          );
        },
      ),
    );
  }
}

class _FloatingSelector extends StatelessWidget {
  const _FloatingSelector(
      {required this.items,
      required this.selected,
      required this.glass,
      required this.onSelect});
  final List<BottomNavigationBarItem> items;
  final int selected;
  final GlassLevel glass;
  final ValueChanged<int> onSelect;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final level = glass;
    final shadows = level == GlassLevel.strong
        ? [
            Shadow(color: scheme.surface.withValues(alpha: .95), blurRadius: 3),
            Shadow(color: scheme.surface.withValues(alpha: .85), blurRadius: 6),
          ]
        : null;
    return SlidingSelector(
        count: items.length,
        selected: selected,
        onSelect: onSelect,
        allowReselect: true,
        indicatorRadius: 64,
        magnify: true,
        activeColor: scheme.primary,
        inactiveColor: scheme.onSurfaceVariant,
        indicatorBuilder: (lifted) =>
            _SelectionLens(glass: level, lifted: lifted),
        itemBuilder: (index, color, proximity) {
          final item = items[index];
          return Center(
            child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      IconTheme(
                          data: IconThemeData(
                              size: 26 + 3 * proximity,
                              shadows: shadows,
                              color: color),
                          child: item.icon),
                      const SizedBox(height: 1),
                      Text(item.label!,
                          maxLines: 1,
                          style: TextStyle(
                              shadows: shadows,
                              fontSize: 11,
                              height: 1.15,
                              fontWeight: FontWeight.w600,
                              color: color)),
                    ]))),
          );
        });
  }
}

class _SelectionLens extends StatelessWidget {
  const _SelectionLens({required this.glass, required this.lifted});
  final GlassLevel glass;
  final bool lifted;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final liquid = lifted || glass == GlassLevel.strong;
    final dark = colors.brightness == Brightness.dark;
    final base = dark ? colors.surfaceContainerHighest : colors.surface;
    final light = Colors.white;
    final highlight = light.withValues(alpha: lifted ? .85 : .52);
    final edge = dark || lifted
        ? (liquid ? highlight : light.withValues(alpha: .18))
        : colors.onSurface.withValues(alpha: .10);
    final fill = MediaQuery.highContrastOf(context)
        ? colors.sliderFill
        : !dark && !lifted
            ? colors.onSurface
                .withValues(alpha: glass == GlassLevel.strong ? .095 : .085)
            : switch (glass) {
                GlassLevel.gaussian =>
                  colors.sliderFill.withValues(alpha: lifted ? .09 : .78),
                GlassLevel.strong =>
                  colors.sliderFill.withValues(alpha: lifted ? .025 : .16),
              };
    return NavigationLens(
      lifted: lifted,
      child: AnimatedContainer(
        key: const ValueKey('floating_tab_selector'),
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 150),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(64),
          color: fill,
          gradient: lifted || (dark && liquid)
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    light.withValues(alpha: dark ? .12 : .21),
                    Colors.transparent,
                    base.withValues(alpha: .025),
                    light.withValues(alpha: .17)
                  ],
                  stops: const [0, .24, .78, 1],
                )
              : null,
          border: Border.all(color: edge, width: liquid ? 1.1 : .7),
          boxShadow: glass != GlassLevel.gaussian
              ? null
              : [
                  BoxShadow(
                      color: colors.shadow.withValues(alpha: .05),
                      offset: const Offset(0, 1),
                      blurRadius: 4,
                      blurStyle: BlurStyle.outer),
                ],
        ),
      ),
    );
  }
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
      duration: const Duration(milliseconds: 290),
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
