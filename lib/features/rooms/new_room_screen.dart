import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/screens/placeholder_screen.dart' show BackLink, PageHeading;
import '../../components/big_form.dart';
import '../../components/state_views.dart';
import '../../data/profile_repository.dart' show cleanDisplayName;
import '../../data/repository_providers.dart';
import '../../data/rooms_repository.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/failure_text.dart';
import '../../session/name_gate.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';
import '../auth/sign_in_layout.dart';
import 'room_draft.dart';
import 'room_motion.dart';

/// Whatever way the form is left: what was typed is forgotten, and the list
/// is read again, since a room may exist whose answer never came (#16).
void leaveNewRoom(BuildContext context) {
  ProviderScope.containerOf(context, listen: false).read(roomDraftProvider)
    ..left()
    ..refreshList();
}

/// Creates a room from its name (#16).
class NewRoomScreen extends ConsumerStatefulWidget {
  const NewRoomScreen({
    super.key,
    required this.onRooms,
    required this.onRoom,
    required this.onNameNeeded,
  });

  final VoidCallback onRooms;

  /// Opens the room that was created.
  final ValueChanged<String> onRoom;

  /// Asks for the display name the server misses, then comes back here.
  final VoidCallback onNameNeeded;

  @override
  ConsumerState<NewRoomScreen> createState() => _NewRoomScreenState();
}

enum _Problem { empty, tooLong }

class _NewRoomScreenState extends ConsumerState<NewRoomScreen>
    with TickerProviderStateMixin {
  // Keeps the text when the window goes from one pane to two.
  final _form = GlobalKey();
  late final RoomDraft _draft = ref.read(roomDraftProvider);
  late final _motion = NewRoomMotion(this);
  late final _text = TextEditingController(text: _draft.name);
  final _focus = FocusNode();
  final _buttonFocus = FocusNode();
  _Problem? _problem;
  Object? _failure;
  bool _busy = false;
  bool _done = false;

  bool get _exists => switch (_failure) {
    RoomRefused(refusal: RoomRefusal.alreadyCreated) => true,
    _ => false,
  };

  @override
  void initState() {
    super.initState();
    _motion.typed(_draft.name);
    // On a phone the keyboard would cover the page before it is seen. Not
    // `autofocus`: it gives way to a field of the page before this one.
    if (defaultTargetPlatform
        case != TargetPlatform.android && != TargetPlatform.iOS) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focus.requestFocus();
      });
    }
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
    _motion.dispose();
    _text.dispose();
    _focus.dispose();
    _buttonFocus.dispose();
    super.dispose();
  }

  void _onTyped(String text) {
    _draft.name = text;
    _motion.typed(text);
    if (_problem != null) setState(() => _problem = null);
  }

  Future<void> _create() async {
    if (_busy || _exists) return;
    final name = cleanDisplayName(_text.text);
    final problem = name == null
        ? _Problem.empty
        : name.runes.length > roomNameLimit
        ? _Problem.tooLong
        : null;
    setState(() {
      _problem = problem;
      _failure = null;
      _busy = problem == null;
    });
    if (problem != null) {
      // Once the error is drawn: on the web, with the accessibility tree on,
      // a field taken back in the same frame stops receiving what is typed.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focus.requestFocus();
      });
      return;
    }
    try {
      final room = await ref
          .read(roomsRepositoryProvider)
          .createRoom(name: name!, requestKey: _draft.requestKey);
      if (!mounted) return _draft.refreshList();
      setState(() => _done = true);
      // The page is left at once: the button alone might not be read.
      SemanticsService.sendAnnouncement(
        View.of(context),
        AppLocalizations.of(context).roomCreated,
        Directionality.of(context),
      ).ignore();
      await _motion.created();
      if (mounted) widget.onRoom(room.id);
    } on Object catch (error) {
      if (!mounted) return _draft.refreshList();
      if (error is RoomRefused &&
          error.refusal == RoomRefusal.displayNameRequired &&
          await _askForName()) {
        return;
      }
      if (!mounted) return;
      setState(() {
        _busy = false;
        _failure = error;
      });
      // Working, the button could not keep the focus.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) (_exists ? _focus : _buttonFocus).requestFocus();
      });
      _motion.refused();
    }
  }

  /// The app could not read earlier that there is no display name.
  Future<bool> _askForName() async {
    final gate = ref.read(nameGateProvider);
    await gate.load();
    // With a name the router would come straight back here.
    if (!mounted || gate.state == NameState.present) return false;
    _draft.keep = true;
    widget.onNameNeeded();
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    return SignInLayout(
      knot: _motion,
      back: BackLink(
        label: labels.shellBackLink(labels.shellRooms),
        semanticsLabel: labels.shellBackToRooms,
        color: TiedTheme.of(context).palette.onAccent,
        onTap: widget.onRooms,
      ),
      form: KeyedSubtree(key: _form, child: _build(context, labels)),
    );
  }

  Widget _build(BuildContext context, AppLocalizations labels) {
    final theme = Theme.of(context);
    final failure = _failure;
    final action = failure == null || _exists ? null : failureAction(failure);
    final problem = switch (_problem) {
      null => null,
      _Problem.empty => labels.roomNameEmpty,
      _Problem.tooLong => labels.nameErrorTooLong(roomNameLimit),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        PageHeading(title: labels.roomNewTitle),
        const SizedBox(height: TiedSpacing.xl),
        BigFieldLabel(labels.roomNameLabel),
        Semantics(
          label: labels.roomNameLabel,
          validationResult: problem == null
              ? SemanticsValidationResult.none
              : SemanticsValidationResult.invalid,
          child: TextField(
            key: const ValueKey('room-name-field'),
            controller: _text,
            focusNode: _focus,
            // Not `enabled`: a disabled field drops the focus and the keyboard.
            readOnly: _busy || _exists,
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.done,
            style: theme.textTheme.bodyLarge?.copyWith(fontSize: 18),
            decoration: InputDecoration(
              contentPadding: const EdgeInsets.all(20),
              // Announced when it appears: the field's own error text is not.
              error: problem == null
                  ? null
                  : Semantics(
                      liveRegion: true,
                      child: Text(
                        problem,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
                    ),
            ),
            onChanged: _onTyped,
            // Keeps the focus: the default drops it.
            onEditingComplete: () {},
            onSubmitted: (_) => _create(),
          ),
        ),
        const SizedBox(height: TiedSpacing.lg),
        if (_exists)
          StateCard(
            title: labels.roomExistsTitle,
            message: labels.roomExistsBody,
            actionLabel: labels.noAccessAction,
            onAction: widget.onRooms,
          )
        else ...[
          if (failure != null) ...[
            StateCard(
              title: labels.errorNotSavedTitle,
              message: failureText(labels, failure),
              actionLabel: action == FailureAction.signIn
                  ? labels.errorSignInAgain
                  : null,
              onAction: action == FailureAction.signIn
                  ? () => ref.read(authClientProvider).signOut()
                  : null,
            ),
            const SizedBox(height: TiedSpacing.lg),
          ],
          SizedBox(
            width: double.infinity,
            child: TiedFocusRing(
              child: FilledButton(
                key: const ValueKey('room-create'),
                focusNode: _buttonFocus,
                style: bigButtonStyle(theme, working: _busy),
                onPressed: _busy ? null : _create,
                child: _done
                    ? ButtonStatus(labels.roomCreated, done: true)
                    : _busy
                    ? ButtonStatus(labels.roomCreating)
                    : Text(
                        action == FailureAction.retry
                            ? labels.loadErrorRetry
                            : labels.roomCreateAction,
                      ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
