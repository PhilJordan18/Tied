import 'package:material_ui/material_ui.dart';

import '../../components/big_form.dart' show ButtonStatus;
import '../../components/state_views.dart';
import '../../data/data_errors.dart';
import '../../data/my_list_repository.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';
import '../rooms/confirm_sheet.dart' show ChoiceSheet;
import '../rooms/room_playlist.dart' show NoteBox;
import 'arrow_group.dart';
import 'my_list_provider.dart';
import 'my_list_words.dart';

/// Changes the status of a title of the list, or takes it out (#21). It
/// closes once that is done, and says so when it is not.
class StatusSheet extends StatefulWidget {
  const StatusSheet({
    super.key,
    required this.title,
    required this.onChange,
    required this.onRemove,
    required this.onSignIn,
  });

  final ListedTitle title;

  /// Both give what went wrong, or null once it is done.
  final Future<DataFailure?> Function(ListStatus status) onChange;
  final Future<DataFailure?> Function() onRemove;
  final VoidCallback onSignIn;

  @override
  State<StatusSheet> createState() => _StatusSheetState();
}

class _StatusSheetState extends State<StatusSheet> {
  final _again = FocusNode(debugLabel: 'status-again');
  final _close = FocusNode(debugLabel: 'status-close');

  /// What was asked for last; null for a removal.
  ListStatus? _wanted;
  bool _sending = false;
  DataFailure? _failure;

  @override
  void dispose() {
    _again.dispose();
    _close.dispose();
    super.dispose();
  }

  Future<void> _send(ListStatus? wanted) async {
    if (_sending) return;
    if (wanted == widget.title.entry.status) {
      return Navigator.of(context).pop();
    }
    setState(() {
      _wanted = wanted;
      _sending = true;
    });
    final failure = await (wanted == null
        ? widget.onRemove()
        : widget.onChange(wanted));
    if (!mounted) return;
    if (failure == null) {
      // Not the page below, when the person closed the sheet meanwhile.
      if (ModalRoute.of(context)?.isCurrent ?? false) {
        Navigator.of(context).pop();
      }
      return;
    }
    setState(() {
      _sending = false;
      _failure = failure;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final node = _again.context == null ? _close : _again;
      node.requestFocus();
      Scrollable.ensureVisible(node.context!).ignore();
    });
  }

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final found = listedName(
      widget.title,
      Localizations.localeOf(context).languageCode,
    );
    final failure = _failure;
    final action = failure == null ? null : failureAction(failure);
    final removing = _sending && _wanted == null;
    return ChoiceSheet(
      title: found ?? labels.listGone,
      children: [
        Text(
          progressWord(labels, widget.title, gone: found == null),
          style: theme.textTheme.titleMedium,
        ),
        // Out of the catalog, it can only be taken out.
        if (found != null)
          ArrowGroup(
            label: labels.listStatus,
            count: ListStatus.values.length,
            chosen: widget.title.entry.status.index,
            builder: (context, nodes) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: TiedSpacing.xs,
              children: [
                for (final status in ListStatus.values)
                  _Choice(
                    key: ValueKey('status-${status.name}'),
                    word: statusWord(labels, status),
                    chosen:
                        status ==
                        (_wanted != null && (_sending || failure != null)
                            ? _wanted
                            : widget.title.entry.status),
                    focusNode: nodes[status.index],
                    sending: _sending && status == _wanted,
                    onPressed: () => _send(status),
                  ),
              ],
            ),
          ),
        if (failure != null) ...[
          NoteBox(
            child: Semantics(
              liveRegion: true,
              child: DefaultTextStyle.merge(
                style: theme.textTheme.titleMedium,
                // Changes while it sends, so that a second failure is read
                // out too, and the button below keeps the focus.
                child: _sending
                    ? ButtonStatus(labels.sessionSaving)
                    : Text(
                        _wanted == null
                            ? labels.listNotRemoved
                            : labels.listNotChanged,
                      ),
              ),
            ),
          ),
          if (action != FailureAction.leave)
            TiedFocusRing(
              child: FilledButton(
                key: const ValueKey('status-again'),
                focusNode: _again,
                onPressed: action == FailureAction.signIn
                    ? () {
                        Navigator.of(context).pop();
                        widget.onSignIn();
                      }
                    : () => _send(_wanted),
                child: Text(
                  action == FailureAction.signIn
                      ? labels.errorSignInAgain
                      : labels.loadErrorRetry,
                ),
              ),
            ),
        ],
        TiedFocusRing(
          child: OutlinedButton(
            key: const ValueKey('status-remove'),
            // Still pressable while it sends, so that it keeps the focus.
            onPressed: () => _send(null),
            child: removing
                ? ButtonStatus(labels.sessionSaving)
                : Text(labels.listRemove, textAlign: TextAlign.center),
          ),
        ),
        TiedFocusRing(
          child: TextButton(
            focusNode: _close,
            style: TextButton.styleFrom(
              minimumSize: const Size.fromHeight(TiedSizes.button),
            ),
            onPressed: () => Navigator.of(context).pop(),
            child: Text(labels.sheetClose),
          ),
        ),
      ],
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    super.key,
    required this.word,
    required this.chosen,
    required this.focusNode,
    required this.sending,
    required this.onPressed,
  });

  final String word;
  final bool chosen;
  final FocusNode focusNode;
  final bool sending;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = TiedTheme.of(context).palette;
    final ink = chosen ? palette.onAccent : palette.onSurface;
    return MergeSemantics(
      child: Semantics(
        inMutuallyExclusiveGroup: true,
        checked: chosen,
        child: TiedFocusRing(
          child: TextButton(
            focusNode: focusNode,
            style: TextButton.styleFrom(
              alignment: AlignmentDirectional.centerStart,
              minimumSize: const Size.fromHeight(50),
              padding: const EdgeInsets.symmetric(horizontal: TiedSpacing.lg),
              backgroundColor: chosen ? palette.accent : null,
              foregroundColor: ink,
              textStyle: Theme.of(context).textTheme.titleMedium,
            ),
            onPressed: onPressed,
            child: Row(
              spacing: 14,
              children: [
                Container(
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: chosen ? ink : palette.onSurfaceMuted,
                      width: chosen ? 6 : TiedSizes.stateOutline,
                    ),
                  ),
                ),
                Flexible(
                  child: sending
                      ? ButtonStatus(
                          [
                            word,
                            AppLocalizations.of(context).sessionSaving,
                          ].join(AppLocalizations.of(context).listSeparator),
                        )
                      : Text(word),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
