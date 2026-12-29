import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/screens/placeholder_screen.dart' show PageHeading;
import '../../components/big_form.dart';
import '../../components/dashed_border.dart';
import '../../components/member_avatars.dart';
import '../../components/tied_knot.dart' show secondRibbon;
import '../../data/rooms_repository.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/episode_format.dart';
import '../../l10n/failure_text.dart';
import '../../theme/tied_choice_group.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';
import '../auth/sign_in_layout.dart' show SignInLayout;
import '../sessions/pending_session_store.dart';
import '../sessions/pending_session_widgets.dart' show pendingLine;
import '../sessions/pending_sessions.dart';
import 'confirm_sheet.dart';

/// Asks before someone who does not run the room leaves it (#59).
Future<bool> askToLeave(BuildContext context, String room) =>
    _askToLeave(context, room, null, const []);

/// The same for the person who runs it: [heir] takes it over (#63), or it closes
/// for good when they are alone and [heir] is null (#64). Its link ends with the
/// requests that wait.
Future<bool> askToHandOver(
  BuildContext context,
  String room,
  Member? heir, {
  required bool live,
  required int? waiting,
}) => _askToLeave(
  context,
  room,
  heir,
  whatEndsToo(AppLocalizations.of(context), live: live, waiting: waiting),
  closes: heir == null,
);

Future<bool> _askToLeave(
  BuildContext context,
  String room,
  Member? heir,
  List<String> ends, {
  bool closes = false,
}) async {
  final labels = AppLocalizations.of(context);
  final sure = await showTiedSheet<bool>(
    context,
    Builder(
      builder: (context) => _LeaveSheet(
        title: labels.leaveTitle(room),
        heir: heir,
        leaves: true,
        closes: closes,
        children: [
          Text(
            [
              if (closes)
                labels.closeBody
              else if (heir == null)
                labels.leaveBody
              else
                labels.takeOverBody(heir.displayName),
              ...ends,
            ].join(' '),
            style: Theme.of(context).textTheme.bodyLarge,
          ),
          const SizedBox(height: TiedSpacing.sm),
          _button(context, _Kind.main, labels.leaveStay, false),
          _button(
            context,
            _Kind.other,
            closes ? labels.closeConfirm : labels.leaveConfirm,
            true,
          ),
        ],
      ),
    ),
  );
  return sure ?? false;
}

/// Before anyone leaves an archive (#61), the person who ran the room included.
/// [lost] is the evening of this device that it refused: it goes with them.
Future<bool> askToLeaveArchive(
  BuildContext context,
  String room,
  PendingSession? lost,
  List<Member> members,
) async {
  final labels = AppLocalizations.of(context);
  final sure = await showTiedSheet<bool>(
    context,
    Builder(
      builder: (context) {
        final theme = Theme.of(context);
        return _LeaveSheet(
          title: labels.leaveTitle(room),
          leaves: true,
          archived: true,
          children: [
            if (lost != null)
              DashedBorder(
                color: theme.colorScheme.onSurfaceVariant,
                radius: TiedRadii.card,
                child: Padding(
                  padding: const EdgeInsets.all(TiedSpacing.lg),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: TiedSpacing.sm,
                    children: [
                      Text(
                        labels.sessionLost,
                        style: theme.textTheme.titleMedium,
                      ),
                      Text(
                        pendingLine(labels, lost, members),
                        semanticsLabel: pendingLine(
                          labels,
                          lost,
                          members,
                          spoken: true,
                        ),
                        style: theme.textTheme.bodyLarge,
                      ),
                    ],
                  ),
                ),
              ),
            Text(labels.leaveArchiveBody, style: theme.textTheme.bodyLarge),
            Text(labels.archiveFinal, style: theme.textTheme.titleMedium),
            _button(context, _Kind.main, labels.leaveStay, false),
            _button(context, _Kind.other, labels.leaveConfirm, true),
          ],
        );
      },
    ),
  );
  return sure ?? false;
}

/// What a person agrees to before a room is archived (#60).
enum ArchiveQuestion {
  /// Someone else has to accept.
  ask,

  /// They accept: it is archived at once.
  accept,

  /// Nobody else is there: it is archived at once.
  alone,
}

/// What a person had to catch up on a title of the room.
typedef ArchiveGap = ({String title, Set<int> episodes});

