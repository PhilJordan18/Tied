import 'package:flutter/widgets.dart';

import 'session_gate.dart';

/// Rebuilds what [builder] gives from nothing when the signed-in member ends or is
/// replaced, so that no page, navigation stack or provider of the previous
/// person survives (#14). Place it above the `ProviderScope`; the gate lives
/// above it.
///
/// | Change | What [builder] gave |
/// |---|---|
/// | nobody → A | kept: the router returns to the page asked for |
/// | A → nobody, A → B | discarded |
class SessionBoundary extends StatefulWidget {
  const SessionBoundary({
    super.key,
    required this.session,
    required this.builder,
  });

  final SessionGate session;

  /// `restarted` is true once a member's pages were discarded: the app must
  /// then open on its home, not on the address the previous member came by.
  final Widget Function({required bool restarted}) builder;

  @override
  State<SessionBoundary> createState() => _SessionBoundaryState();
}

class _SessionBoundaryState extends State<SessionBoundary> {
  String? _member;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _member = widget.session.currentMemberId;
    widget.session.addListener(_onChange);
  }

  @override
  void dispose() {
    widget.session.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    final now = widget.session.currentMemberId;
    if (_member != null && now != _member) setState(() => _generation++);
    _member = now;
  }

  @override
  Widget build(BuildContext context) => KeyedSubtree(
    key: ValueKey(_generation),
    child: widget.builder(restarted: _generation > 0),
  );
}
