import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart';

import '../../components/member_avatars.dart' show initialOf;
import '../../components/tied_knot.dart';
import '../../data/profile_repository.dart' show cleanDisplayName;
import '../auth/sign_in_motion.dart' show SignInMotion;

/// The motion of the name page (#15): one ribbon comes down with an empty
/// disc, which takes the initial of the name and lengthens as it is typed.
class NameMotion extends ChangeNotifier implements ValueListenable<KnotPose> {
  NameMotion(TickerProvider vsync)
    : _ribbon = AnimationController(vsync: vsync),
      _lock = AnimationController(vsync: vsync, duration: _lockTime),
      _recoil = AnimationController(
        vsync: vsync,
        duration: const Duration(milliseconds: 520),
      ) {
    for (final controller in [_ribbon, _lock, _recoil]) {
      controller.addListener(notifyListeners);
    }
  }

  static const Duration _lockTime = Duration(milliseconds: 700);

  final AnimationController _ribbon;
  final AnimationController _lock;
  final AnimationController _recoil;

  String _name = '';
  bool? _still;

  /// Whether the device asks for less motion: everything is then at its end
  /// at once.
  set still(bool value) {
    if (value == _still) return;
    _still = value;
    if (value) _lock.value = _recoil.value = 0;
    _reach();
  }

  void typed(String text) {
    _name = cleanDisplayName(text) ?? '';
    notifyListeners();
    _reach();
  }

  void _reach() {
    final length = 0.2 + 0.1 * math.min(1, _name.length / 6);
    if (_still ?? true) {
      _ribbon.value = length;
    } else {
      _ribbon.animateTo(
        length,
        duration: const Duration(milliseconds: 900),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void refused() {
    if (_still == false) _recoil.forward(from: 0).then((_) => _recoil.reset());
  }

  /// The name is saved: ends when the page may be left.
  Future<void> saved() async {
    if (_still != false) return;
    try {
      await _lock.forward(from: 0).orCancel;
    } on TickerCanceled {
      // The page was left, or the device now asks for less motion.
    }
  }

  @override
  KnotPose get value {
    final lock = _lock.value;
    final recoil = _recoil.value;
    return KnotPose(
      vertical: _ribbon.value,
      horizontal: 0,
      tip: initialOf(_name),
      scale: 1 - 0.035 * math.sin(math.pi * lock),
      shift: 22 * math.sin(recoil * 5 * math.pi) * math.pow(1 - recoil, 2),
      rings: [
        ...SignInMotion.ring((lock / 0.75).clamp(0, 1), width: 9),
        ...SignInMotion.ring(((lock - 0.25) / 0.75).clamp(0, 1), width: 9),
      ],
    );
  }

  @override
  void dispose() {
    for (final controller in [_ribbon, _lock, _recoil]) {
      controller.dispose();
    }
    super.dispose();
  }
}
