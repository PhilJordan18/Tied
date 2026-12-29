import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/screens/placeholder_screen.dart' show PageHeading;
import '../../app/width_class.dart';
import '../../components/big_form.dart' show ButtonStatus;
import '../../components/state_views.dart';
import '../../data/notifications_repository.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';
import '../rooms/room_link.dart' show shortDay;
import 'notifications_provider.dart';

/// What happened to the person in their rooms (#62). Opening it is what marks
/// as read.
class NotificationsScreen extends ConsumerStatefulWidget {
  const NotificationsScreen({
    super.key,
    required this.onRoom,
    required this.onSignIn,
  });

  final ValueChanged<String> onRoom;

  /// For a session that has expired.
  final VoidCallback onSignIn;

  @override
  ConsumerState<NotificationsScreen> createState() =>
      _NotificationsScreenState();
}

class _NotificationsScreenState extends ConsumerState<NotificationsScreen> {
  late final AppLifecycleListener _lifecycle;
  final _head = FocusNode(debugLabel: 'notifications-head');

  /// The page stays alive behind the others: a visit lasts while it is shown.
  bool _shown = false;

  /// Met during this visit, and those that were unread then: these say "New"
  /// until the page is left, whatever the server says meanwhile.
  final _met = <String>{};
  final _fresh = <String>{};

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _mark);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final shown = TickerMode.valuesOf(context).enabled;
    if (shown == _shown) return;
    _shown = shown;
    _met.clear();
    _fresh.clear();
    if (!shown) return;
    _meet(ref.read(notificationsProvider));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _mark();
      // The first reading may be on its way.
      if (!ref.read(notificationsProvider).reading) _read();
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _head.dispose();
    super.dispose();
  }

  Future<void> _read() => ref.read(notificationsProvider.notifier).read();

  void _meet(NotificationsState now) {
    if (!_shown) return;
    for (final row in now.rows ?? const <RoomNotification>[]) {
      if (_met.add(row.id) && !row.read) _fresh.add(row.id);
    }
  }

  /// Marks what the person has before their eyes: the page in front, in an app
  /// in front.
  void _mark() {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (!mounted ||
        !_shown ||
        lifecycle != null && lifecycle != AppLifecycleState.resumed) {
      return;
    }
    final unread = ref.read(notificationsProvider).unread;
    // One that has just come is not on screen yet.
    ref
        .read(notificationsProvider.notifier)
        .markRead(unread.intersection(_met));
  }

  Future<void> _retry() async {
    if (ref.read(notificationsProvider).reading) return;
    await _read();
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Only when it was lost with the button: not from where the person has
      // gone since.
      final now = FocusManager.instance.primaryFocus;
      if (mounted && _shown && (now == null || now is FocusScopeNode)) {
        _head.requestFocus();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(notificationsProvider, (_, now) {
      _meet(now);
      WidgetsBinding.instance.addPostFrameCallback((_) => _mark());
    });
    final labels = AppLocalizations.of(context);
    final state = ref.watch(notificationsProvider);
    final failure = state.failure;
    final signIn =
        failure != null && failureAction(failure) == FailureAction.signIn;
    // After a failed reading the last answer stays, unless the session is over.
    final rows = signIn ? null : state.rows;
    final media = MediaQuery.of(context);
    final wide = WidthClass.of(
      media.size.width,
      textScale: media.textScaler.scale(1),
    ).usesRail;
    final edge = wide ? 2 * TiedSpacing.xl : TiedSpacing.lg;

    return RefreshIndicator(
      onRefresh: _read,
      child: LayoutBuilder(
        builder: (context, constraints) => ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          // The rows start at the edge of the page: their ribbon comes from it.
          padding: EdgeInsets.only(
            top: edge,
            right: math.max(edge, constraints.maxWidth - _widest),
            bottom: edge,
          ),
          children: [
            Padding(
              padding: EdgeInsets.only(left: edge, bottom: TiedSpacing.lg),
              child: TiedFocusRing(
                child: Focus(
                  focusNode: _head,
                  // A stop only when nothing below is one: without it a long
                  // list could not be scrolled with the keyboard.
                  skipTraversal:
                      rows == null ||
                      rows.isEmpty ||
                      rows.any((row) => _roomOf(row) != null),
                  // One word: smaller rather than cut in two.
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerStart,
                    child: PageHeading(title: labels.notificationsTitle),
                  ),
                ),
              ),
            ),
            if (rows != null && rows.isNotEmpty)
              Column(
                children: [
                  for (final row in rows)
                    _Row(
                      key: ValueKey('notification-${row.id}'),
                      row: row,
                      fresh: _fresh.contains(row.id),
                      onRoom: widget.onRoom,
                    ),
                ],
              )
            else
              Padding(
                padding: EdgeInsets.only(left: edge),
                child: rows != null
                    ? _Card(title: labels.notificationsNone)
                    : failure == null
                    ? const LoadingSkeleton.rows()
                    : _Card(
                        title: labels.notificationsUnavailable,
                        busy: state.reading,
                        action: TiedFocusRing(
                          child: FilledButton(
                            key: const ValueKey('notifications-action'),
                            onPressed: signIn ? widget.onSignIn : _retry,
                            child: state.reading && !signIn
                                ? ButtonStatus(labels.loadingLabel)
                                : Text(
                                    signIn
                                        ? labels.errorSignInAgain
                                        : labels.loadErrorRetry,
                                  ),
                          ),
                        ),
                      ),
              ),
          ],
        ),
      ),
    );
  }

  /// From the edge of the page to the end of the rows.
  static const double _widest = 688;
}

