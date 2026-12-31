import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// Keep one frame clock while the pointer continuously retargets a spring.
class SelectorSpring extends Simulation {
  late ScrollSpringSimulation _segment;
  double _start = 0;

  void follow(
      AnimationController controller, SpringDescription spring, double target) {
    final running = controller.isAnimating;
    _segment = ScrollSpringSimulation(
        spring, controller.value, target, controller.velocity);
    _start = running ? controller.lastElapsedDuration!.inMicroseconds / 1e6 : 0;
    if (!running) controller.animateWith(this);
  }

  @override
  double x(double time) => _segment.x(time - _start);
  @override
  double dx(double time) => _segment.dx(time - _start);
  @override
  bool isDone(double time) => _segment.isDone(time - _start);
}

/// A continuous, equal-width selector. Only completed gestures commit a value.
class SlidingSelector extends StatefulWidget {
  const SlidingSelector({
    super.key,
    required this.count,
    required this.selected,
    required this.onSelect,
    required this.activeColor,
    required this.inactiveColor,
    required this.indicatorBuilder,
    required this.itemBuilder,
    this.indicatorRadius = 12,
    this.enabled = true,
    this.allowReselect = false,
    this.magnify = false,
    this.elasticIndicator = false,
  })  : assert(count > 0 && selected >= 0 && selected < count),
        assert(!magnify || !elasticIndicator);

  final int count, selected;
  final double indicatorRadius;
  final bool enabled, allowReselect, magnify;

  /// Slide a standalone marker without clipping the labels to its bounds.
  final bool elasticIndicator;
  final Color activeColor, inactiveColor;
  final ValueChanged<int> onSelect;
  final Widget Function(bool lifted) indicatorBuilder;
  final Widget Function(int index, Color color, double magnification)
      itemBuilder;

  @override
  State<SlidingSelector> createState() => _SlidingSelectorState();
}

