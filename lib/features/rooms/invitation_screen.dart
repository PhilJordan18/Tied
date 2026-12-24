import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../components/big_form.dart';
import '../../components/member_avatars.dart' show initialOf;
import '../../components/state_views.dart';
import '../../data/join_requests_repository.dart';
import '../../data/repository_providers.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/failure_text.dart';
import '../../session/name_gate.dart';
import '../../session/session_gate.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_tokens.dart';
import '../auth/sign_in_layout.dart';
import 'join_request_screen.dart';
import 'room_motion.dart';
import 'room_provider.dart';

/// What an invitation link opens (#17): the invitation, then the request that
/// waits for the creator of the room, then the room.
///
/// The token stays here: no other page is given it, but the ones that come
/// back to this one.
class InvitationScreen extends ConsumerStatefulWidget {
  const InvitationScreen({
    super.key,
    required this.token,
    required this.homeLabel,
    required this.onHome,
    required this.onSignIn,
    required this.onNameNeeded,
    required this.onRooms,
    required this.onRoom,
  });

  /// Null when the address holds none.
  final String? token;
  final String homeLabel;
  final VoidCallback onHome;

  /// Both come back to this page.
  final VoidCallback onSignIn;
  final VoidCallback onNameNeeded;
  final VoidCallback onRooms;
  final ValueChanged<String> onRoom;

  @override
  ConsumerState<InvitationScreen> createState() => _InvitationScreenState();
}

