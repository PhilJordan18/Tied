import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../components/bookmark.dart';
import '../../components/state_views.dart';
import '../../data/data_errors.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/tied_focus_ring.dart';
import 'rewatch_provider.dart';

/// From this text size on, the pin has its own line and a bigger bookmark.
bool largePin(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(16) / 16 > 1.3;

/// On the page of a title (#25): a bookmark that hangs from the top, empty or
/// filled, with its name.
class RewatchPin extends ConsumerStatefulWidget {
  const RewatchPin({
    super.key,
    required this.workId,
    required this.color,
    required this.wide,
    required this.onProblem,
    required this.onSignIn,
  });

  final String workId;
  final Color color;
  final bool wide;

  /// What went wrong, for the page to show; null once it no longer holds.
  final ValueChanged<String?> onProblem;
  final VoidCallback onSignIn;

  @override
  ConsumerState<RewatchPin> createState() => _RewatchPinState();
}

class _RewatchPinState extends ConsumerState<RewatchPin>
    with AutomaticKeepAliveClientMixin {
  /// Pinned on another device meanwhile.
  late final AppLifecycleListener _lifecycle;

  /// What the person last asked for, shown until the pins say it.
  bool? _asked;
  int _asks = 0;
  bool _sending = false;
  bool _signIn = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () => ref.invalidate(rewatchProvider),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  /// Scrolled out of sight while it works, it must still say what went wrong.
  @override
  bool get wantKeepAlive => _sending;

  void _onRead(AsyncValue<Set<String>>? _, AsyncValue<Set<String>> now) {
    if (_sending || now.isLoading || now.hasError) return;
    // What an earlier try said may no longer be true.
    setState(() {
      _asked = null;
      _signIn = false;
    });
    widget.onProblem(null);
  }

  Future<void> _press(bool pinned) async {
    if (_signIn) return widget.onSignIn();
    final ask = ++_asks;
    final labels = AppLocalizations.of(context);
    setState(() {
      _asked = !pinned;
      _sending = true;
    });
    updateKeepAlive();
    widget.onProblem(null);
    DataFailure? failure;
    try {
      await ref
          .read(rewatchProvider.notifier)
          .set(widget.workId, pinned: !pinned);
    } on DataFailure catch (error) {
      failure = error;
    }
    // A later press has the last word.
    if (!mounted || ask != _asks) return;
    setState(() {
      _sending = false;
      if (failure != null || ref.read(rewatchProvider).hasValue) _asked = null;
      _signIn =
          failure != null && failureAction(failure) == FailureAction.signIn;
    });
    updateKeepAlive();
    if (failure != null) {
      widget.onProblem(
        pinned ? labels.rewatchStillPinned : labels.rewatchNotPinned,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    ref.listen(rewatchProvider, _onRead);
    final pins = ref.watch(rewatchProvider).value;
    final known = _asked ?? pins?.contains(widget.workId);
    final pinned = known ?? false;
    final labels = AppLocalizations.of(context);
    final large = largePin(context);
    final size = large ? const Size(40, 86) : Size(28, widget.wide ? 74 : 54);
    return TiedFocusRing(
      color: widget.color,
      inside: true,
      child: MergeSemantics(
        child: Semantics(
          button: true,
          // Not said while it is not known.
          toggled: _signIn ? null : known,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              key: const ValueKey('rewatch-pin'),
              // Still pressable while it works: the last press counts.
              onTap: () => _press(pinned),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: large ? 14 : 11,
                  children: [
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: MediaQuery.textScalerOf(context).scale(100),
                      ),
                      child: Text(
                        _signIn
                            ? labels.errorSignInAgain
                            : labels.vocabRewatchReminder,
                        textAlign: TextAlign.end,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(color: widget.color),
                      ),
                    ),
                    Bookmark(size: size, color: widget.color, filled: pinned),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
