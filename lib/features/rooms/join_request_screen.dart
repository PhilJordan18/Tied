import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/screens/placeholder_screen.dart' show PageHeading;
import '../../components/big_form.dart';
import '../../components/member_avatars.dart' show initialOf;
import '../../components/state_views.dart';
import '../../data/join_requests_repository.dart';
import '../../data/repository_providers.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/failure_text.dart';
import '../../session/name_gate.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_tokens.dart';
import '../auth/sign_in_layout.dart';
import 'room_motion.dart';
import 'room_provider.dart';

/// A request of the person that waits, opened from the Rooms tab (#17). The
/// link is not needed any more. Once it no longer waits, this leads to the
/// Rooms tab, which has the room if the request was accepted.
class JoinRequestScreen extends ConsumerStatefulWidget {
  const JoinRequestScreen({
    super.key,
    required this.requestId,
    required this.onRooms,
  });

  final String requestId;
  final VoidCallback onRooms;

  @override
  ConsumerState<JoinRequestScreen> createState() => _JoinRequestScreenState();
}

class _JoinRequestScreenState extends ConsumerState<JoinRequestScreen>
    with TickerProviderStateMixin {
  // Keeps what is on screen when the window goes from one pane to two.
  final _form = GlobalKey();
  final _button = FocusNode();
  late final _motion = DoorMotion(this);
  late final AppLifecycleListener _lifecycle;
  MyJoinRequest? _request;
  Object? _error;
  bool _busy = false;
  bool _reading = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () => _read(quiet: true));
    _read();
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
    _lifecycle.dispose();
    _button.dispose();
    _motion.dispose();
    super.dispose();
  }

  Future<void> _read({bool quiet = false}) async {
    if (!quiet) {
      setState(() {
        _busy = true;
        _error = null;
      });
    }
    if (_reading) return;
    _reading = true;
    final known = _request != null;
    try {
      final requests = await ref.read(joinRequestsRepositoryProvider).mine();
      if (!mounted) return;
      final request = requests
          .where((request) => request.id == widget.requestId)
          .firstOrNull;
      if (request == null) {
        ref.read(readRoomsAgainProvider)();
        return widget.onRooms();
      }
      if (_busy && known) announceStillWaiting(context);
      setState(() {
        _request = request;
        _error = null;
      });
    } on Object catch (error) {
      if (!mounted) return;
      if (_busy) {
        setState(() => _error = error);
        _motion.refused();
      }
    } finally {
      _reading = false;
    }
    if (_busy && known) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        // Working, the button could not keep the focus.
        if (mounted) _button.requestFocus();
      });
    }
    setState(() => _busy = false);
  }

  void _signInAgain() => ref.read(authClientProvider).signOut();

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final request = _request;
    final error = _error;
    final initial = initialOf(ref.watch(nameGateProvider).name);
    _motion.show(
      request == null ? DoorMotion.outside : DoorMotion.waiting,
      end: request == null || initial.isEmpty ? null : initial,
    );
    return SignInLayout(
      knot: _motion,
      form: KeyedSubtree(
        key: _form,
        child: request != null
            ? WaitingForm(
                roomName: request.roomName,
                busy: _busy,
                error: error,
                focusNode: _button,
                onRefresh: _read,
                onRooms: widget.onRooms,
                onSignIn: _signInAgain,
              )
            : error == null
            ? const DoorLoading()
            : _unread(labels, error),
      ),
    );
  }

  Widget _unread(AppLocalizations labels, Object error) {
    final (label, onAction) = switch (failureAction(error)) {
      FailureAction.retry => (labels.loadErrorRetry, _read),
      FailureAction.signIn => (labels.errorSignInAgain, _signInAgain),
      FailureAction.leave => (labels.noAccessAction, widget.onRooms),
    };
    return StateCard(
      title: labels.waitLoadError,
      message: failureText(labels, error),
      actionLabel: label,
      onAction: onAction,
    );
  }
}

/// Refreshing changed nothing on screen: a screen reader says it.
void announceStillWaiting(BuildContext context) =>
    SemanticsService.sendAnnouncement(
      View.of(context),
      AppLocalizations.of(context).waitStill,
      Directionality.of(context),
    ).ignore();

/// The request is sent: who has to answer, and the way to read it again.
class WaitingForm extends StatelessWidget {
  const WaitingForm({
    super.key,
    required this.roomName,
    this.creatorName,
    required this.busy,
    this.accepted = false,
    required this.error,
    required this.focusNode,
    required this.onRefresh,
    required this.onRooms,
    required this.onSignIn,
  }) : assert(!accepted || creatorName != null);

  final String roomName;

  /// Null where the server does not say it.
  final String? creatorName;
  final bool busy;
  final bool accepted;
  final Object? error;
  final FocusNode focusNode;
  final VoidCallback onRefresh;
  final VoidCallback onRooms;
  final VoidCallback onSignIn;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final error = this.error;
    final signIn =
        error != null && failureAction(error) == FailureAction.signIn;
    return DoorPage(
      title: labels.waitTitle,
      body: switch (creatorName) {
        null => labels.waitBodyCreator(roomName),
        final name => labels.waitBody(name, roomName),
      },
      children: [
        if (error != null) ...[
          StateCard(
            title: labels.waitLoadError,
            message: failureText(labels, error),
            actionLabel: signIn ? labels.errorSignInAgain : null,
            onAction: signIn ? onSignIn : null,
          ),
          const SizedBox(height: TiedSpacing.lg),
        ],
        SizedBox(
          width: double.infinity,
          child: TiedFocusRing(
            child: FilledButton(
              key: const ValueKey('wait-refresh'),
              focusNode: focusNode,
              style: bigButtonStyle(
                Theme.of(context),
                working: busy || accepted,
              ),
              onPressed: busy || accepted ? null : onRefresh,
              child: accepted
                  ? ButtonStatus(labels.waitAccepted(creatorName!), done: true)
                  : busy
                  ? ButtonStatus(labels.waitRefreshing)
                  : Text(labels.waitRefresh),
            ),
          ),
        ),
        const SizedBox(height: TiedSpacing.md),
        SizedBox(
          width: double.infinity,
          child: TiedFocusRing(
            child: OutlinedButton(
              key: const ValueKey('wait-rooms'),
              onPressed: accepted ? null : onRooms,
              child: Text(labels.waitRooms),
            ),
          ),
        ),
      ],
    );
  }
}

/// Read out: it takes the place of an error, or comes before anything else.
class DoorLoading extends StatelessWidget {
  const DoorLoading({super.key});

  @override
  Widget build(BuildContext context) => Center(
    child: Semantics(
      liveRegion: true,
      child: CircularProgressIndicator(
        semanticsLabel: AppLocalizations.of(context).loadingLabel,
      ),
    ),
  );
}

/// A page that says one thing in large, then what can be done.
class DoorPage extends StatelessWidget {
  const DoorPage({
    super.key,
    required this.title,
    this.body,
    required this.children,
  });

  final String title;
  final String? body;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Semantics(
        liveRegion: true,
        child: PageHeading(title: title, poster: true),
      ),
      if (body case final body?) ...[
        const SizedBox(height: TiedSpacing.md),
        Text(body, style: Theme.of(context).textTheme.bodyLarge),
      ],
      const SizedBox(height: TiedSpacing.xl),
      ...children,
    ],
  );
}