class _InvitationScreenState extends ConsumerState<InvitationScreen>
    with TickerProviderStateMixin {
  // Keeps what is on screen when the window goes from one pane to two.
  final _form = GlobalKey();
  final _button = FocusNode();
  late final _motion = DoorMotion(this);
  late final SessionGate _session = ref.read(sessionGateProvider);
  late final AppLifecycleListener _lifecycle;

  InvitationPreview? _invitation;

  /// The rooms of the person before the invitation was read: another one is
  /// where they were let in.
  Set<String>? _known;

  /// Why the last read or the last request failed.
  Object? _error;
  late bool _closed = widget.token == null;
  bool _busy = false;
  bool _accepted = false;
  bool _leaving = false;

  /// Changes when an answer still on its way no longer counts.
  int _turn = 0;

  bool get _signedIn => _session.currentMemberId != null;
  bool get _waits => _invitation?.standing == InvitationStanding.waiting;

  @override
  void initState() {
    super.initState();
    _session.addListener(_onSession);
    _lifecycle = AppLifecycleListener(onResume: () => _read(quiet: true));
    if (_signedIn) _read();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // iOS sets only the second one for its "Reduce Motion".
    _motion.still =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.reduceMotionOf(context);
  }

  @override
  void dispose() {
    _session.removeListener(_onSession);
    _lifecycle.dispose();
    _button.dispose();
    _motion.dispose();
    super.dispose();
  }

  void _onSession() {
    _turn++;
    setState(() {
      _invitation = _error = _known = null;
      _busy = false;
    });
    if (_signedIn) _read();
  }

  /// Reads the invitation. [quiet]: nobody asked, so nothing on screen moves
  /// unless the answer changes it.
  Future<void> _read({bool quiet = false}) async {
    if (_busy || _closed || _leaving || _accepted || !_signedIn) return;
    final turn = ++_turn;
    final before = _invitation;
    final waited = _waits;
    if (!quiet) {
      setState(() {
        _busy = true;
        _error = null;
      });
    }
    bool gone() => !mounted || turn != _turn;
    try {
      final requests = ref.read(joinRequestsRepositoryProvider);
      _known ??= {
        for (final room
            in await ref
                .read(roomsRepositoryProvider)
                .rooms(_session.currentMemberId!))
          room.id,
      };
      if (gone()) return;
      final now = await requests.preview(widget.token!);
      if (gone()) return;
      if (now.roomId case final roomId?) {
        ref.read(readRoomsAgainProvider)();
        return waited ? await _enter(now, roomId) : widget.onRoom(roomId);
      }
      setState(() {
        _invitation = now;
        _error = null;
        _busy = false;
      });
      if (mounted && !quiet && waited && _waits) announceStillWaiting(context);
    } on InvitationUnavailable {
      if (gone()) return;
      if (waited) return _afterTheLink(before!, turn, quiet: quiet);
      _close();
    } on Object catch (error) {
      if (gone() || (quiet && before != null)) return;
      _fail(error);
    }
    if (!quiet && before != null) _focusButton();
  }

  /// The link stopped working, and a request may have been sent. It may still
  /// wait, or have been accepted before that.
  Future<void> _afterTheLink(
    InvitationPreview before,
    int turn, {
    bool quiet = false,
  }) async {
    try {
      final requests = await ref.read(joinRequestsRepositoryProvider).mine();
      if (!mounted || turn != _turn) return;
      // shortcut: two requests to rooms of one name are taken for each other,
      // until the server gives the request of an invitation.
      if (requests.any((request) => request.roomName == before.roomName)) {
        setState(() {
          _invitation = _waiting(before);
          _error = null;
          _busy = false;
        });
        if (quiet) return;
        announceStillWaiting(context);
        return _focusButton();
      }
      final rooms = await ref
          .read(roomsRepositoryProvider)
          .rooms(_session.currentMemberId!);
      if (!mounted || turn != _turn) return;
      ref.read(readRoomsAgainProvider)();
      final entered = rooms
          .where((room) => room.name == before.roomName)
          .where((room) => !_known!.contains(room.id))
          .firstOrNull;
      if (entered != null) return await _enter(before, entered.id);
      _close();
      if (!quiet) _focusButton();
    } on Object catch (error) {
      if (!mounted || turn != _turn || quiet) return;
      _fail(error);
      _focusButton();
    }
  }

  static InvitationPreview _waiting(InvitationPreview invitation) =>
      InvitationPreview(
        roomName: invitation.roomName,
        inviterName: invitation.inviterName,
        standing: InvitationStanding.waiting,
      );

  void _close() => setState(() {
    _closed = true;
    _busy = false;
  });

  void _fail(Object error) {
    setState(() {
      _error = error;
      _busy = false;
    });
    _motion.refused();
  }

  Future<void> _enter(InvitationPreview now, String roomId) async {
    setState(() {
      _busy = false;
      _accepted = true;
    });
    await _motion.show(1);
    if (!mounted) return;
    ref.read(arrivalProvider).roomId = roomId;
    widget.onRoom(roomId);
  }

  Future<void> _ask() async {
    final invitation = _invitation;
    if (invitation == null || _busy || _leaving) return;
    final turn = ++_turn;
    setState(() {
      _busy = true;
      _error = null;
    });
    final readRoomsAgain = ref.read(readRoomsAgainProvider);
    try {
      final roomId = await ref
          .read(joinRequestsRepositoryProvider)
          .ask(widget.token!);
      readRoomsAgain();
      if (!mounted) return;
      if (roomId != null) return widget.onRoom(roomId);
      setState(() {
        _busy = false;
        _invitation = _waiting(invitation);
      });
    } on InvitationUnavailable {
      // An earlier attempt may have reached the server.
      if (mounted) await _afterTheLink(invitation, turn);
      return;
    } on Object catch (error) {
      // The server may have taken the request all the same.
      readRoomsAgain();
      if (!mounted) return;
      if (error is JoinNameRequired) {
        final gate = ref.read(nameGateProvider);
        await gate.load();
        if (!mounted) return;
        // With a name the router would come straight back here.
        if (gate.state != NameState.present) return widget.onNameNeeded();
      }
      _fail(error);
    }
    _focusButton();
  }

  /// Working, the button could not keep the focus.
  void _focusButton() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) _button.requestFocus();
  });

  Future<void> _decline() async {
    if (_busy || _leaving) return;
    _turn++;
    final untied = _motion.show(0, place: false);
    setState(() => _leaving = true);
    await untied;
    if (mounted) widget.onHome();
  }

  void _letGo() {
    if (_motion.pulledFar) {
      _ask();
    } else {
      setState(() {}); // The ribbon goes back up.
    }
  }

  void _signInAgain() => ref.read(authClientProvider).signOut();

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final invitation = _signedIn ? _invitation : null;
    final asks = !_closed && invitation != null && !_waits;
    // An expired link leaves its request open, and a new link would close it.
    // shortcut: rooms are told apart by their name, and any request counts when
    // the invitation was never read, until the server says which one it is.
    final pending =
        _closed &&
        _signedIn &&
        (ref.watch(myJoinRequestsProvider).value ?? const []).any(
          (one) => _invitation == null || one.roomName == _invitation!.roomName,
        );
    if (_closed || _leaving) {
      _motion.show(0, place: false);
    } else if (_accepted) {
      _motion.show(1);
    } else if (_waits) {
      final initial = initialOf(ref.watch(nameGateProvider).name);
      _motion.show(DoorMotion.waiting, end: initial.isEmpty ? null : initial);
    } else if (asks) {
      _motion.show(_busy ? DoorMotion.asking : DoorMotion.invited, end: '');
    } else {
      _motion.show(DoorMotion.outside);
    }
    return SignInLayout(
      knot: _motion,
      pull: asks && !_busy && !_leaving
          ? (onMove: _motion.pull, onEnd: _letGo)
          : null,
      form: KeyedSubtree(
        key: _form,
        child: _closed
            ? DoorPage(
                title: labels.inviteClosedTitle,
                body: pending ? null : labels.inviteClosedBody,
                children: [
                  pending
                      ? _bigButton(labels.waitRooms, widget.onRooms)
                      : _bigButton(widget.homeLabel, widget.onHome),
                ],
              )
            : !_signedIn
            ? DoorPage(
                title: labels.inviteOutTitle,
                body: labels.inviteOutBody,
                children: [_bigButton(labels.inviteSignIn, widget.onSignIn)],
              )
            : invitation == null
            ? _buildUnread(labels)
            : _waits
            ? WaitingForm(
                roomName: invitation.roomName,
                creatorName: invitation.inviterName,
                busy: _busy,
                accepted: _accepted,
                error: _error,
                focusNode: _button,
                onRefresh: _read,
                onRooms: widget.onRooms,
                onSignIn: _signInAgain,
              )
            : _buildInvitation(labels, invitation),
      ),
    );
  }

  Widget _bigButton(String label, VoidCallback onPressed) => SizedBox(
    width: double.infinity,
    child: TiedFocusRing(
      child: FilledButton(
        key: const ValueKey('invite-action'),
        focusNode: _button,
        style: bigButtonStyle(Theme.of(context)),
        onPressed: onPressed,
        child: Text(label),
      ),
    ),
  );

  Widget _buildUnread(AppLocalizations labels) {
    final error = _error;
    if (error == null) {
      return const DoorLoading();
    }
    final (label, onAction) = switch (failureAction(error)) {
      FailureAction.retry => (labels.loadErrorRetry, _read),
      FailureAction.signIn => (labels.errorSignInAgain, _signInAgain),
      FailureAction.leave => (widget.homeLabel, widget.onHome),
    };
    return StateCard(
      title: labels.inviteLoadError,
      message: failureText(labels, error),
      actionLabel: label,
      onAction: onAction,
    );
  }

  Widget _buildInvitation(
    AppLocalizations labels,
    InvitationPreview invitation,
  ) {
    final error = _error;
    final action = error == null ? null : failureAction(error);
    return DoorPage(
      title: labels.inviteTitle(invitation.inviterName, invitation.roomName),
      children: [
        if (error != null) ...[
          StateCard(
            title: labels.inviteNotAskedTitle,
            message: failureText(labels, error),
            actionLabel: action == FailureAction.signIn
                ? labels.errorSignInAgain
                : null,
            onAction: action == FailureAction.signIn ? _signInAgain : null,
          ),
          const SizedBox(height: TiedSpacing.lg),
        ],
        SizedBox(
          width: double.infinity,
          child: TiedFocusRing(
            child: FilledButton(
              key: const ValueKey('invite-ask'),
              focusNode: _button,
              style: bigButtonStyle(Theme.of(context), working: _busy),
              onPressed: _busy || _leaving ? null : _ask,
              child: _busy
                  ? ButtonStatus(labels.requestAnswering)
                  : Text(
                      action == FailureAction.retry
                          ? labels.loadErrorRetry
                          : labels.inviteAsk,
                    ),
            ),
          ),
        ),
        const SizedBox(height: TiedSpacing.sm),
        SizedBox(
          width: double.infinity,
          child: TiedFocusRing(
            child: TextButton(
              key: const ValueKey('invite-decline'),
              onPressed: _busy || _leaving ? null : _decline,
              child: Text(labels.inviteNotForMe),
            ),
          ),
        ),
      ],
    );
  }
}
