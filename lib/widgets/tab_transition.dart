import 'package:flutter/material.dart';

import '../theme/appearance.dart';

/// Keep each tab in its own stable slot, including during interrupted transitions.
class TabTransition extends StatefulWidget {
  const TabTransition(
      {super.key,
      required this.index,
      required this.motion,
      required this.children,
      this.stationaryTab});
  final int index;
  final TabMotion motion;
  final List<Widget> children;

  /// A tab whose own toolbar animates independently of the shell.
  final int? stationaryTab;

  @override
  State<TabTransition> createState() => _TabTransitionState();
}

class _TabTransitionState extends State<TabTransition>
    with SingleTickerProviderStateMixin {
  late final AnimationController progress =
      AnimationController(vsync: this, value: 1);
  int previous = 0;

  @override
  void didUpdateWidget(TabTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index == widget.index) return;
    previous = oldWidget.index;
    if (widget.motion == TabMotion.none ||
        widget.stationaryTab == widget.index ||
        oldWidget.stationaryTab == previous ||
        MediaQuery.disableAnimationsOf(context)) {
      progress.value = 1;
    } else {
      progress.duration =
          Duration(milliseconds: widget.motion == TabMotion.fade ? 340 : 260);
      progress.forward(from: 0);
    }
  }

  @override
  void dispose() {
    progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ClipRect(
      child: AnimatedBuilder(
          animation: progress,
          builder: (context, _) {
            final t = Curves.easeOutCubic.transform(progress.value);
            // Stagger the fades so similar pages remain distinct without a blank frame.
            final fadeIn = const Interval(.18, 1, curve: Curves.easeInOut)
                .transform(progress.value);
            final fadeOut = 1 -
                const Interval(0, .82, curve: Curves.easeInOut)
                    .transform(progress.value);
            final direction = widget.index > previous ? 1.0 : -1.0;
            return Stack(fit: StackFit.expand, children: [
              for (final (i, page) in widget.children.indexed)
                Offstage(
                    offstage: i != widget.index &&
                        (i != previous || progress.isCompleted),
                    child: ExcludeSemantics(
                        excluding: i != widget.index,
                        child: IgnorePointer(
                            ignoring: i != widget.index,
                            child: FractionalTranslation(
                                translation: widget.motion == TabMotion.slide
                                    ? Offset(
                                        direction *
                                            (i == widget.index ? 1 - t : -t),
                                        0)
                                    : Offset.zero,
                                child: Opacity(
                                    opacity: widget.motion == TabMotion.fade
                                        ? (i == widget.index ? fadeIn : fadeOut)
                                        : 1,
                                    child: page))))),
            ]);
          }));
}
