import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/data_errors.dart';
import '../../data/repository_providers.dart';
import '../../data/rooms_repository.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_tokens.dart';
import '../shell_strings.dart';
import 'placeholder_screen.dart';

/// Provisional pages for the addresses a link can carry (#9). Each says what
/// it received; the real screens come with their features.

/// The room [roomId] if the signed-in member belongs to it, otherwise null:
/// a missing room and a room of other people give the same answer, so the
/// page cannot tell which rooms exist.
final _roomForViewerProvider = FutureProvider.autoDispose.family<Room?, String>(
  (ref, roomId) async {
    final memberId = ref.watch(sessionGateProvider).currentMemberId;
    try {
      final room = await ref.watch(roomsRepositoryProvider).room(roomId);
      return room.memberIds.contains(memberId) ? room : null;
    } on DataFailure catch (failure) {
      if (failure.kind == FailureKind.notFound) return null;
      rethrow;
    }
  },
  // No hidden retry: the page shows the error and its own Retry button.
  retry: (_, _) => null,
);

class RoomPage extends ConsumerWidget {
  const RoomPage({super.key, required this.roomId, required this.onRooms});

  final String roomId;
  final VoidCallback onRooms;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final labels = AppLocalizations.of(context);
    final back = BackLink(
      label: labels.shellBackLink(labels.shellRooms),
      semanticsLabel: labels.shellBackToRooms,
      onTap: onRooms,
    );
    return ref
        .watch(_roomForViewerProvider(roomId))
        .when(
          // Retry shows the progress indicator, so the press has an effect.
          skipLoadingOnRefresh: false,
          loading: () => Center(
            child: CircularProgressIndicator(
              semanticsLabel: labels.loadingLabel,
            ),
          ),
          // The error itself is for developers; the page says it in words.
          error: (_, _) => PlaceholderScreen(
            back: back,
            title: labels.loadErrorTitle,
            body: labels.loadErrorBody,
            children: [
              _Action(
                label: labels.loadErrorRetry,
                onPressed: () => ref.invalidate(_roomForViewerProvider(roomId)),
              ),
            ],
          ),
          data: (room) => room == null
              ? PlaceholderScreen(
                  title: labels.noAccessTitle,
                  body: labels.noAccessBody,
                  children: [
                    _Action(label: labels.noAccessAction, onPressed: onRooms),
                  ],
                )
              : PlaceholderScreen(
                  back: back,
                  title: room.name,
                  body: labels.linkRoomBody(room.name),
                ),
        );
  }
}

class TitlePage extends StatelessWidget {
  const TitlePage({super.key, required this.titleId, required this.onDiscover});

  final String titleId;
  final VoidCallback onDiscover;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    return PlaceholderScreen(
      back: BackLink(
        label: labels.shellBackLink(labels.shellDiscover),
        semanticsLabel: labels.shellBackToDiscover,
        onTap: onDiscover,
      ),
      title: labels.linkTitleHeading,
      body: labels.linkTitleBody(titleId),
    );
  }
}

/// The start of an invitation token. The token lets its holder join a room,
/// so the whole of it is never drawn.
String shortToken(String token) =>
    token.substring(0, math.min(4, token.length ~/ 2));

class InvitationPage extends StatelessWidget {
  const InvitationPage({super.key, required this.token, required this.onHome});

  final String token;
  final VoidCallback onHome;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    return _StandalonePage(
      name: labels.linkInviteHeading,
      child: PlaceholderScreen(
        title: labels.linkInviteHeading,
        body: labels.linkInviteBody(shortToken(token)),
        // The page is outside the shell: without this it has no way out.
        children: [
          _Action(label: labels.shellNotFoundAction, onPressed: onHome),
        ],
      ),
    );
  }
}

/// Stands in for the sign-in screens of #14. With sample data it signs the
/// sample member in; otherwise it says that sign-in is not available.
class SignInPage extends ConsumerWidget {
  const SignInPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final labels = AppLocalizations.of(context);
    final sampleSignIn = ref.watch(sampleSignInProvider);
    return _StandalonePage(
      name: labels.signInTitle,
      child: PlaceholderScreen(
        title: labels.signInTitle,
        body: sampleSignIn == null
            ? labels.signInUnavailableBody
            : labels.signInSampleBody,
        children: [
          if (sampleSignIn != null)
            _Action(label: labels.signInSampleAction, onPressed: sampleSignIn),
        ],
      ),
    );
  }
}

/// A page outside the shell, with its name in the browser tab.
class _StandalonePage extends StatelessWidget {
  const _StandalonePage({required this.name, required this.child});

  final String name;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Title(
      title: AppLocalizations.of(context).pageTitle(name),
      color: Theme.of(context).colorScheme.surface,
      child: Scaffold(body: SafeArea(child: child)),
    );
  }
}

class _Action extends StatelessWidget {
  const _Action({required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.only(top: TiedSpacing.xs),
        child: TiedFocusRing(
          child: FilledButton(onPressed: onPressed, child: Text(label)),
        ),
      ),
    );
  }
}