/// The room a row opens: not one the person is no longer in.
String? _roomOf(RoomNotification row) =>
    row.kind == NotificationKind.becameCreator ? row.roomId : null;

/// What the page says without a list.
class _Card extends StatelessWidget {
  const _Card({required this.title, this.busy = false, this.action});

  final String title;

  /// The title leaves while it is tried again, so that a second failure is
  /// read out too.
  final bool busy;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: TiedSpacing.lg,
          vertical: TiedSpacing.xl,
        ),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainer,
          borderRadius: BorderRadius.circular(TiedRadii.card),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: TiedSpacing.lg,
          children: [
            ExcludeSemantics(
              excluding: busy,
              child: Semantics(
                container: true,
                liveRegion: true,
                child: Text(
                  title.toUpperCase(),
                  semanticsLabel: title,
                  style: theme.textTheme.titleLarge,
                ),
              ),
            ),
            ?action,
          ],
        ),
      ),
    );
  }
}

/// One notification, read as one sentence. Only the one that has somewhere to
/// lead is a button.
class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.row,
    required this.fresh,
    required this.onRoom,
  });

  final RoomNotification row;
  final bool fresh;
  final ValueChanged<String> onRoom;

  /// Where the words start, after the ribbon.
  static const double _words = 78;

  static String _day(BuildContext context, DateTime at) {
    final labels = AppLocalizations.of(context);
    final now = DateTime.now();
    final day = at.toLocal();
    return DateUtils.isSameDay(day, now)
        ? labels.historyToday
        : DateUtils.isSameDay(day, DateTime(now.year, now.month, now.day - 1))
        ? labels.notificationsYesterday
        : shortDay(context, at);
  }

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final tied = TiedTheme.of(context);
    final palette = tied.palette;
    final leads = row.kind == NotificationKind.becameCreator;
    final room = _roomOf(row);
    final sentence = leads ? labels.notificationsLead : labels.notificationsOut;
    final day = _day(context, row.at);
    final ink = fresh ? palette.onSurface : palette.onSurfaceMuted;

    final content = CustomPaint(
      painter: _Strand(
        color: fresh ? palette.accent : palette.onSurfaceMuted,
        cut: !leads,
      ),
      child: Container(
        constraints: const BoxConstraints(minHeight: 76),
        padding: const EdgeInsets.fromLTRB(
          _words,
          TiedSpacing.md,
          TiedSpacing.lg,
          TiedSpacing.md,
        ),
        child: Row(
          spacing: TiedSpacing.md,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: TiedSpacing.sm,
                    runSpacing: TiedSpacing.xs,
                    children: [
                      Text(day, style: theme.textTheme.bodySmall),
                      if (fresh)
                        DecoratedBox(
                          decoration: ShapeDecoration(
                            color: palette.accent,
                            shape: const StadiumBorder(),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: TiedSpacing.sm,
                              vertical: 1,
                            ),
                            child: Text(
                              labels.notificationsNew,
                              style: tied.tag,
                            ),
                          ),
                        ),
                    ],
                  ),
                  Text(
                    row.roomName.toUpperCase(),
                    style: theme.textTheme.titleLarge?.copyWith(color: ink),
                  ),
                  Text(
                    sentence,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: ink,
                      fontSize: TiedTypeScale.rowTitle,
                    ),
                  ),
                ],
              ),
            ),
            if (room != null) Icon(Icons.chevron_right, color: ink),
          ],
        ),
      ),
    );
    final said = Semantics(
      button: room != null,
      label: [
        if (fresh) labels.notificationsNew,
        row.roomName,
        sentence,
        day,
      ].join(', '),
      child: ExcludeSemantics(child: content),
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TiedFocusRing(
        radius: TiedRadii.card,
        // It touches the edge of the window.
        inside: true,
        child: MergeSemantics(
          child: Material(
            color: fresh ? palette.surface : TiedColors.none,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              side: fresh
                  ? BorderSide.none
                  : BorderSide(color: palette.surface),
              borderRadius: const BorderRadius.horizontal(
                right: Radius.circular(TiedRadii.card),
              ),
            ),
            child: room == null
                ? said
                : InkWell(onTap: () => onRoom(room), child: said),
          ),
        ),
      ),
    );
  }
}

/// The ribbon of the row: it ends in a ring for the one who runs the room now,
/// and is cut for the one who is out of it. Decoration only.
class _Strand extends CustomPainter {
  const _Strand({required this.color, required this.cut});

  final Color color;
  final bool cut;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    final fill = Paint()..color = color;
    canvas.drawRect(Rect.fromLTRB(0, y - 8, cut ? 26 : 28, y + 8), fill);
    if (cut) {
      canvas.drawRect(Rect.fromLTRB(42, y + 6, 60, y + 22), fill);
    } else {
      canvas.drawCircle(
        Offset(42, y),
        13,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 7,
      );
    }
  }

  @override
  bool shouldRepaint(_Strand old) => color != old.color || cut != old.cut;
}
