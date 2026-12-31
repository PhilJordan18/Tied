import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/screens/placeholder_screen.dart' show PageHeading;
import '../../components/big_form.dart';
import '../../components/member_avatars.dart' show initialOf;
import '../../components/tied_knot.dart' show secondRibbon;
import '../../l10n/app_localizations.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';
import '../auth/sign_in_layout.dart' show SignInLayout;

/// Asks before the link of a room is ended, or [replace]d by a new one. True
/// only when the person chose to go on. [live] is whether it still works, and
/// [waiting] how many requests close with it, or null when nobody knows.
Future<bool> askToEndLink(
  BuildContext context, {
  required bool replace,
  required bool live,
  required int? waiting,
}) {
  final labels = AppLocalizations.of(context);
  final (title, body) = switch ((replace, live)) {
    (false, _) => (labels.linkEndTitle, labels.linkEndBody),
    (true, true) => (labels.linkReplaceTitle, labels.linkReplaceBody),
    (true, false) => (labels.linkNewTitle, labels.linkNewBody),
  };
  final closing = switch (waiting) {
    null => labels.requestsCloseUnknown,
    0 => null,
    final count =>
      live ? labels.requestsCloseToo(count) : labels.requestsClose(count),
  };
  return _ask(
    context,
    title: title,
    body: [body, ?closing].join(' '),
    keep: live ? labels.linkKeep : labels.requestsKeep(waiting ?? 2),
    confirm: replace ? labels.linkCreateNew : labels.linkEndLong,
    place: live,
  );
}

/// Asks before refusing [name] (#17).
Future<bool> askToRefuse(BuildContext context, String name) {
  final labels = AppLocalizations.of(context);
  return _ask(
    context,
    title: labels.requestRefuseTitle(name),
    body: labels.requestRefuseBody(name),
    keep: labels.requestsKeep(1),
    confirm: labels.requestRefuse,
    guest: initialOf(name),
  );
}

/// Asks before removing [name] (#58). [live] is whether a link works, and
/// [waiting] how many requests end too, or null when nobody knows.
Future<bool> askToRemove(
  BuildContext context,
  String name, {
  required bool live,
  required int? waiting,
}) {
  final labels = AppLocalizations.of(context);
  return _ask(
    context,
    title: labels.removeTitle(name),
    body: [
      labels.removeBody(name),
      ...whatEndsToo(labels, live: live, waiting: waiting),
    ].join(' '),
    keep: labels.removeKeep(name),
    confirm: labels.memberRemove,
    place: live,
    member: true,
  );
}

/// Asks before signing out while [waiting] evenings wait on this device to
/// be sent (#50): Tied could not send them any more.
Future<bool> askToSignOut(BuildContext context, int waiting) {
  final labels = AppLocalizations.of(context);
  return _ask(
    context,
    title: labels.signOutTitle,
    body: labels.signOutPendingBody(waiting),
    keep: labels.signOutKeep(waiting),
    confirm: labels.authSignOut,
  );
}

/// What ends with a removal or a handover: a link that works, and the requests
/// that wait; [waiting] is null when nobody knows.
List<String> whatEndsToo(
  AppLocalizations labels, {
  required bool live,
  required int? waiting,
}) => switch ((live, waiting)) {
  (true, null) => [labels.removeEndsLink, labels.requestsCloseUnknown],
  (true, 0) => [labels.removeEndsLink],
  (true, final count?) => [labels.removeEndsLinkAndRequests(count)],
  (false, null) => [labels.requestsCloseUnknown],
  (false, 0) => const [],
  (false, final count?) => [labels.requestsCloseToo(count)],
};

Future<bool> _ask(
  BuildContext context, {
  required String title,
  required String body,
  required String keep,
  required String confirm,
  bool place = false,
  bool member = false,
  String? guest,
}) async {
  final sure = await showTiedSheet<bool>(
    context,
    _ConfirmSheet(
      title: title,
      body: body,
      keep: keep,
      confirm: confirm,
      place: place,
      member: member,
      guest: guest,
    ),
  );
  return sure ?? false;
}

/// A sheet over the whole app, tabs included.
/// [drag] false keeps it open while a [PopScope] holds it: dragging it down
/// would pop it past the scope.
Future<T?> showTiedSheet<T>(
  BuildContext context,
  Widget sheet, {
  bool drag = true,
}) => showModalBottomSheet<T>(
  context: context,
  enableDrag: drag,
  useRootNavigator: true,
  isScrollControlled: true,
  sheetAnimationStyle:
      MediaQuery.disableAnimationsOf(context) ||
          MediaQuery.reduceMotionOf(context)
      ? AnimationStyle.noAnimation
      : null,
  useSafeArea: true,
  clipBehavior: Clip.antiAlias,
  backgroundColor: Theme.of(context).colorScheme.surfaceContainer,
  constraints: const BoxConstraints(maxWidth: 560),
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(TiedRadii.hero)),
  ),
  builder: (_) => sheet,
);