class _SlidingSelectorState extends State<SlidingSelector>
    with TickerProviderStateMixin {
  static const _follow =
      SpringDescription(mass: 1, stiffness: 2100, damping: 86);
  static const _snap = SpringDescription(mass: 1, stiffness: 530, damping: 38);
  static const _bounce =
      SpringDescription(mass: 1, stiffness: 860, damping: 35);
  late final _travel = AnimationController.unbounded(
      vsync: this, value: widget.selected.toDouble());
  final _lensSpring = SelectorSpring();
  double _destinationX = 0;
  late final _lift = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 115),
    reverseDuration: const Duration(milliseconds: 190),
  );
  late final _motion = Listenable.merge([_travel, _lift]);

  void _raise() {
    if (!widget.magnify || MediaQuery.disableAnimationsOf(context)) return;
    _lift.forward().whenComplete(() {
      if (mounted && position == null && pressed == null) _lift.reverse();
    });
  }

  @override
  void dispose() {
    _lift.dispose();
    _travel.dispose();
    super.dispose();
  }

  void _move(double target, {bool tracking = false}) {
    _destinationX = target;
    if (MediaQuery.disableAnimationsOf(context)) {
      _travel.value = target;
    } else if (widget.magnify) {
      _lensSpring.follow(_travel, tracking ? _follow : _snap, target);
    } else if (tracking) {
      _travel.value = target;
    } else if (widget.elasticIndicator) {
      _lensSpring.follow(_travel, _bounce, target);
    } else {
      _travel.animateTo(target,
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOutCubic);
    }
  }

  // Compress as the lens brakes, then settle with its position spring.
  double get _deformation {
    final velocity = _travel.velocity;
    final speed = velocity.abs();
    final remaining = (_destinationX - _travel.value) * velocity.sign;
    final stretch = .19 * speed / (speed + 5);
    final braking = (speed - remaining * 19).clamp(0.0, 8.0);
    return (stretch - .053 * braking).clamp(-.075, .18);
  }

  double? position;
  int? pressed;
  int get last => widget.count - 1;

  @override
  void didUpdateWidget(SlidingSelector oldWidget) {
    super.didUpdateWidget(oldWidget);
    final reset = widget.count != oldWidget.count ||
        oldWidget.magnify != widget.magnify ||
        oldWidget.elasticIndicator != widget.elasticIndicator;
    if (reset ||
        widget.selected != oldWidget.selected ||
        (oldWidget.enabled && !widget.enabled)) {
      position = null;
      pressed = null;
      if (_lift.isCompleted) _lift.reverse();
      // A tab can become busy in the same frame that commits its new index.
      if (reset || (!widget.enabled && !widget.elasticIndicator)) {
        _travel.value = widget.selected.toDouble();
      } else {
        _move(widget.selected.toDouble());
      }
    }
  }

  void cancel() {
    if (pressed == null && position == null) return;
    _move(widget.selected.toDouble());
    setState(() {
      position = null;
      pressed = null;
      if (_lift.isCompleted) _lift.reverse();
    });
  }

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final reduced = MediaQuery.disableAnimationsOf(context);

    final flat = !widget.magnify;
    final scale = !flat && !reduced;

    return LayoutBuilder(builder: (context, bounds) {
      final width = bounds.maxWidth / widget.count;
      void track(double x) {
        final offset = (rtl ? bounds.maxWidth - x : x) / width - .5;
        final next = offset.clamp(0.0, last.toDouble());
        final excess = offset - next;
        final pull = scale ? .12 * excess / (.4 + excess.abs()) : 0.0;
        if (position == null) _raise();
        _move(next + pull, tracking: true);
        setState(() => position = next);
      }

      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        dragStartBehavior: DragStartBehavior.down,
        onHorizontalDragStart: !widget.enabled
            ? null
            : (event) {
                if (width <= 0) return;
                final dx = event.localPosition.dx;
                final leading = rtl ? bounds.maxWidth - dx : dx;
                final segment = (leading / width).floor().clamp(0, last);
                if (segment == widget.selected) track(dx);
              },
        onHorizontalDragUpdate: !widget.enabled
            ? null
            : (event) {
                if (position != null) track(event.localPosition.dx);
              },
        onHorizontalDragCancel: !widget.enabled
            ? null
            : () {
                if (!widget.elasticIndicator || position != null) cancel();
              },
        onHorizontalDragEnd: !widget.enabled
            ? null
            : (details) {
                final at = position;
                if (!widget.enabled || at == null) return;
                final velocity =
                    (details.primaryVelocity ?? 0) * (rtl ? -1 : 1);
                final lead = (velocity * .065 / width).clamp(-1.0, 1.0);
                final destination = (at + lead).round().clamp(0, last);
                cancel();
                if (destination != widget.selected) {
                  widget.onSelect(destination);
                }
              },
        child: Listener(
          onPointerCancel: (_) => cancel(),
          child: widget.elasticIndicator
              ? Stack(
                  fit: StackFit.expand,
                  clipBehavior: Clip.none,
                  children: [
                    PositionedDirectional(
                      start: 0,
                      top: 0,
                      bottom: 0,
                      width: width,
                      child: IgnorePointer(
                        child: AnimatedBuilder(
                          animation: _travel,
                          child: widget.indicatorBuilder(false),
                          builder: (_, child) => Transform.translate(
                            offset: Offset(
                              _travel.value.clamp(-.13, last + .13) *
                                  width *
                                  (rtl ? -1 : 1),
                              0,
                            ),
                            child: Transform.scale(
                              scaleX: reduced ? 1 : 1 + 3 * _deformation,
                              child: child,
                            ),
                          ),
                        ),
                      ),
                    ),
                    _destinations(context, widget.selected.toDouble(), false,
                        Size(width, bounds.maxHeight), width),
                  ],
                )
              : AnimatedBuilder(
                  animation: _motion,
                  builder: (context, _) {
                    final x = _travel.value.clamp(-.13, last + .13);
                    final lift = scale
                        ? Curves.easeOutCubic.transform(_lift.value)
                        : 0.0;
                    final lifted = lift > .01;
                    final stretch = scale ? _deformation : 0.0;
                    final size = Size(width * (1 + lift * .08 + stretch),
                        bounds.maxHeight * (1 + lift * .22 - stretch * .52));
                    return Stack(
                        fit: StackFit.expand,
                        clipBehavior: Clip.none,
                        children: [
                          PositionedDirectional(
                              start: (x + .5) * width - size.width / 2,
                              width: size.width,
                              top: (bounds.maxHeight - size.height) / 2,
                              height: size.height,
                              child: IgnorePointer(
                                  child: widget.indicatorBuilder(lifted))),
                          _destinations(
                              context, x, scale && lifted, size, width),
                        ]);
                  },
                ),
        ),
      );
    });
  }

  Widget _destinations(BuildContext context, double center, bool magnify,
          Size indicatorSize, double width) =>
      Material(
        type: MaterialType.transparency,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var index = 0; index < widget.count; index++)
              Expanded(
                child: _destination(
                    context, index, center, magnify, indicatorSize, width),
              ),
          ],
        ),
      );

  Widget _destination(BuildContext context, int index, double center,
      bool magnify, Size lensSize, double width) {
    final proximity = (1 - (center - index).abs()).clamp(0.0, 1.0);
    final offset = (center - index) *
        (Directionality.of(context) == TextDirection.rtl ? -1 : 1);
    Widget item(Color color) =>
        widget.itemBuilder(index, color, magnify ? proximity : 0);
    Widget label() {
      if (widget.elasticIndicator) {
        return item(widget.selected == index
            ? widget.activeColor
            : widget.inactiveColor);
      }
      if (offset == 0) return item(widget.activeColor);
      if (offset.abs() * width >= (lensSize.width + width) / 2) {
        return item(widget.inactiveColor);
      }
      final clipper =
          _IndicatorClipper(offset, lensSize, widget.indicatorRadius);
      return Stack(fit: StackFit.expand, children: [
        ClipPath(
          clipper: _OutsideIndicator(clipper),
          child: item(widget.inactiveColor),
        ),
        ExcludeSemantics(
          child: IgnorePointer(
            child: ClipRRect(clipper: clipper, child: item(widget.activeColor)),
          ),
        ),
      ]);
    }

    return Semantics(
      button: true,
      enabled: widget.enabled,
      selected: widget.selected == index,
      child: InkWell(
        splashFactory: NoSplash.splashFactory,
        highlightColor: Colors.transparent,
        enableFeedback: false,
        onTapDown: !widget.enabled || index != widget.selected
            ? null
            : (_) {
                _raise();
                _move(index.toDouble());
                setState(() => pressed = index);
              },
        onTapCancel: !widget.enabled
            ? null
            : () {
                if (position == null) cancel();
              },
        onTap: !widget.enabled
            ? null
            : () {
                // A committed title tap continues toward the pressed tab.
                if (!widget.elasticIndicator || index == widget.selected) {
                  cancel();
                }
                if (index != widget.selected || widget.allowReselect) {
                  if (widget.elasticIndicator) _move(index.toDouble());
                  widget.onSelect(index);
                }
              },
        child: label(),
      ),
    );
  }
}

/// The lens and the foreground use the same animated position and scale.
class _IndicatorClipper extends CustomClipper<RRect> {
  const _IndicatorClipper(this.offset, this.lensSize, this.radius);
  final double offset, radius;
  final Size lensSize;
  @override
  RRect getClip(Size size) {
    final rect = Rect.fromCenter(
        center: Offset(size.width * (.5 + offset), size.height / 2),
        width: lensSize.width,
        height: lensSize.height);
    return RRect.fromRectAndRadius(rect, Radius.circular(radius)).scaleRadii();
  }

  @override
  bool shouldReclip(_IndicatorClipper old) =>
      old.offset != offset || old.lensSize != lensSize || old.radius != radius;
}

class _OutsideIndicator extends CustomClipper<Path> {
  const _OutsideIndicator(this.lens);
  final _IndicatorClipper lens;
  @override
  Path getClip(Size size) => Path.combine(
      PathOperation.difference,
      Path()..addRect(Offset.zero & size),
      Path()..addRRect(lens.getClip(size)));
  @override
  bool shouldReclip(_OutsideIndicator old) => lens.shouldReclip(old.lens);
}
