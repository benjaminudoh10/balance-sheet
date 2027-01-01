import 'package:balance_sheet/constants/app.dart';
import 'package:balance_sheet/theme/app_palette.dart';
import 'package:balance_sheet/utils/app_haptics.dart';
import 'package:balance_sheet/widgets/year_in_review_backdrop.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

/// Keeps each slide's decoration stable when sparse reviews omit other slides.
class YearInReviewSlide {
  const YearInReviewSlide({required this.child, required this.backdrop});

  final Widget child;
  final int backdrop;
}

/// Timed stories with tap navigation. Touches, scrolling, covered routes and
/// backgrounding pause the same clock, preserving its remaining duration.
class YearInReviewPlayer extends StatefulWidget {
  const YearInReviewPlayer(
      {super.key, required this.slides, required this.header});
  final List<YearInReviewSlide> slides;
  final Widget header;

  @override
  State<YearInReviewPlayer> createState() => _YearInReviewPlayerState();
}

class _YearInReviewPlayerState extends State<YearInReviewPlayer>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _clock = AnimationController(
    vsync: this,
    duration: AppConstants.yearInReviewSlideDuration,
    animationBehavior: AnimationBehavior.preserve,
  )..addStatusListener(_clockStatus);
  int _page = 0;
  final Set<int> _pointers = {};
  bool _accessibleNavigation = false;
  bool _scrolling = false;
  bool _foreground = true;
  bool _routeActive = true;
  bool _finished = false;

  bool get _playing =>
      !_accessibleNavigation &&
      _pointers.isEmpty &&
      !_scrolling &&
      _foreground &&
      _routeActive &&
      !_finished;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _routeActive = TickerMode.of(context);
    _accessibleNavigation = MediaQuery.accessibleNavigationOf(context);
    _syncClock();
  }

  @override
  void didUpdateWidget(YearInReviewPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_finished) return;
    if (_page >= widget.slides.length) {
      _page = widget.slides.length - 1;
      _finished = false;
      _clock.value = 0;
    }
    _syncClock();
  }

  void _syncClock() {
    if (_playing) {
      if (!_clock.isAnimating) _clock.forward();
    } else {
      _clock.stop();
    }
  }

  void _clockStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && mounted) _go(_page + 1);
  }

  void _go(int page) {
    if (_finished) return;
    _clock.stop();
    if (page >= widget.slides.length) {
      setState(() => _finished = true);
      // Only dismiss this review, including when a tap and the final timer
      // finish together or the Close control has already started popping it.
      if (ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop();
      }
      return;
    }
    AppHaptics.selection();
    setState(() {
      _page = page.clamp(0, widget.slides.length - 1);
      _finished = false;
      _scrolling = false;
    });
    _clock.value = 0;
    _syncClock();
  }

  void _touch(int pointer, bool down) {
    setState(() {
      if (down) {
        _pointers.add(pointer);
      } else {
        _pointers.remove(pointer);
      }
    });
    _syncClock();
  }

  void _setScrolling(bool scrolling) {
    if (_scrolling == scrolling) return;
    // The backdrop reads _playing during build, while the countdown listens
    // directly to its controller. Refresh both when a scroll starts or ends.
    setState(() => _scrolling = scrolling);
    _syncClock();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    setState(() => _foreground = state == AppLifecycleState.resumed);
    _syncClock();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        YearInReviewBackdrop(
            variant: widget.slides[_page].backdrop, active: _playing),
        SafeArea(
          child: Column(
            children: [
              widget.header,
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 12, 24, 8),
                child: Semantics(
                  liveRegion: true,
                  label: 'Page ${_page + 1} of ${widget.slides.length}',
                  child: AnimatedBuilder(
                    animation: _clock,
                    builder: (context, child) => Row(
                      key: const ValueKey('review_progress'),
                      children: [
                        for (var index = 0;
                            index < widget.slides.length;
                            index++) ...[
                          if (index > 0) const SizedBox(width: 6),
                          Expanded(
                            child: LinearProgressIndicator(
                              key: ValueKey('review_countdown_$index'),
                              value: index < _page
                                  ? 1
                                  : (index == _page ? _clock.value : 0),
                              color: p.mint,
                              backgroundColor: p.border,
                              borderRadius: BorderRadius.circular(4),
                              semanticsLabel: 'Slide ${index + 1}',
                              semanticsValue: index < _page
                                  ? 'Complete'
                                  : index > _page
                                      ? 'Upcoming'
                                      : '${((1 - _clock.value) * AppConstants.yearInReviewSlideDuration.inSeconds).ceil()} seconds remaining',
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              Expanded(
                child: LayoutBuilder(builder: (context, constraints) {
                  return Listener(
                    onPointerDown: (event) => _touch(event.pointer, true),
                    onPointerUp: (event) => _touch(event.pointer, false),
                    onPointerCancel: (event) => _touch(event.pointer, false),
                    child: GestureDetector(
                      key: const ValueKey('review_slide_tap_area'),
                      behavior: HitTestBehavior.opaque,
                      excludeFromSemantics: true,
                      onTapUp: (details) => _go(_page +
                          (details.localPosition.dx < constraints.maxWidth / 2
                              ? -1
                              : 1)),
                      // A hold pauses playback without becoming a navigation tap.
                      onLongPress: () {},
                      onHorizontalDragEnd: (details) {
                        final speed = details.primaryVelocity ?? 0;
                        if (speed.abs() > 100) {
                          _go(_page + (speed < 0 ? 1 : -1));
                        }
                      },
                      child: Semantics(
                        customSemanticsActions: {
                          const CustomSemanticsAction(label: 'Previous slide'):
                              () => _go(_page - 1),
                          const CustomSemanticsAction(label: 'Next slide'):
                              () => _go(_page + 1),
                        },
                        child: NotificationListener<ScrollNotification>(
                          onNotification: (notification) {
                            if (notification is ScrollStartNotification) {
                              _setScrolling(true);
                            } else if (notification is ScrollEndNotification) {
                              _setScrolling(false);
                            }
                            return false;
                          },
                          child: KeyedSubtree(
                            key: ValueKey('review_slide_$_page'),
                            child: widget.slides[_page].child,
                          ),
                        ),
                      ),
                    ),
                  );
                }),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