/// A title and buttons, for a sheet that only offers a choice.
class ChoiceSheet extends StatelessWidget {
  const ChoiceSheet({super.key, required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding:
        const EdgeInsets.all(TiedSpacing.xl) +
        EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: TiedSpacing.md,
      children: [
        PageHeading(title: title),
        ...children,
      ],
    ),
  );
}

class _ConfirmSheet extends StatefulWidget {
  const _ConfirmSheet({
    required this.title,
    required this.body,
    required this.keep,
    required this.confirm,
    required this.place,
    required this.member,
    required this.guest,
  });

  final String title;
  final String body;
  final String keep;
  final String confirm;

  /// Whether the open place of a link is drawn.
  final bool place;

  /// Whether the strand of a member is drawn.
  final bool member;

  /// The initial of the person who asks, or null.
  final String? guest;

  @override
  State<_ConfirmSheet> createState() => _ConfirmSheetState();
}

class _ConfirmSheetState extends State<_ConfirmSheet>
    with SingleTickerProviderStateMixin {
  /// What is ended slides away; the ribbon of the members does not move.
  late final _away = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 450),
  );

  @override
  void dispose() {
    _away.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    if (_away.isAnimating) return;
    final still =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.reduceMotionOf(context);
    if (!still) {
      try {
        await _away.forward().orCancel;
      } on TickerCanceled {
        return; // Closed meanwhile.
      }
    }
    // The person may have changed their mind while it slid.
    if (mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = TiedTheme.of(context).palette;
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ExcludeSemantics(
            child: SizedBox(
              height: 132,
              child: CustomPaint(
                painter: _SheetPainter(
                  _away,
                  ground: palette.accent,
                  ribbon: palette.onAccent,
                  strand: secondRibbon(context),
                  place: widget.place,
                  member: widget.member,
                  guest: widget.guest,
                  letter: theme.textTheme.displayLarge!.copyWith(
                    color: palette.onAccent,
                    fontSize: 26,
                    height: 1,
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding:
                const EdgeInsets.all(TiedSpacing.xl) +
                EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: SignInLayout.formWidth,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    PageHeading(title: widget.title),
                    const SizedBox(height: TiedSpacing.md),
                    Text(widget.body, style: theme.textTheme.bodyLarge),
                    const SizedBox(height: TiedSpacing.xl),
                    TiedFocusRing(
                      child: FilledButton(
                        key: const ValueKey('sheet-keep'),
                        autofocus: true,
                        style: bigButtonStyle(theme),
                        onPressed: () => Navigator.of(context).pop(false),
                        child: Text(widget.keep),
                      ),
                    ),
                    const SizedBox(height: TiedSpacing.md),
                    TiedFocusRing(
                      child: OutlinedButton(
                        key: const ValueKey('sheet-confirm'),
                        onPressed: _go,
                        child: Text(widget.confirm),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The ribbon of the room, and under it the strand of a member, the open place
/// of its link or the strand of the person who asks.
class _SheetPainter extends CustomPainter {
  _SheetPainter(
    this.away, {
    required this.ground,
    required this.ribbon,
    required this.strand,
    required this.place,
    required this.member,
    required this.guest,
    required this.letter,
  }) : super(repaint: away);

  final Animation<double> away;
  final Color ground;
  final Color ribbon;
  final Color strand;
  final bool place;
  final bool member;
  final String? guest;
  final TextStyle letter;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..clipRect(Offset.zero & size)
      ..drawRect(Offset.zero & size, Paint()..color = ground);
    // Three ribbons are thinner than two.
    final (width, top, bottom) = member
        ? (28.0, 24.0, 108.0)
        : (40.0, 40.0, 92.0);
    final paint = Paint()
      ..strokeWidth = width
      ..color = ribbon;
    canvas.drawLine(Offset(0, top), Offset(size.width, top), paint);
    final gone = size.width * Curves.easeInCubic.transform(away.value);
    if (member) {
      paint.color = strand;
      canvas.drawLine(Offset(gone, 66), Offset(size.width + gone, 66), paint);
    }
    if (place) {
      paint.color = ribbon.withValues(alpha: 0.3);
      for (var x = gone; x < size.width; x += 38) {
        canvas.drawLine(
          Offset(x, bottom),
          Offset(math.min(x + 26, size.width), bottom),
          paint,
        );
      }
    }
    final guest = this.guest;
    if (guest == null) return;
    final at = Offset(size.width * 0.57 + gone, 98);
    canvas
      ..drawLine(
        at,
        Offset(size.width + gone, 98),
        paint
          ..strokeWidth = 28
          ..color = strand,
      )
      ..drawCircle(at, 24, Paint()..color = strand)
      ..drawCircle(at, 18, Paint()..color = ground);
    final painter = TextPainter(
      text: TextSpan(text: guest, style: letter),
      textDirection: TextDirection.ltr,
    )..layout();
    painter
      ..paint(canvas, at - painter.size.center(Offset.zero))
      ..dispose();
  }

  @override
  bool shouldRepaint(_SheetPainter old) =>
      old.ground != ground ||
      old.ribbon != ribbon ||
      old.strand != strand ||
      old.letter != letter;
}