/// Before a room is archived, which nobody undoes. [gaps] leave "À rattraper".
Future<bool> askToArchive(
  BuildContext context,
  String room,
  ArchiveQuestion question,
  List<ArchiveGap> gaps,
) async {
  final labels = AppLocalizations.of(context);
  final sure = await showTiedSheet<bool>(
    context,
    Builder(
      builder: (context) {
        final theme = Theme.of(context);
        final body = theme.textTheme.bodyLarge;
        return _LeaveSheet(
          title: labels.archiveTitle(room),
          archived: true,
          asks: question == ArchiveQuestion.ask,
          children: [
            if (question == ArchiveQuestion.ask)
              Text(labels.archiveNeedsOther, style: body),
            if (question == ArchiveQuestion.alone)
              Text(labels.archiveAtOnce, style: body),
            Text(labels.archiveReadOnly, style: body),
            if (gaps case [final gap])
              Text(
                labels.archiveGap(
                  gap.episodes.length,
                  labels.episodeNumbersKept(gap.episodes),
                ),
                semanticsLabel: labels.archiveGap(
                  gap.episodes.length,
                  labels.episodeNumbersSpoken(gap.episodes),
                ),
                style: body,
              )
            else if (gaps.isNotEmpty)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: TiedSpacing.xs,
                children: [
                  Text(labels.archiveGaps, style: body),
                  for (final gap in gaps)
                    Text.rich(
                      TextSpan(
                        text: gap.title,
                        style: theme.textTheme.titleMedium,
                        children: [
                          TextSpan(
                            text:
                                ' ${labels.archiveGapEpisodes(gap.episodes.length, labels.episodeNumbersKept(gap.episodes))}',
                            style: body?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                      semanticsLabel:
                          '${gap.title}, ${labels.archiveGapEpisodes(gap.episodes.length, labels.episodeNumbersSpoken(gap.episodes))}',
                    ),
                ],
              ),
            Text(labels.archiveFinal, style: theme.textTheme.titleMedium),
            _button(context, _Kind.main, labels.archiveNotNow, false),
            _button(
              context,
              _Kind.other,
              question == ArchiveQuestion.ask
                  ? labels.archiveAsk
                  : labels.archiveConfirm,
              true,
            ),
          ],
        );
      },
    ),
  );
  return sure ?? false;
}

/// Who takes the room over: the first of [others] that can is ticked, and
/// nothing is sent from here. Null: the person stays.
Future<Member?> askWhoTakesOver(
  BuildContext context,
  List<Member> others,
  Set<String> cannot,
) => showTiedSheet<Member>(context, _HeirSheet(others, cannot));

/// The server refused every one of [others]: they have to be removed first.
Future<void> sayNobodyTakesOver(BuildContext context, List<Member> others) {
  final labels = AppLocalizations.of(context);
  return showTiedSheet<void>(
    context,
    Builder(
      builder: (context) => _LeaveSheet(
        title: labels.takeOverNobodyTitle,
        children: [
          Text(
            labels.takeOverNobodyBody(others.length, others.first.displayName),
            style: Theme.of(context).textTheme.bodyLarge,
          ),
          const SizedBox(height: TiedSpacing.sm),
          _button(context, _Kind.main, labels.takeOverShowMembers, null),
        ],
      ),
    ),
  );
}

/// What was chosen for an evening that is only on this device (#50).
enum UnsentChoice {
  /// It is saved now: nothing holds the person back.
  sent,

  /// It goes, once the server has confirmed that they left.
  drop,

  /// The room refused it, and its page says why.
  refused,
}

/// Before anything else: [pending] cannot be sent once they have left, or once
/// the room is archived when they are [archiving] it (#60). Null: they stop
/// there.
Future<UnsentChoice?> askAboutUnsent(
  BuildContext context,
  PendingSession pending,
  List<Member> members, {
  bool archiving = false,
}) => showTiedSheet<UnsentChoice>(
  context,
  _UnsentSheet(pending, members, archiving),
);

enum _Kind { main, other, plain }

/// Closes the sheet with [answer], or does [onPressed].
Widget _button(
  BuildContext context,
  _Kind kind,
  String label,
  Object? answer, {
  VoidCallback? onPressed,
  bool working = false,
  bool enabled = true,
  FocusNode? focusNode,
}) {
  void close() => Navigator.of(context).pop(answer);
  final press = enabled && !working ? onPressed ?? close : null;
  final child = working
      ? ButtonStatus(label)
      : Text(label, textAlign: TextAlign.center);
  return TiedFocusRing(
    child: switch (kind) {
      _Kind.main => FilledButton(
        key: const ValueKey('leave-main'),
        autofocus: true,
        focusNode: focusNode,
        style: bigButtonStyle(Theme.of(context), working: working),
        onPressed: press,
        child: child,
      ),
      _Kind.other => OutlinedButton(
        key: const ValueKey('leave-other'),
        onPressed: press,
        child: child,
      ),
      _Kind.plain => TextButton(
        key: const ValueKey('leave-stay'),
        onPressed: press,
        child: child,
      ),
    },
  );
}

class _HeirSheet extends StatefulWidget {
  const _HeirSheet(this.others, this.cannot);

  final List<Member> others;

  /// The admissions the server refused.
  final Set<String> cannot;

  @override
  State<_HeirSheet> createState() => _HeirSheetState();
}

class _HeirSheetState extends State<_HeirSheet> {
  bool _can(Member member) => !widget.cannot.contains(member.membershipId);

  late Member _heir = widget.others.firstWhere(_can);

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return _LeaveSheet(
      title: labels.takeOverTitle,
      heir: _heir,
      leaves: true,
      children: [
        // Elsewhere the rows have the colour of this sheet.
        Theme(
          data: theme.copyWith(
            colorScheme: scheme.copyWith(surfaceContainer: scheme.surface),
          ),
          child: TiedChoiceGroup<Member>(
            // Before the button, and heard first: the next person is ticked after a refusal.
            autofocus: true,
            label: labels.takeOverTitle,
            values: widget.others,
            selected: _heir,
            onSelected: (member) => setState(() => _heir = member),
            positionLabel: labels.countOfTotal,
            choiceOf: (member) {
              final note = _can(member)
                  ? labels.memberSince(
                      MaterialLocalizations.of(context)
                          .formatMonthYear(member.since.toLocal()),
                    )
                  : labels.takeOverCannot;
              return TiedChoice(
                key: ValueKey('heir-${member.id}'),
                name: member.displayName,
                description: note,
                leading: MemberAvatar(
                  initial: initialOf(member.displayName),
                  size: 34,
                ),
                semanticsLabel: '${member.displayName}, $note',
                enabled: _can(member),
              );
            },
          ),
        ),
        const SizedBox(height: TiedSpacing.sm),
        _button(
          context,
          _Kind.main,
          labels.takeOverNext,
          null,
          onPressed: () => Navigator.of(context).pop(_heir),
        ),
        _button(context, _Kind.plain, labels.leaveStay, null),
      ],
    );
  }
}

class _UnsentSheet extends ConsumerStatefulWidget {
  const _UnsentSheet(this.pending, this.members, this.archiving);

  final PendingSession pending;
  final List<Member> members;
  final bool archiving;

  @override
  ConsumerState<_UnsentSheet> createState() => _UnsentSheetState();
}

class _UnsentSheetState extends ConsumerState<_UnsentSheet> {
  /// Sent from here, and it did not arrive.
  bool _failed = false;

  late final _send = pendingSendProvider(widget.pending.roomId);
  final _focus = FocusNode(debugLabel: 'leave-send');

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  Future<void> _press() async {
    setState(() => _failed = false);
    await ref.read(_send.notifier).send();
    // Closed meanwhile, it is still there while it moves away.
    if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
    switch (ref.read(_send)) {
      case PendingSendState.saved:
        Navigator.of(context).pop(UnsentChoice.sent);
      case PendingSendState.roomMoved || PendingSendState.refused:
        Navigator.of(context).pop(UnsentChoice.refused);
      case PendingSendState.noNetwork || PendingSendState.failed:
        setState(() => _failed = true);
        // Disabled while it was sent, the button lost the focus.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _focus.requestFocus();
        });
      case PendingSendState.idle || PendingSendState.sending:
    }
  }

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final state = ref.watch(_send);
    final sending = state == PendingSendState.sending;
    final pending = widget.pending;
    final failure = ref.read(_send.notifier).failure;
    return _LeaveSheet(
      title: labels.leaveUnsentTitle,
      dashed: true,
      children: [
        Text(
          pendingLine(labels, pending, widget.members),
          semanticsLabel: pendingLine(
            labels,
            pending,
            widget.members,
            spoken: true,
          ),
          style: theme.textTheme.titleMedium,
        ),
        Text(
          widget.archiving ? labels.archiveUnsentBody : labels.leaveUnsentBody,
          style: theme.textTheme.bodyLarge,
        ),
        if (_failed)
          Semantics(
            liveRegion: true,
            child: Text(
              state == PendingSendState.failed && failure != null
                  ? failureText(labels, failure)
                  : labels.pendingNoNetwork,
              key: const ValueKey('leave-unsent-failed'),
              style: theme.textTheme.titleSmall,
            ),
          ),
        const SizedBox(height: TiedSpacing.sm),
        _button(
          context,
          _Kind.main,
          sending ? labels.playlistSending : labels.pendingSend,
          null,
          onPressed: _press,
          focusNode: _focus,
          working: sending,
        ),
        _button(
          context,
          _Kind.other,
          widget.archiving ? labels.archiveUnsentDrop : labels.leaveUnsentDrop,
          UnsentChoice.drop,
          enabled: !sending,
        ),
        _button(
          context,
          _Kind.plain,
          widget.archiving ? labels.archiveNotNow : labels.leaveStay,
          null,
        ),
      ],
    );
  }
}

