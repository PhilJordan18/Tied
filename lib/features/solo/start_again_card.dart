import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../components/bookmark.dart';
import '../../components/state_views.dart' show FailureAction, failureAction;
import '../../data/data_errors.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';
import '../rewatch/rewatch_provider.dart';
import '../rooms/room_playlist.dart' show NoteBox;

/// Once a title is started again (#53): whether it stays in "À revoir". Shown
/// only when it is pinned; without an answer, the pin stays.
class KeepPinCard extends ConsumerStatefulWidget {
  const KeepPinCard({super.key, required this.workId, required this.onSignIn});

  final String workId;
  final VoidCallback onSignIn;

  @override
  ConsumerState<KeepPinCard> createState() => _KeepPinCardState();
}

class _KeepPinCardState extends ConsumerState<KeepPinCard> {
  /// It was pinned: the card stays once it no longer is.
  bool _shown = false;

  /// What the person last asked for, shown until the pins say it.
  bool? _asked;
  bool _sending = false;
  DataFailure? _failure;

  Future<void> _set({required bool pinned}) async {
    if (_sending) return;
    setState(() {
      _asked = pinned;
      _sending = true;
      _failure = null;
    });
    DataFailure? failure;
    try {
      await ref
          .read(rewatchProvider.notifier)
          .set(widget.workId, pinned: pinned);
    } on DataFailure catch (error) {
      failure = error;
    }
    if (!mounted) return;
    setState(() {
      _sending = false;
      _failure = failure;
    });
  }

  @override
  Widget build(BuildContext context) {
    final pins = ref.watch(rewatchProvider).value;
    if (pins?.contains(widget.workId) ?? false) _shown = true;
    if (!_shown) return const SizedBox.shrink();
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final failure = _failure;
    final asked = _asked;
    // A failure leaves the pin as it was.
    final pinned = failure != null ? !asked! : asked ?? true;
    final signIn =
        failure != null && failureAction(failure) == FailureAction.signIn;
    final words = failure == null
        ? (pinned ? labels.rewatchKeep : labels.rewatchOff)
        : (asked! ? labels.rewatchNotPinned : labels.playlistNotWithdrawn);
    final action = signIn
        ? labels.errorSignInAgain
        : failure != null
        ? labels.loadErrorRetry
        : pinned
        ? labels.rewatchRemove
        : labels.listUndo;
    return NoteBox(
      key: const ValueKey('keep-pin'),
      child: Row(
        children: [
          ExcludeSemantics(
            child: Bookmark(
              size: const Size(20, 32),
              color: TiedTheme.of(context).palette.onSurface,
              filled: pinned,
            ),
          ),
          const SizedBox(width: TiedSpacing.md),
          Expanded(
            // Beside the words, or under them when they need the room.
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Semantics(
                  container: true,
                  liveRegion: true,
                  child: Text(words, style: theme.textTheme.titleMedium),
                ),
                TiedFocusRing(
                  child: TextButton(
                    key: const ValueKey('keep-pin-action'),
                    // Still there while it works: it keeps the focus.
                    onPressed: signIn
                        ? widget.onSignIn
                        : () =>
                              _set(pinned: failure != null ? asked! : !pinned),
                    child: Text(action),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
