import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../components/big_form.dart' show ButtonStatus;
import '../../components/dashed_border.dart';
import '../../components/state_views.dart';
import '../../components/whole_words.dart';
import '../../data/data_errors.dart';
import '../../data/sessions_repository.dart'
    show SessionRefusal, SessionRefused;
import '../../data/repository_providers.dart';
import '../../data/rooms_repository.dart' show Member;
import '../../l10n/app_localizations.dart';
import '../../l10n/failure_text.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_tokens.dart';
import '../sessions/pending_session_widgets.dart' show pendingLine;
import '../sessions/pending_session_store.dart';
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
      try {
        final saved = await ref
            .watch(sessionsRepositoryProvider)
            .confirmation(roomId: roomId, key: key);
        if (saved == null) return true;
      } on DataFailure catch (failure) {
        // It had arrived too, before someone deleted it (#256).
        final deleted =
            isSessionDeleted(failure) ||
            failure is SessionRefused &&
                failure.refusal == SessionRefusal.deleted;
        if (!deleted) rethrow;
      }
      await waiting.forget(roomId, key: key);
      return false;
    }, retry: (_, _) => null);

/// What the page of an archive says of that evening. It stays until the person
/// erases it. Nothing when there is none.
class ArchivedSessionCard extends ConsumerStatefulWidget {
  const ArchivedSessionCard({
    super.key,
    required this.roomId,
    required this.members,
    required this.onGone,
  });

  final String roomId;
  final List<Member> members;

  /// The button that was pressed has left with the card: the focus has to go
  /// somewhere.
  final VoidCallback onGone;

  @override
  ConsumerState<ArchivedSessionCard> createState() =>
      _ArchivedSessionCardState();
}

class _ArchivedSessionCardState extends ConsumerState<ArchivedSessionCard> {
  final _erase = FocusNode();

  @override
  void dispose() {
    _erase.dispose();
    super.dispose();
  }

  void _say(String text) => SemanticsService.sendAnnouncement(
    View.of(context),
    text,
    Directionality.of(context),
  ).ignore();

  Future<void> _again() async {
    final provider = archivedSessionLostProvider(widget.roomId);
    if (ref.read(provider).isLoading) return;
    ref.invalidate(provider);
    Object? failure;
    var lost = false;
    try {
      lost = await ref.read(provider.future);
    } on Object catch (error) {
      failure = error;
    }
    if (!mounted) return;
    // The same words as before: nothing else says them again.
    if (failure != null) {
      return _say(failureText(AppLocalizations.of(context), failure));
    }
    // The button has changed, or left.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) lost ? _erase.requestFocus() : widget.onGone();
    });
  }

  void _forget(PendingSession pending) {
    widget.onGone();
    _say(AppLocalizations.of(context).sessionLostErased);
    ref
        .read(pendingSessionsProvider.notifier)
        .forget(widget.roomId, key: pending.key)
        .ignore();
  }

  @override
  Widget build(BuildContext context) {
    final pending = ref.watch(
      pendingSessionsProvider.select((all) => all[widget.roomId]),
    );
    if (pending == null) return const SizedBox.shrink();
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final state = ref.watch(archivedSessionLostProvider(widget.roomId));
    // While it is asked again, the last failure stays with its button.
    final error = state.error;
    final lost = error == null && (state.value ?? false);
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
                liveRegion: true,
                child: WholeWords.title(
                  lost ? labels.sessionLost : labels.pendingTag,
                  style: theme.textTheme.headlineMedium!,
                ),
              ),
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
              if (lost)
                Text(labels.sessionLostWhy, style: theme.textTheme.bodyLarge)
              else if (error != null)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    failureText(labels, error),
                    style: theme.textTheme.bodyLarge,
                  ),
                ),
              if (lost)
                TiedFocusRing(
                  child: OutlinedButton(
                    key: const ValueKey('archive-erase'),
                    focusNode: _erase,
                    onPressed: () => _forget(pending),
                    child: Text(labels.pendingErase),
                  ),
                )
              else if (again == null)
                ButtonStatus(labels.loadingLabel)
              else
                TiedFocusRing(
                  child: OutlinedButton(
                    key: const ValueKey('archive-ask-again'),
                    // Still pressable while it asks, so that it keeps the focus.
                    onPressed: again == FailureAction.signIn
                        ? () => ref.read(authClientProvider).signOut().ignore()
                        : _again,
                    child: state.isLoading
                        ? ButtonStatus(labels.loadingLabel)
                        : Text(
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
