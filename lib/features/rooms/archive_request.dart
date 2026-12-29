import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../components/big_form.dart' show ButtonStatus;
import '../../components/state_views.dart';
import '../../components/tied_knot.dart' show secondRibbon;
import '../../data/archive_repository.dart';
import '../../data/data_errors.dart';
import '../../data/repository_providers.dart';
import '../../data/request_key.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/failure_text.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';
import '../sessions/pending_sessions.dart';
import '../solo/catch_up_provider.dart';
import 'leave_sheets.dart';
import 'room_link.dart' show onTop;
import 'room_provider.dart';

/// What a person can send about archiving a room (#60).
enum _Act { ask, cancel, accept, refuse, alone }

typedef _Problem = ({
  String title,
  String? message,

  /// Nobody knows whether it counted: only the same thing can be sent again.
  bool doubt,
  bool signIn,
  VoidCallback? again,
});

/// Asking to archive a room, answering, and archiving it when alone. The server
/// decides, and nothing is said before the room has been read again.
mixin ArchiveActions<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  String get roomId;

  /// Where the request is shown.
  void archiveAsked();

  /// Whether the page is doing something else.
  bool get archiveBlocked => false;

  final _button = FocusNode(debugLabel: 'archive');
  final _notice = FocusNode(debugLabel: 'archive-problem');

  /// On its way, a question open included.
  _Act? _act;

  /// Whether the button of [_act] says that it works.
  bool _busy = false;

  /// Whether it is being sent, and not only read.
  bool _sends = false;
  _Problem? _problem;
  bool _shown = true;

  /// The evening the person chose to lose, by its key.
  String? _dropped;

  bool get archiving => _act != null;

  /// Whether what went wrong has a way to try again.
  bool get archiveRetries => _problem?.again != null;

  /// The request, kept on screen when reading it again fails for a reason that
  /// trying again can solve. Any other failure: as if there were none.
  ArchiveRequest? _latest() {
    final state = ref.watch(archiveRequestProvider(roomId));
    return state.hasError && failureAction(state.error!) != FailureAction.retry
        ? null
        : state.value;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _shown = TickerMode.valuesOf(context).enabled;
  }

  @override
  void dispose() {
    _button.dispose();
    _notice.dispose();
    super.dispose();
  }

  AppLocalizations get _labels => AppLocalizations.of(context);

  Future<void> _work(_Act act, Future<void> Function() run) async {
    if (archiving || archiveBlocked) return;
    setState(() {
      _act = act;
      _busy = true;
      _problem = null;
    });
    try {
      await run();
    } finally {
      if (mounted) {
        setState(() {
          _act = null;
          _busy = false;
          _sends = false;
        });
      }
    }
  }

  /// For the person who runs the room.
  Future<void> _begin() => _work(_Act.ask, () async {
    final alone = ref.read(roomProvider(roomId)).value?.members.length == 1;
    final first = alone ? _Act.alone : _Act.ask;
    if (!await _settle(first)) return;
    while (true) {
      final now = await _readOr(first, _begin);
      final view = now?.view;
      if (view == null || view.room.archived || !_shown) return;
      if (now!.request?.state == ArchiveState.waiting) return archiveAsked();
      // Someone else runs it since: the page has no button any more.
      if (!view.creator) return;
      final act = view.members.length == 1 ? _Act.alone : _Act.ask;
      final gaps = act == _Act.alone ? await _gapsOr(act, _begin) : const [];
      if (gaps == null || !mounted || !_shown) return;
      setState(() => _busy = false);
      final sure = await askToArchive(
        context,
        view.room.name,
        act == _Act.alone ? ArchiveQuestion.alone : ArchiveQuestion.ask,
        [...gaps],
      );
      if (!mounted) return;
      if (!sure) return _focusOn(_button);
      setState(() {
        _act = act;
        _busy = true;
      });
      final asked = await _settleAgain(act);
      if (asked == null) return;
      if (asked) continue;
      final me = view.members.firstWhere((one) => one.id == view.viewer);
      final key = newRequestKey();
      final before = now.request?.id;
      if (await _send(
        act,
        (archives) => act == _Act.alone
            ? archives.archiveAlone(roomId, me.membershipId)
            : archives.ask(roomId, me.membershipId, requestKey: key),
        (now) =>
            now.view!.room.archived ||
            act == _Act.ask &&
                now.request != null &&
                (now.request!.id != before ||
                    now.request!.state == ArchiveState.waiting),
      )) {
        return;
      }
    }
  });

  Future<void> _cancel(ArchiveRequest request) => _work(
    _Act.cancel,
    () => _send(
      _Act.cancel,
      (archives) => archives.cancel(request.id),
      (now) =>
          now.request?.id != request.id ||
          now.request?.state == ArchiveState.cancelled,
    ),
  );

  Future<void> _refuse(ArchiveRequest request) => _work(
    _Act.refuse,
    () => _send(
      _Act.refuse,
      (archives) => archives.answer(request.id, accept: false),
      (now) =>
          now.request?.id != request.id ||
          now.request?.state == ArchiveState.refused,
    ),
  );

  Future<void> _accept(ArchiveRequest request) => _work(_Act.accept, () async {
    void again() => _accept(request);
    if (!await _settle(_Act.accept)) return;
    while (true) {
      final now = await _readOr(_Act.accept, again);
      final view = now?.view;
      if (view == null || view.room.archived || !_shown) return;
      if (now!.request?.id != request.id ||
          now.request?.state != ArchiveState.waiting) {
        return _fail(_over);
      }
      final gaps = await _gapsOr(_Act.accept, again);
      if (gaps == null || !mounted || !_shown) return;
      setState(() => _busy = false);
      final sure = await askToArchive(
        context,
        view.room.name,
        ArchiveQuestion.accept,
        gaps,
      );
      if (!mounted) return;
      if (!sure) return _focusOn(_button);
      setState(() => _busy = true);
      final asked = await _settleAgain(_Act.accept);
      if (asked == null) return;
      if (asked) continue;
      await _send(
        _Act.accept,
        (archives) => archives.answer(request.id, accept: true),
        (now) => now.view!.room.archived,
      );
      return;
    }
  });

  /// Whether an evening kept on this device holds nothing back (#50). The
  /// server is asked first whether it had arrived.
  Future<bool> _settle(_Act act) async {
    final pending = ref.read(pendingSessionsProvider)[roomId];
    if (pending == null || pending.key == _dropped) return true;
    final waiting = ref.read(pendingSessionsProvider.notifier);
    String? saved;
    try {
      saved = await ref
          .read(sessionsRepositoryProvider)
          .confirmation(roomId: roomId, key: pending.key);
    } on DataFailure catch (failure) {
      if (!isSessionDeleted(failure)) {
        if (mounted) _notSent(act, failure, _againOf(act));
        return false;
      }
      saved = '';
    }
    if (saved != null) {
      await waiting.forget(roomId, key: pending.key);
      return mounted;
    }
    if (!mounted || !_shown) return false;
    setState(() => _busy = false);
    final choice = await askAboutUnsent(
      context,
      pending,
      ref.read(roomProvider(roomId)).value?.members ?? const [],
      archiving: true,
    );
    if (!mounted) return false;
    switch (choice) {
      case UnsentChoice.sent:
      case UnsentChoice.drop:
        if (choice == UnsentChoice.drop) _dropped = pending.key;
        setState(() => _busy = true);
        return true;
      case UnsentChoice.refused:
        // The page of the room says why.
        archiveAsked();
      case null:
        _focusOn(_button);
    }
    return false;
  }

  /// Looks again once the last button is pressed: an evening may have been kept
  /// since. True when it was asked about, so the question comes back; null when
  /// the person stops there.
  Future<bool?> _settleAgain(_Act act) async {
    final pending = ref.read(pendingSessionsProvider)[roomId];
    if (pending == null || pending.key == _dropped) return false;
    return await _settle(act) ? true : null;
  }

  VoidCallback? _againOf(_Act act) {
    if (act != _Act.accept) return _begin;
    final request = ref.read(archiveRequestProvider(roomId)).value;
    return request == null ? null : () => _accept(request);
  }

  Future<({RoomView? view, ArchiveRequest? request})> _now() async {
    final request = ref.read(archiveRequestProvider(roomId).future)..ignore();
    final view = await ref.read(roomProvider(roomId).future);
    // Closed to them: the page says it.
    return (view: view, request: view == null ? null : await request);
  }

  Future<({RoomView? view, ArchiveRequest? request})?> _readOr(
    _Act act,
    VoidCallback again,
  ) async {
    ref
      ..invalidate(roomProvider(roomId))
      ..invalidate(archiveRequestProvider(roomId));
    try {
      final now = await _now();
      return mounted ? now : null;
    } on Object catch (error) {
      if (mounted) _notSent(act, error, again);
      return null;
    }
  }

  /// What leaves "À rattraper" with this room. Null: it could not be read, and
  /// no question may hide it.
  Future<List<ArchiveGap>?> _gapsOr(_Act act, VoidCallback again) async {
    final language = Localizations.localeOf(context).languageCode;
    final unknown = _labels.titleUnknown;
    final works = ref.read(workRepositoryProvider);
    try {
      ref.invalidate(catchUpsProvider);
      final gaps = [
        for (final gap in await ref.read(catchUpsProvider.future))
          if (gap.roomId == roomId && gap.episodes.isNotEmpty) gap,
      ];
      final titles = gaps.length < 2
          ? null
          : await works.titles({for (final gap in gaps) gap.titleId});
      return [
        for (final gap in gaps)
          (
            title: titles?[gap.titleId]?.shown(language) ?? unknown,
            episodes: gap.episodes,
          ),
      ];
    } on Object catch (error) {
      if (mounted) _notSent(act, error, again);
      return null;
    }
  }

  /// Sends [act], then reads the room and its request again: [done] tells
  /// whether it counted. False only when the question has changed since.
  Future<bool> _send(
    _Act act,
    Future<void> Function(ArchiveRepository archives) send,
    bool Function(({RoomView? view, ArchiveRequest? request}) now) done,
  ) async {
    final readAgain = ref.read(readRoomAgainProvider);
    final waiting = ref.read(pendingSessionsProvider.notifier);
    final dropped = _dropped;
    Future<void> again() async {
      var same = true;
      await _work(act, () async => same = await _send(act, send, done));
      if (!same && mounted) await _begin();
    }

    setState(() => _busy = _sends = true);
    Object? failure;
    try {
      await send(ref.read(archiveRepositoryProvider));
    } on Object catch (error) {
      failure = error;
    }
    readAgain(roomId);
    if (!mounted) return true;
    final ({RoomView? view, ArchiveRequest? request}) now;
    try {
      now = await _now();
    } on Object catch (error) {
      if (!mounted) return true;
      if (failureAction(error) == FailureAction.signIn) {
        _notSent(act, error, again);
      } else {
        _fail((
          title: switch (act) {
            _Act.ask => _labels.archiveAskUnknown,
            _Act.cancel => _labels.archiveCancelUnknown,
            _Act.accept || _Act.refuse => _labels.archiveAnswerUnknown,
            _Act.alone => _labels.archiveUnknown,
          },
          message: null,
          doubt: true,
          signIn: false,
          again: again,
        ));
      }
      return true;
    }
    if (now.view == null) return true;
    if (now.view!.room.archived && dropped != null) {
      // What they chose, now that nothing can be sent any more.
      waiting.forget(roomId, key: dropped).ignore();
    }
    if (!mounted) return true;
    if (done(now)) {
      switch (act) {
        case _Act.ask when !now.view!.room.archived:
          _say(_labels.archiveAsked);
          if (_shown && onTop(context)) archiveAsked();
        case _Act.cancel || _Act.refuse:
          _say(
            act == _Act.cancel
                ? _labels.archiveCancelled
                : _labels.archiveRefused,
          );
          archiveGone();
        // The archive takes the place of the page, and says so.
        case _:
      }
      return true;
    }
    if (now.view!.room.archived) return true;
    if (failure case ArchiveRefused(:final refusal)) {
      switch (refusal) {
        case ArchiveRefusal.membersRemain:
          return false;
        case ArchiveRefusal.nobodyToAnswer:
          _fail(_closed(_labels.archiveNobody));
          return true;
        case ArchiveRefusal.notNow:
          _fail(_closed(_labels.archiveBlocked));
          return true;
        case ArchiveRefusal.alreadyAsked ||
            ArchiveRefusal.requestOver ||
            ArchiveRefusal.archived:
      }
    }
    final answers = act != _Act.ask && act != _Act.alone;
    if (answers && now.request?.state != ArchiveState.waiting) {
      _fail(_over);
    } else {
      _notSent(
        act,
        failure ?? const DataFailure(FailureKind.unexpected),
        again,
      );
    }
    return true;
  }

  /// The request is over, and the card with it.
  void archiveGone() {}

  _Problem _closed(String title, [String? message]) => (
    title: title,
    message: message,
    doubt: false,
    signIn: false,
    again: null,
  );

  _Problem get _over => _closed(_labels.archiveOver, _labels.archiveGoesOn);

  void _notSent(_Act act, Object error, VoidCallback? again) {
    final action = failureAction(error);
    _fail((
      title: switch (act) {
        _Act.ask => _labels.archiveAskFailed,
        _Act.cancel => _labels.archiveCancelFailed,
        _Act.accept || _Act.refuse => _labels.archiveAnswerFailed,
        _Act.alone => _labels.archiveFailed,
      },
      message: failureText(_labels, error),
      doubt: false,
      signIn: action == FailureAction.signIn,
      again: action == FailureAction.retry ? again : null,
    ));
  }

  void _fail(_Problem problem) {
    setState(() => _problem = problem);
    _focusOn(_notice);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final card = _notice.context;
      if (mounted && card != null) Scrollable.ensureVisible(card);
    });
  }

  void _say(String words) => SemanticsService.sendAnnouncement(
    View.of(context),
    words,
    Directionality.of(context),
  ).ignore();

  void _focusOn(FocusNode node) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _shown && onTop(context)) node.requestFocus();
      });

  Widget _problemCard() {
    final problem = _problem!;
    return TiedFocusRing(
      radius: TiedRadii.card,
      child: Focus(
        focusNode: _notice,
        skipTraversal: true,
        child: StateCard(
          title: problem.title,
          message: problem.message,
          actionLabel: problem.signIn
              ? _labels.errorSignInAgain
              : problem.again == null
              ? null
              : _labels.loadErrorRetry,
          onAction: problem.signIn
              ? () => ref.read(authClientProvider).signOut().ignore()
              : problem.again,
        ),
      ),
    );
  }

  /// The way to archive, for the person who runs the room, under what went
  /// wrong.
  Widget buildArchive() {
    final waits = _latest()?.state == ArchiveState.waiting;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: TiedSpacing.md),
        if (_problem != null)
          Padding(
            padding: const EdgeInsets.only(bottom: TiedSpacing.md),
            child: _problemCard(),
          ),
        TiedFocusRing(
          child: OutlinedButton(
            key: const ValueKey('room-archive'),
            focusNode: _button,
            onPressed: archiving || archiveBlocked || (_problem?.doubt ?? false)
                ? null
                : waits
                ? archiveAsked
                : _begin,
            child: archiving && _busy
                ? ButtonStatus(_labels.loadingLabel)
                : Text(
                    waits ? _labels.archiveAsked : _labels.archiveRoom,
                    textAlign: TextAlign.center,
                  ),
          ),
        ),
      ],
    );
  }
}

