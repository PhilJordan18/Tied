import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart';

import '../../components/tied_knot.dart';

/// How long a new sign-in keeps the page, for the knot to lock before the
/// router leaves. Nothing when the device asks for less motion.
Duration signedInPause() {
  final asked =
      WidgetsBinding.instance.platformDispatcher.accessibilityFeatures;
  return asked.disableAnimations || asked.reduceMotion
      ? Duration.zero
      : SignInMotion._lockTime;
}

/// The motion of the sign-in page (#14): the knot ties itself once and the
/// form follows, then the knot answers what happens. At rest nothing runs.
///
/// Lives above the layout, so that a resize or the keyboard replays nothing.
class SignInMotion extends ChangeNotifier implements ValueListenable<KnotPose> {
  SignInMotion(TickerProvider vsync)
    : _entrance = AnimationController(vsync: vsync, duration: _entranceTime),
      _glint = AnimationController(
        vsync: vsync,
        duration: const Duration(milliseconds: 2400),
      ),
      _glintStrength = AnimationController(
        vsync: vsync,
        duration: const Duration(milliseconds: 220),
      ),
      _digit = AnimationController(
        vsync: vsync,
        duration: const Duration(milliseconds: 280),
        value: 1,
      ),
      _lock = AnimationController(vsync: vsync, duration: _lockTime),
      _recoil = AnimationController(
        vsync: vsync,
        duration: const Duration(milliseconds: 520),
      ) {
    for (final controller in _all) {
      controller.addListener(notifyListeners);
    }
    // The light fades out where it is, then stops.
    _glintStrength.addStatusListener((status) {
      if (status.isDismissed) _glint.stop();
    });
  }

  static const int _draw = 3300;
  static const int _stagger = 560;
  // Under 5 s: motion that starts by itself must not last longer (WCAG 2.2.2).
  static const Duration _entranceTime = Duration(milliseconds: 4900);
  static const Duration _lockTime = Duration(milliseconds: 750);
  static const Curve _sweep = Cubic(0.16, 1, 0.30, 1);

  final AnimationController _entrance;
  final AnimationController _glint;
  final AnimationController _glintStrength;
  final AnimationController _digit;
  final AnimationController _lock;
  final AnimationController _recoil;

  List<AnimationController> get _all => [
    _entrance,
    _glint,
    _glintStrength,
    _digit,
    _lock,
    _recoil,
  ];

  bool? _still;

  /// Whether the device asks for less motion: everything is then at its end
  /// at once. The first call starts the entrance otherwise.
  set still(bool value) {
    if (value == _still) return;
    final first = _still == null;
    _still = value;
    if (value) {
      _entrance.value = 1;
      _glintStrength.value = 0;
      _glint.stop();
      _digit.value = 1;
      _lock.value = 0;
      _recoil.value = 0;
    } else if (first) {
      _entrance.forward();
    }
  }

  bool get _moves => _still == false;

  /// A request is in flight.
  set waiting(bool value) {
    if (!_moves) return;
    if (value) {
      if (!_glint.isAnimating) _glint.repeat();
      _glintStrength.forward();
    } else {
      _glintStrength.reverse();
    }
  }

  void digit() {
    if (_moves) _digit.forward(from: 0);
  }

  void locked() {
    if (_moves) _lock.forward(from: 0);
  }

  void refused() {
    if (_moves) _recoil.forward(from: 0);
  }

  static double _part(double value, int from, int to, Curve curve) => Interval(
    from / _entranceTime.inMilliseconds,
    to / _entranceTime.inMilliseconds,
    curve: curve,
  ).transform(value);

  @override
  KnotPose get value {
    final t = _entrance.value;
    // The sweep is all but over long before its end: the knot settles then.
    final settle = _part(t, 2900, 4300, Curves.easeOutCubic);
    final lock = _lock.value;
    final recoil = _recoil.value;
    return KnotPose(
      vertical: _part(t, 0, _draw, _sweep),
      horizontal: _part(t, _stagger, _stagger + _draw, _sweep),
      scale: 1.03 - 0.03 * settle - 0.035 * math.sin(math.pi * lock),
      shift: recoil == 0
          ? 0
          : 18 *
                math.sin(recoil * 5 * math.pi) *
                math.pow(1 - recoil, 2).toDouble(),
      rings: [
        ..._ring(_part(t, 3300, 4900, Curves.linear), width: 7),
        ..._ring((lock / 0.75).clamp(0, 1), width: 9),
        ..._ring(((lock - 0.25) / 0.75).clamp(0, 1), width: 9),
        // A hairline for a digit.
        ..._ring(_digit.value, width: 2, reach: 70),
      ],
      glint: _glint.value,
      // Only on a finished knot.
      glintStrength: _glintStrength.value * settle,
    );
  }

  /// A circle that grows from the weave and fades, at [progress] of its way.
  static Iterable<({double radius, double width, double opacity})> _ring(
    double progress, {
    required double width,
    double reach = 260,
  }) sync* {
    if (progress <= 0 || progress >= 1) return;
    yield (
      radius: 190 + reach * Curves.easeOutCubic.transform(progress),
      width: width * (1 - progress / 2),
      opacity: 0.5 * (1 - progress),
    );
  }

  /// [child] fading in and rising to its place, [order] steps after the
  /// first one. It takes taps and keys, and is read out, from the start.
  Widget cascade(int order, Widget child) {
    final from = 270 + 45 * order;
    final arrival = _entrance.drive(
      CurveTween(
        curve: Interval(
          from / _entranceTime.inMilliseconds,
          (from + 560) / _entranceTime.inMilliseconds,
          curve: Curves.easeOutCubic,
        ),
      ),
    );
    return FadeTransition(
      opacity: arrival,
      alwaysIncludeSemantics: true,
      child: AnimatedBuilder(
        animation: arrival,
        builder: (context, child) => Transform.translate(
          offset: Offset(0, 12 * (1 - arrival.value)),
          child: child,
        ),
        child: child,
      ),
    );
  }

  @override
  void dispose() {
    for (final controller in _all) {
      controller.dispose();
    }
    super.dispose();
  }
}
