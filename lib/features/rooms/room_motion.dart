import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart';

import '../../components/tied_knot.dart';
import '../../data/profile_repository.dart' show cleanDisplayName;

/// What the two motions of a room share: numbers that go somewhere, at once
/// when the device asks for less motion, and the recoil of a failure.
abstract class _RibbonMotion extends ChangeNotifier
    implements ValueListenable<KnotPose> {
  _RibbonMotion(this._vsync) {
    _recoil.addListener(notifyListeners);
  }

  final TickerProvider _vsync;
  final List<AnimationController> _numbers = [];
  late final AnimationController _recoil = AnimationController(
    vsync: _vsync,
    duration: const Duration(milliseconds: 520),
  );
  final Map<AnimationController, double> _goals = {};
  bool? _still;

  AnimationController _number() {
    final number = AnimationController.unbounded(vsync: _vsync)
      ..addListener(notifyListeners);
    _numbers.add(number);
    return number;
  }

  /// Whether the device asks for less motion: everything is then at its end
  /// at once.
  set still(bool value) {
    if (value == _still) return;
    _still = value;
    if (!value) return;
    _recoil.value = 0;
    _goals.forEach((number, goal) => number.value = goal);
  }

  Future<void> _to(AnimationController number, double goal, int ms) async {
    if (_goals[number] == goal) return;
    _goals[number] = goal;
    if (_still ?? true) {
      number.value = goal;
      return;
    }
    try {
      await number
          .animateTo(
            goal,
            duration: Duration(milliseconds: ms),
            curve: Curves.easeOutCubic,
          )
          .orCancel;
    } on TickerCanceled {
      // Left, or on its way somewhere else.
    }
  }

  /// Something did not work.
  void refused() {
    if (_still == false) _recoil.forward(from: 0);
  }

  double get _shift {
    final t = _recoil.value;
    return 22 * math.sin(t * 5 * math.pi) * math.pow(1 - t, 2).toDouble();
  }

  @override
  void dispose() {
    for (final controller in [..._numbers, _recoil]) {
      controller.dispose();
    }
    super.dispose();
  }
}

/// The name of a new room is written on the ribbon, which grows with it, then
/// goes all the way round once the room exists (#16).
class NewRoomMotion extends _RibbonMotion {
  NewRoomMotion(super.vsync);

  late final AnimationController _written = _number();
  late final AnimationController _round = _number();
  String _name = '';

  void typed(String text) {
    _name = (cleanDisplayName(text) ?? '').toUpperCase();
    notifyListeners();
    _to(_written, _name.characters.length.toDouble(), 420);
  }

  /// Ends when the page may be left.
  Future<void> created() => _to(_round, 1, 700);

  @override
  KnotPose get value => KnotPose(
    vertical: 0,
    horizontal: _round.value.clamp(0, 1),
    word: _name,
    written: math.max(0, _written.value),
    shift: _shift,
  );
}

/// The knot of a room: the ribbon of its creator, and one strand for each
/// other member. While its link is live, one more place lies open (#16);
/// someone who asks holds it by a strand that is not tied yet (#17).
class RoomMotion extends _RibbonMotion {
  RoomMotion(super.vsync);

  /// Beyond this the strands would be too thin: the avatars say how many.
  static const int mostStrands = 9;

  late final AnimationController _tied = _number();
  late final AnimationController _open = _number();
  late final AnimationController _asking = _number();
  late final AnimationController _slots = _number();
  int? _count;
  int _others = 0;
  String _asker = '';
  bool _tying = false;

  /// [open] is how far the free place reaches: all the way for a live link.
  /// [asker] is the initial of the first person who asks, or null.
  void show({required int others, required double open, String? asker}) {
    final before = _count;
    _count = others;
    _others = math.min(others, mostStrands);
    // The strand that was tied is now the one of a member.
    if (before != null && others > before) _asking.value = _goals[_asking] = 0;
    if (others != before) _tying = false;
    final slots = math.max(1, _others + (asker != null || open > 0 ? 1 : 0));
    if (before == null) {
      _slots.value = _goals[_slots] = slots.toDouble();
    } else if (!_tying) {
      _to(_slots, slots.toDouble(), 900);
    }
    _to(_tied, _others == 0 ? 0 : 1, 1400);
    _to(_open, open, 900);
    if (_tying) return;
    if (asker != null) _asker = asker;
    _to(_asking, asker == null ? 0 : KnotPose.askingRest, 900);
  }

  /// The person called [asker] is accepted. Ends when their strand is tied; it
  /// stays so until the room has one more member.
  Future<void> tie(String asker) {
    _tying = true;
    _asker = asker;
    return _to(_asking, 1, 900);
  }

  @override
  KnotPose get value => KnotPose(
    vertical: _tied.value.clamp(0, 1),
    people: _others,
    slots: math.max(1, _slots.value),
    open: _open.value.clamp(0, 1),
    asking: _asking.value.clamp(0, 1),
    asker: _asker,
    shift: _shift,
  );
}