/// The request to archive the room, on its page: whoever asked can cancel, the
/// others answer. Takes no room when none waits.
class ArchiveRequestCard extends ConsumerStatefulWidget {
  const ArchiveRequestCard({super.key, required this.view, required this.next});

  final RoomView view;

  /// Takes the focus once the card is gone.
  final FocusNode next;

  @override
  ConsumerState<ArchiveRequestCard> createState() => _ArchiveRequestCardState();
}

class _ArchiveRequestCardState extends ConsumerState<ArchiveRequestCard>
    with ArchiveActions {
  @override
  String get roomId => widget.view.room.id;

  /// It is here already.
  @override
  void archiveAsked() => _focusOn(_button);

  final _inside = FocusNode(
    debugLabel: 'archive-request',
    canRequestFocus: false,
    skipTraversal: true,
  );

  @override
  void dispose() {
    _inside.dispose();
    super.dispose();
  }

  @override
  void archiveGone() => _focusOn(widget.next);

  @override
  Widget build(BuildContext context) {
    // Someone else ended it: the focus does not go with the card.
    ref.listen(archiveRequestProvider(roomId), (_, now) {
      if (_inside.hasFocus &&
          !archiving &&
          now.value?.state != ArchiveState.waiting) {
        archiveGone();
      }
    });
    final request = _latest();
    final problem = _problem;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (problem != null)
          Padding(
            padding: const EdgeInsets.only(top: TiedSpacing.md),
            child: _problemCard(),
          ),
        if (request != null &&
            request.state == ArchiveState.waiting &&
            !(problem?.doubt ?? false))
          Padding(
            padding: const EdgeInsets.only(top: TiedSpacing.md),
            child: Focus(focusNode: _inside, child: _card(request)),
          ),
      ],
    );
  }

  Widget _card(ArchiveRequest request) {
    final theme = Theme.of(context);
    final palette = TiedTheme.of(context).palette;
    final title = request.mine
        ? _labels.archiveAsked
        : _labels.archiveOffer(request.askedBy);
    // The names the page already shows, whoever can really answer.
    final others = [
      for (final one in widget.view.members)
        if (one.id != widget.view.viewer) one.displayName,
    ];
    Widget button(
      String name,
      String label,
      _Act act,
      VoidCallback press, {
      String? spoken,
    }) => TiedFocusRing(
      child: OutlinedButton(
        key: ValueKey('archive-$name'),
        focusNode: act == _Act.accept ? _button : null,
        onPressed: archiving ? null : press,
        child: _act == act && _busy
            ? ButtonStatus(
                _sends ? _labels.requestAnswering : _labels.loadingLabel,
              )
            : Text(label, semanticsLabel: spoken, textAlign: TextAlign.center),
      ),
    );
    final no = button(
      'refuse',
      _labels.archiveRefuse,
      _Act.refuse,
      () => _refuse(request),
      spoken: _labels.archiveRefuseSpoken,
    );
    final yes = button(
      'accept',
      _labels.requestAccept,
      _Act.accept,
      () => _accept(request),
      spoken: _labels.archiveAcceptSpoken,
    );
    final large = MediaQuery.textScalerOf(context).scale(16) > 16 * 1.3;
    return Container(
      key: const ValueKey('archive-request'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(TiedRadii.card),
      ),
      foregroundDecoration: BoxDecoration(
        border: Border.all(color: palette.accent, width: 2),
        borderRadius: BorderRadius.circular(TiedRadii.card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: TiedSpacing.lg),
          ExcludeSemantics(
            child: CustomPaint(
              size: const Size.fromHeight(44),
              painter: _WaitingBar(
                ribbon: palette.accent,
                strand: secondRibbon(context),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(TiedSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: TiedSpacing.md,
              children: [
                Semantics(
                  header: true,
                  // Whoever asked has just been told.
                  liveRegion: !request.mine,
                  child: Text(
                    title.toUpperCase(),
                    semanticsLabel: title,
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                if (request.mine) ...[
                  if (others.isNotEmpty)
                    Text(switch (others) {
                      [final one] => _labels.archiveWhoOne(one),
                      [final one, final other] => _labels.archiveWhoTwo(
                        one,
                        other,
                      ),
                      _ => _labels.archiveWhoMany,
                    }, style: theme.textTheme.bodyLarge),
                  button(
                    'cancel',
                    _labels.archiveCancel,
                    _Act.cancel,
                    () => _cancel(request),
                  ),
                ] else if (large) ...[
                  no,
                  yes,
                ] else
                  Row(
                    spacing: 10,
                    children: [
                      Expanded(child: no),
                      Expanded(child: yes),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The two ribbons stop at a bar that is not whole: an agreement is missing.
class _WaitingBar extends CustomPainter {
  const _WaitingBar({required this.ribbon, required this.strand});

  final Color ribbon;
  final Color strand;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = ribbon;
    canvas
      ..drawRect(const Rect.fromLTWH(0, 6, 200, 12), paint)
      ..drawRect(const Rect.fromLTWH(0, 26, 200, 12), Paint()..color = strand);
    for (var y = 0.0; y < 44; y += 12) {
      canvas.drawRect(Rect.fromLTWH(207, y, 10, 8), paint);
    }
  }

  @override
  bool shouldRepaint(_WaitingBar old) =>
      old.ribbon != ribbon || old.strand != strand;
}
