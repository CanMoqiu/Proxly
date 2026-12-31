import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

enum AppFeedbackTone { info, success, warning, error }

abstract final class AppFeedback {
  static const normalDuration = Duration(seconds: 3);
  static const errorDuration = Duration(seconds: 6);

  static final _stacks = Expando<_FeedbackStack>();

  static void showSnackBar(
    BuildContext context,
    String message, {
    AppFeedbackTone tone = AppFeedbackTone.info,
    Object? noticeKey,
    Duration? duration,
  }) {
    final palette = AppPalette.of(context);
    final accent = switch (tone) {
      AppFeedbackTone.info => Theme.of(context).colorScheme.primary,
      AppFeedbackTone.success => palette.success,
      AppFeedbackTone.warning => palette.warning,
      AppFeedbackTone.error => palette.error,
    };
    final overlay = Overlay.of(context, rootOverlay: true);
    final stack = _stacks[overlay] ??= _FeedbackStack(overlay);
    stack.show(noticeKey ?? Object(), message, tone, accent, palette, duration);
  }
}

class _FeedbackStack {
  _FeedbackStack(this.overlay);

  final OverlayState overlay;
  final notices = <Object, _FeedbackNotice>{};
  OverlayEntry? entry;

  void show(Object id, String message, AppFeedbackTone tone, Color accent,
      AppPalette palette, Duration? duration) {
    final notice = notices[id] ??= _FeedbackNotice();
    notice.timer?.cancel();
    notice.banner = _AppFeedbackBanner(
      key: notice.key,
      message: message,
      tone: tone,
      accent: accent,
      backgroundColor: palette.surface,
      textColor: palette.textPrimary,
      borderColor: accent.withValues(alpha: .7),
    );
    notice.key.currentState?.show();
    final current = entry;
    if (current == null) {
      late final OverlayEntry newEntry;
      newEntry = OverlayEntry(
          builder: (_) => _FeedbackStackView(stack: this, owner: newEntry));
      entry = newEntry;
      overlay.insert(newEntry);
    } else {
      current.markNeedsBuild();
    }
    late final Timer timer;
    timer = Timer(
      duration ??
          (tone == AppFeedbackTone.error
              ? AppFeedback.errorDuration
              : AppFeedback.normalDuration),
      () async {
        await notice.key.currentState?.hide();
        if (notices[id] != notice || !identical(notice.timer, timer)) return;
        notices.remove(id);
        if (notices.isEmpty) {
          entry?.remove();
          entry?.dispose();
          entry = null;
        } else {
          entry?.markNeedsBuild();
        }
      },
    );
    notice.timer = timer;
  }

  void cancelTimers(OverlayEntry owner) {
    if (!identical(owner, entry)) return;
    for (final notice in notices.values) {
      notice.timer?.cancel();
    }
    notices.clear();
    entry = null;
  }
}

class _FeedbackNotice {
  final key = GlobalKey<_AppFeedbackBannerState>();
  late _AppFeedbackBanner banner;
  Timer? timer;
}

class _FeedbackStackView extends StatefulWidget {
  const _FeedbackStackView({required this.stack, required this.owner});

  final OverlayEntry owner;

  final _FeedbackStack stack;

  @override
  State<_FeedbackStackView> createState() => _FeedbackStackViewState();
}

class _FeedbackStackViewState extends State<_FeedbackStackView> {
  @override
  void dispose() {
    widget.stack.cancelTimers(widget.owner);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final keyboard = media.viewInsets.bottom;
    final bottom = keyboard > 0 ? keyboard + 12 : media.viewPadding.bottom + 80;
    final maxHeight = math.max(0.0, media.size.height - bottom - 12);
    return Positioned(
      left: media.size.width * .25,
      right: 16,
      bottom: bottom,
      child: IgnorePointer(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: SingleChildScrollView(
            hitTestBehavior: HitTestBehavior.translucent,
            reverse: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final notice in widget.stack.notices.values) notice.banner
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AppFeedbackBanner extends StatefulWidget {
  final String message;
  final AppFeedbackTone tone;
  final Color accent;
  final Color backgroundColor;
  final Color textColor;
  final Color borderColor;

  const _AppFeedbackBanner({
    super.key,
    required this.message,
    required this.tone,
    required this.accent,
    required this.backgroundColor,
    required this.textColor,
    required this.borderColor,
  });

  @override
  State<_AppFeedbackBanner> createState() => _AppFeedbackBannerState();
}

class _AppFeedbackBannerState extends State<_AppFeedbackBanner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
    reverseDuration: const Duration(milliseconds: 160),
  );
  late final Animation<Offset> _slide = Tween<Offset>(
    begin: const Offset(1.15, 0),
    end: Offset.zero,
  ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic));
  late final Animation<double> _fade = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOut,
  );

  @override
  void initState() {
    super.initState();
    _controller.forward();
  }

  void show() => _controller.forward();

  Future<void> hide() async {
    try {
      await _controller.reverse().orCancel;
    } on TickerCanceled {
      // A keyed update may resume this notice before it leaves.
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final keyboardInset = media.viewInsets.bottom;
    final restingBottom =
        keyboardInset > 0 ? keyboardInset + 12 : media.viewPadding.bottom + 80;
    final lowerHalfHeight =
        media.size.height - restingBottom - media.size.height * 0.5 - 16;
    final maxBannerHeight = math.max(40.0, lowerHalfHeight);

    return SizeTransition(
      sizeFactor: _fade,
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: SlideTransition(
          position: _slide,
          child: FadeTransition(
            opacity: _fade,
            child: Material(
              key: const ValueKey('app_feedback_banner'),
              color: widget.backgroundColor,
              elevation: 6,
              shadowColor: Colors.black.withValues(alpha: 0.24),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
                side: BorderSide(color: widget.borderColor),
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: maxBannerHeight),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Icon(
                          widget.tone == AppFeedbackTone.error
                              ? Icons.error_outline_rounded
                              : widget.tone == AppFeedbackTone.warning
                                  ? Icons.warning_amber_rounded
                                  : widget.tone == AppFeedbackTone.success
                                      ? Icons.check_circle_outline_rounded
                                      : Icons.info_outline_rounded,
                          color: widget.accent,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: SingleChildScrollView(
                          child: Text(
                            widget.message,
                            style: TextStyle(color: widget.textColor),
                          ),
                        ),
                      ),
                    ],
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

mixin TransientFeedbackStateMixin<T extends StatefulWidget> on State<T> {
  final Map<Object, Timer> _feedbackTimers = <Object, Timer>{};

  void scheduleFeedbackClear(
    Object channel, {
    required bool isError,
    required VoidCallback clear,
  }) {
    _feedbackTimers.remove(channel)?.cancel();
    _feedbackTimers[channel] = Timer(
      isError ? AppFeedback.errorDuration : AppFeedback.normalDuration,
      () {
        _feedbackTimers.remove(channel);
        if (mounted) clear();
      },
    );
  }

  void cancelFeedbackClear(Object channel) {
    _feedbackTimers.remove(channel)?.cancel();
  }

  @mustCallSuper
  void disposeTransientFeedback() {
    for (final timer in _feedbackTimers.values) {
      timer.cancel();
    }
    _feedbackTimers.clear();
  }
}
