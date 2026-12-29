import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../components/big_form.dart' show ButtonStatus;
import '../../components/dashed_border.dart';
import '../../components/state_views.dart';
import '../../data/repository_providers.dart';
import '../../data/rooms_repository.dart' show Member;
import '../../l10n/app_localizations.dart';
import '../../l10n/failure_text.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_tokens.dart';
import '../sessions/pending_session_widgets.dart' show pendingLine;
import '../sessions/pending_sessions.dart';

/// Whether the evening kept on this device for an archived room was lost (#61).
/// The server says so, never a failure: an error leaves it to be sent, for all
/// anyone knows. One that had arrived is with the past sessions, and the device
/// forgets it.
final archivedSessionLostProvider = FutureProvider.autoDispose
    .family<bool, String>((ref, roomId) async {
      final key = ref.watch(
        pendingSessionsProvider.select((all) => all[roomId]?.key),
      );
      if (key == null) return false;
      final waiting = ref.read(pendingSessionsProvider.notifier);
      final saved = await ref
          .watch(sessionsRepositoryProvider)
          .confirmation(roomId: roomId, key: key);
      if (saved == null) return true;
      await waiting.forget(roomId, key: key);
      return false;
    }, retry: (_, _) => null);

/// What the page of an archive says of that evening. It stays until the person
/// erases it. Nothing when there is none.
class ArchivedSessionCard extends ConsumerWidget {
  const ArchivedSessionCard({
    super.key,
    required this.roomId,
    required this.members,
    required this.onErased,
  });

  final String roomId;
  final List<Member> members;

  /// The button is gone: the focus has to go somewhere.
  final VoidCallback onErased;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pending = ref.watch(
      pendingSessionsProvider.select((all) => all[roomId]),
    );
    if (pending == null) return const SizedBox.shrink();
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final state = ref.watch(archivedSessionLostProvider(roomId));
    final error = state.isLoading ? null : state.error;
    final lost = !state.isLoading && error == null && (state.value ?? false);
    final again = error == null ? null : failureAction(error);
    return Padding(
      padding: const EdgeInsets.only(top: TiedSpacing.md),
      child: DashedBorder(
        color: theme.colorScheme.onSurfaceVariant,
        radius: TiedRadii.card,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(TiedSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: TiedSpacing.sm,
            children: [
              Semantics(
                header: true,
                liveRegion: true,
                child: Text(
                  (lost ? labels.sessionLost : labels.pendingTag).toUpperCase(),
                  semanticsLabel: lost ? labels.sessionLost : labels.pendingTag,
                  style: theme.textTheme.headlineMedium,
                ),
              ),
              Text(
                pendingLine(labels, pending, members),
                style: theme.textTheme.titleMedium,
              ),
              if (lost)
                Text(labels.sessionLostWhy, style: theme.textTheme.bodyLarge)
              else if (error != null)
                Text(
                  failureText(labels, error),
                  style: theme.textTheme.bodyLarge,
                ),
              if (lost)
                TiedFocusRing(
                  child: OutlinedButton(
                    key: const ValueKey('archive-erase'),
                    onPressed: () {
                      onErased();
                      ref
                          .read(pendingSessionsProvider.notifier)
                          .forget(roomId, key: pending.key)
                          .ignore();
                    },
                    child: Text(labels.pendingErase),
                  ),
                )
              else if (again == null)
                ButtonStatus(labels.loadingLabel)
              else if (again != FailureAction.leave)
                TiedFocusRing(
                  child: OutlinedButton(
                    key: const ValueKey('archive-ask-again'),
                    onPressed: again == FailureAction.signIn
                        ? () => ref.read(authClientProvider).signOut().ignore()
                        : () => ref.invalidate(
                            archivedSessionLostProvider(roomId),
                          ),
                    child: Text(
                      again == FailureAction.signIn
                          ? labels.errorSignInAgain
                          : labels.loadErrorRetry,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