/// The ribbon of the room and the strand of the person, over [children].
class _LeaveSheet extends StatelessWidget {
  const _LeaveSheet({
    required this.title,
    required this.children,
    this.heir,
    this.leaves = false,
    this.closes = false,
    this.archived = false,
    this.asks = false,
    this.dashed = false,
  });

  final String title;
  final List<Widget> children;

  /// Who holds the end of the room's ribbon. Null: it goes on.
  final Member? heir;

  /// Whether the strand of the person stops.
  final bool leaves;

  /// Whether the ribbon of the room stops with it.
  final bool closes;

  /// Whether a bar holds the ribbon of the room.
  final bool archived;

  /// Whether that bar is not whole: an agreement is missing.
  final bool asks;

  /// Whether it is only traced: something has not arrived yet.
  final bool dashed;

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
              height: 112,
              child: CustomPaint(
                painter: _LeavePainter(
                  ground: palette.accent,
                  ribbon: palette.onAccent,
                  strand: secondRibbon(context),
                  heir: heir == null ? null : initialOf(heir!.displayName),
                  leaves: leaves,
                  closes: closes,
                  archived: archived,
                  asks: asks,
                  dashed: dashed,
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
                  spacing: TiedSpacing.md,
                  children: [
                    PageHeading(title: title),
                    ...children,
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

class _LeavePainter extends CustomPainter {
  const _LeavePainter({
    required this.ground,
    required this.ribbon,
    required this.strand,
    required this.heir,
    required this.leaves,
    required this.closes,
    required this.archived,
    required this.asks,
    required this.dashed,
    required this.letter,
  });

  final Color ground;
  final Color ribbon;
  final Color strand;
  final String? heir;
  final bool leaves;
  final bool closes;
  final bool archived;
  final bool asks;
  final bool dashed;
  final TextStyle letter;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..clipRect(Offset.zero & size)
      ..drawRect(Offset.zero & size, Paint()..color = ground);
    final paint = Paint()
      ..strokeWidth = 28
      ..color = ribbon;
    final end = Offset(math.min(300, size.width - 50), 34);
    canvas.drawLine(
      const Offset(0, 34),
      closes
          ? const Offset(150, 34)
          : archived
          ? const Offset(262, 34)
          : heir == null
          ? Offset(size.width, 34)
          : end,
      paint,
    );
    if (archived) {
      // Whole, or in four pieces.
      for (var y = 12.0; y < 104; y += asks ? 26 : 92) {
        canvas.drawRect(Rect.fromLTWH(274, y, 18, asks ? 14 : 92), paint);
      }
    }
    final mine = leaves
        ? 150.0
        : archived
        ? 262.0
        : size.width;
    paint.color = strand;
    if (dashed) {
      for (var x = 0.0; x < mine; x += 38) {
        canvas.drawLine(Offset(x, 82), Offset(x + 26, 82), paint);
      }
    } else {
      canvas.drawLine(const Offset(0, 82), Offset(mine, 82), paint);
    }
    final heirLetter = heir;
    if (heirLetter == null) return;
    canvas
      ..drawCircle(end, 25.5, Paint()..color = ribbon)
      ..drawCircle(end, 18.5, Paint()..color = ground);
    final painter = TextPainter(
      text: TextSpan(text: heirLetter, style: letter),
      textDirection: TextDirection.ltr,
    )..layout();
    painter
      ..paint(canvas, end - painter.size.center(Offset.zero))
      ..dispose();
  }

  @override
  bool shouldRepaint(_LeavePainter old) =>
      old.ground != ground ||
      old.ribbon != ribbon ||
      old.strand != strand ||
      old.heir != heir ||
      old.leaves != leaves ||
      old.closes != closes ||
      old.archived != archived ||
      old.asks != asks ||
      old.dashed != dashed ||
      old.letter != letter;
}
