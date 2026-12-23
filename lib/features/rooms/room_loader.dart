import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/screens/placeholder_screen.dart';
import '../../components/state_views.dart';
import '../../data/repository_providers.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/failure_text.dart';
import 'room_provider.dart';

/// Shows the room with [builder] once it is read, and otherwise why it is not
/// on screen: the same page for a room that is missing and one that is not
/// the person's.
class RoomLoader extends ConsumerWidget {
  const RoomLoader({
    super.key,
    required this.roomId,
    required this.onRooms,
    required this.builder,
  });

  final String roomId;
  final VoidCallback onRooms;
  final Widget Function(RoomView view) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final labels = AppLocalizations.of(context);
    final room = ref.watch(roomProvider(roomId));
    // A room on screen stays there while it is read again, and when that fails
    // for a reason that trying again can solve.
    if (room.value case final view?
        when !room.hasError ||
            failureAction(room.error!) == FailureAction.retry) {
      return builder(view);
    }
    return room.when(
      // Retry shows the progress indicator, so the press has an effect.
      skipLoadingOnRefresh: false,
      loading: () => Center(
        child: CircularProgressIndicator(semanticsLabel: labels.loadingLabel),
      ),
      // The error itself is for developers; the page says it in words.
      error: (error, _) => PlaceholderScreen(
        back: BackLink(
          label: labels.shellBackLink(labels.shellRooms),
          semanticsLabel: labels.shellBackToRooms,
          onTap: onRooms,
        ),
        title: labels.loadErrorTitle,
        body: failureText(labels, error),
        children: [
          switch (failureAction(error)) {
            FailureAction.retry => PageAction(
              label: labels.loadErrorRetry,
              onPressed: () => ref.invalidate(roomProvider(roomId)),
            ),
            FailureAction.signIn => PageAction(
              label: labels.errorSignInAgain,
              onPressed: () => ref.read(authClientProvider).signOut(),
            ),
            FailureAction.leave => PageAction(
              label: labels.noAccessAction,
              onPressed: onRooms,
            ),
          },
        ],
      ),
      data: (view) => view == null
          ? PlaceholderScreen(
              title: labels.noAccessTitle,
              body: labels.noAccessBody,
              children: [
                PageAction(label: labels.noAccessAction, onPressed: onRooms),
              ],
            )
          : builder(view),
    );
  }
}
