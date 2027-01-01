import 'dart:math' as math;

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart' show LengthLimitingTextInputFormatter;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../components/big_form.dart' show ButtonStatus, bigButtonStyle;
import '../../components/episode_range_label.dart';
import '../../components/large_title.dart';
import '../../components/member_avatars.dart';
import '../../components/state_views.dart';
import '../../components/tied_knot.dart';
import '../../components/waiting_card.dart';
import '../../data/data_errors.dart';
import '../../data/episode_ranges.dart';
import '../../data/join_requests_repository.dart';
import '../../data/playlist_repository.dart';
import '../../data/repository_providers.dart';
import '../../data/resumes_repository.dart';
import '../../data/sessions_repository.dart' show CatchUp;
import '../../l10n/app_localizations.dart';
import '../../l10n/episode_format.dart';
import '../../l10n/failure_text.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';
import '../appearance/preview_widgets.dart' show PreviewPill;
import '../auth/sign_in_motion.dart' show SignInMotion;
import '../rooms/paste_link.dart';
import '../rooms/room_playlist.dart' show NoteBox;
import '../rooms/room_provider.dart';
import '../search/title_search_screen.dart' show searchMaxLength;
import '../solo/catch_up_provider.dart';
import 'home_provider.dart';

/// The Home tab (#22): what to resume first, alone or in a room, then what
/// else is in progress.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({
    super.key,
    required this.onRoom,
    required this.onRoomSession,
    required this.onTitle,
    required this.onWatched,
    required this.onCatchUp,
    required this.onSearch,
    required this.onCreate,
    required this.onRequest,
    required this.onInvitation,
    required this.onSignIn,
  });

  final ValueChanged<String> onRoom;

  /// Confirming what the room watched (#47).
  final ValueChanged<String> onRoomSession;
  final ValueChanged<String> onTitle;

  /// Recording what was watched alone (#49).
  final ValueChanged<String> onWatched;

  /// Catching up a gap (#24): the room, and the viewing the gap belongs to.
  final void Function(String roomId, String cycleId) onCatchUp;

  /// Opens the search, for the words written here or for none.
  final ValueChanged<String?> onSearch;
  final VoidCallback onCreate;

  /// Opens a request that waits (#17).
  final ValueChanged<String> onRequest;

  /// Opens the invitation of the link that was pasted, by its token.
  final ValueChanged<String> onInvitation;
  final VoidCallback onSignIn;

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

/// What a line under the first card says, and what its button does.
typedef _Note = ({String text, String? action, VoidCallback? onAction});

class _HomeScreenState extends ConsumerState<HomeScreen>
    with TickerProviderStateMixin {
  /// How many titles are under the first one before « Tout voir ».
  static const _few = 3;

  late final AppLifecycleListener _lifecycle;

  /// One for the main button, whatever it says: the focus stays on it.
  final _main = FocusNode(debugLabel: 'home-main');

  /// The title of a page without a main button.
  final _head = FocusNode(debugLabel: 'home-head', skipTraversal: true);
  final _firstNew = FocusNode(debugLabel: 'home-first-new');

  /// The row that has [_firstNew]: the rows can change places at any read.
  String? _firstNewId;
  final _query = TextEditingController();
  final _queryFocus = FocusNode(debugLabel: 'home-query');
  bool _all = false;
  bool _starting = false;
  _Note? _note;
  bool? _visible;

  /// The strands coming down, then the rings of the knot being tied.
  late final _tie = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );

  /// How far the ribbon of the title goes.
  late final _rope = AnimationController(vsync: this);

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _readAgain);
    _query.addListener(() => setState(() {}));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The page stays alive behind the other tabs: read again on the way back.
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible && _visible == false) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _readAgain());
    }
    _visible = visible;
    if (_tie.isDismissed) {
      _still ? _tie.value = 1 : _tie.forward().ignore();
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _main.dispose();
    _head.dispose();
    _firstNew.dispose();
    _query.dispose();
    _queryFocus.dispose();
    _tie.dispose();
    _rope.dispose();
    super.dispose();
  }

  AppLocalizations get _labels => AppLocalizations.of(context);

  bool get _still =>
      MediaQuery.disableAnimationsOf(context) ||
      MediaQuery.reduceMotionOf(context);

  void _readAgain() {
    if (!mounted) return;
    ref
      ..invalidate(myJoinRequestsProvider)
      ..invalidate(catchUpsProvider)
      ..invalidate(homeProvider);
  }

  Future<void> _refresh() async {
    _readAgain();
    try {
      await ref.read(homeProvider.future);
    } on Object {
      // The page says it.
    }
  }

  /// Reads again from a button that goes away: the focus goes to what stays.
  Future<void> _retry() async {
    _aim();
    await _refresh();
    if (!mounted) return;
    if (ref.read(homeProvider).value?.cards.isEmpty ?? false) {
      try {
        await ref.read(myJoinRequestsProvider.future);
      } on Object {
        // The page says it.
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _keepFocus());
  }

  /// Only when it was lost: not from where the person has gone since.
  void _keepFocus() {
    final now = FocusManager.instance.primaryFocus;
    if (mounted && (now == null || now is FocusScopeNode)) _aim();
  }

  void _aim() =>
      ((_main.context?.mounted ?? false) ? _main : _head).requestFocus();

  void _say(String words) => SemanticsService.sendAnnouncement(
    View.of(context),
    words,
    Directionality.of(context),
  ).ignore();

  // Words ---------------------------------------------------------------------

  String _name(HomeView view, String workId) =>
      view.works[workId]?.titles.shown(
        Localizations.localeOf(context).languageCode,
      ) ??
      _labels.titleUnknown;

  String _headline(HomeView view, Resume card) => switch (card.workId) {
    null => _labels.currentNone,
    final work when card.state == TitleState.finished =>
      _labels.currentFinished(_name(view, work)),
    final work => _name(view, work),
  };

  /// The next episode, or null when there is none to say: a film, or a title
  /// not known to be one or not at its first episode.
  static int? _episode(HomeView view, Resume card) {
    final work = view.works[card.workId];
    final resume = card.resume;
    return card.state != TitleState.toWatch ||
            resume == null ||
            (work?.film ?? resume == 1)
        ? null
        : resume;
  }

  static bool _film(HomeView view, Resume card) =>
      card.state == TitleState.toWatch &&
      (view.works[card.workId]?.film ?? false);

  String? _pill(HomeView view, Resume card) => card.state == TitleState.upToDate
      ? _labels.currentUpToDate
      : switch (_episode(view, card)) {
          null => null,
          final n => _labels.resumePoint(n) ?? _labels.titleEpisode(n),
        };

  /// A card in one sentence: the title, where it is, and what it opens.
  String _spoken(HomeView view, Resume card) => [
    _headline(view, card),
    if (_film(view, card))
      _labels.searchFilm
    else if (card.state == TitleState.upToDate)
      _labels.currentUpToDate
    else if (_episode(view, card) case final n?)
      _labels.titleEpisode(n),
    switch (card.room) {
      null => _labels.homeSolo,
      final room => _labels.homeRoomSpoken(room.name),
    },
    ?_why(card, aloud: true),
  ].join(_labels.listSeparator);

  /// Why to come back to it, or null (#23). [aloud], without the cut ribbon,
  /// how long it has been says since what.
  String? _why(Resume card, {bool aloud = false}) => switch (card) {
    Resume(:final newEpisodes?) => _labels.homeNewEpisodes(newEpisodes),
    // The server says it from three weeks on, whatever this clock says.
    Resume(:final quietSince?) =>
      (aloud ? _labels.homeWeeksAgoSpoken : _labels.homeWeeksAgo)(
        math.max(3, DateTime.now().difference(quietSince).inDays ~/ 7),
      ),
    _ => null,
  };

  // Acting --------------------------------------------------------------------

  static String _idOf(Resume card) => '${card.room?.id}/${card.workId}';

  /// What has the focus may leave with the read that has just come.
  void _holdFocus() {
    final at = FocusManager.instance.primaryFocus;
    if (at is! FocusScopeNode &&
        at?.context?.findAncestorStateOfType<_HomeScreenState>() == this) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _keepFocus());
    }
  }

  void _onRead(AsyncValue<HomeView>? before, AsyncValue<HomeView> now) {
    if (now.isLoading) return;
    _holdFocus();
    // What is shown here is not a live region: it is announced once.
    if (now.hasError) {
      // A start says how it went itself.
      if (!_starting) {
        _say(now.hasValue ? _labels.homeStale : _labels.homeLoadError);
      }
      return;
    }
    final view = now.requireValue;
    final first = view.cards.firstOrNull;
    if (!_starting) _note = null;
    final old = before?.value;
    if (old == null) return;
    if (first == null) {
      if (old.cards.isNotEmpty) {
        _say(view.fresh ? _labels.homeHello : _labels.homeNothing);
      }
      return;
    }
    if (old.cards.isNotEmpty && _idOf(old.cards.first) == _idOf(first)) return;
    _say(_spoken(view, first));
    if (!_still) _tie.forward(from: 0).ignore();
  }

  void _open(Resume card) {
    final room = card.room;
    room == null ? widget.onTitle(card.workId!) : widget.onRoom(room.id);
  }

  void _showAll() {
    final fourth = ref
        .read(homeProvider)
        .value
        ?.cards
        .elementAtOrNull(1 + _few);
    setState(() {
      _all = true;
      _firstNewId = fourth == null ? null : _idOf(fourth);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = _firstNew.context;
      if (!mounted || row == null) return;
      _firstNew.requestFocus();
      // The screen reader too: the button it was on is gone.
      row.findRenderObject()?.sendSemanticsEvent(const FocusSemanticEvent());
      Scrollable.ensureVisible(
        row,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
  }

  /// Starts [next], and no other title: when it can no longer be, the page
  /// reads again and says so.
  Future<void> _start(
    String room,
    ({String entryId, String workId}) next,
  ) async {
    // A second tap while the first is under way sends nothing more.
    if (_starting) return;
    setState(() {
      _starting = true;
      _note = null;
    });
    final readRooms = ref.read(readRoomsAgainProvider);
    final readPlaylist = ref.read(readPlaylistAgainProvider);
    DataFailure? failure;
    try {
      await ref.read(playlistRepositoryProvider).start(room, next.entryId);
    } on DataFailure catch (error) {
      failure = error;
    }
    readRooms();
    readPlaylist(room);
    if (!mounted) return;
    await _refresh();
    if (!mounted) return;
    // After a lost answer, the page tells whether it has started.
    final started =
        ref
            .read(homeProvider)
            .value
            ?.cards
            .any((c) => c.room?.id == room && c.workId == next.workId) ??
        false;
    setState(() {
      _starting = false;
      _note = switch (failure) {
        null => null,
        PlaylistRefused() => (
          text: _labels.playlistNotPossible,
          action: null,
          onAction: null,
        ),
        _ when started => null,
        final failure => switch (failureAction(failure)) {
          FailureAction.signIn => (
            text: _labels.currentNotStarted,
            action: _labels.errorSignInAgain,
            onAction: widget.onSignIn,
          ),
          _ => (
            text: _labels.currentNotStarted,
            action: _labels.loadErrorRetry,
            onAction: () {
              // This button goes away.
              _main.requestFocus();
              _start(room, next);
            },
          ),
        },
      };
    });
    if (_note case final note?) {
      _main.requestFocus();
      _say(note.text);
    }
  }

  void _search() {
    final text = _query.text.trim();
    text.isEmpty ? _queryFocus.requestFocus() : widget.onSearch(text);
  }

  // Building ------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    ref
      ..listen(homeProvider, _onRead)
      // The gaps come before the names of the cards: "Rattraper" leaves first.
      ..listen(catchUpsProvider, (_, now) {
        if (!now.isLoading) _holdFocus();
      });
    final state = ref.watch(homeProvider);
    final view = state.value;
    final first = view?.cards.firstOrNull;
    // Only when there is nothing to resume: otherwise it is on the rooms list.
    final asked = view != null && first == null
        ? ref.watch(myJoinRequestsProvider)
        : null;
    final waiting = asked != null && !asked.hasValue && !asked.hasError;
    final fresh = !waiting && first == null && (view?.fresh ?? false);
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = math.max(
          1.0,
          MediaQuery.textScalerOf(context).scale(16) / 16,
        );
        final wide = constraints.maxWidth / scale >= 720;
        final panelWidth = wide
            ? math.min(520.0, constraints.maxWidth * 0.42)
            : constraints.maxWidth;
        final edge = wide
            ? (constraints.maxWidth / 16)
                  .clamp(TiedSpacing.xl, 80.0)
                  .roundToDouble()
            : constraints.maxWidth < 360
            ? TiedSpacing.lg
            : TiedSpacing.xl;
        final layout = (
          edge: edge,
          room:
              (wide
                  ? constraints.maxWidth - panelWidth
                  : constraints.maxWidth) -
              2 * edge,
          wide: wide,
          large: scale > 1.3,
        );
        final children = view == null || waiting
            ? _unread(state, layout)
            : first == null
            ? _nothing(view, asked!, layout)
            : _cards(view, first, layout);
        final panel = _Panel(
          tie: _tie,
          rope: _rope,
          to: _ribbon(view, first, fresh: fresh),
          still: _still,
          people: first?.room?.memberCount ?? 1,
          word: first == null ? null : _episode(view!, first)?.toString(),
        );
        final body = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: TiedSpacing.md,
          children: children,
        );
        return wide
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(width: panelWidth, child: panel),
                  Expanded(
                    child: RefreshIndicator(
                      onRefresh: _refresh,
                      child: LayoutBuilder(
                        builder: (context, side) => SingleChildScrollView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.symmetric(
                            vertical: 2 * TiedSpacing.xl,
                          ),
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              minHeight: math.max(
                                0,
                                side.maxHeight - 4 * TiedSpacing.xl,
                              ),
                            ),
                            child: Center(child: body),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              )
            : RefreshIndicator(
                onRefresh: _refresh,
                child: SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        height: constraints.maxWidth < 360
                            ? 150
                            : layout.large
                            ? 170
                            : 230,
                        child: panel,
                      ),
                      Padding(
                        padding: const EdgeInsets.only(
                          top: 18,
                          bottom: TiedSpacing.xl,
                        ),
                        child: body,
                      ),
                    ],
                  ),
                ),
              );
      },
    );
  }

  double _ribbon(HomeView? view, Resume? first, {required bool fresh}) => fresh
      // It comes nearer as they write.
      ? math.min(1, _query.text.trim().characters.length / 8)
      : first?.workId != null && first?.state != TitleState.finished
      ? 1
      : 0;

  Widget _in(_Layout layout, Widget child) => Padding(
    key: child.key == null ? null : ValueKey(('in', child.key)),
    padding: EdgeInsets.symmetric(horizontal: layout.edge),
    child: child,
  );

  Widget _title(String text, _Layout layout) => LargeTitle(
    text,
    room: layout.room - 2,
    style: layout.wide ? Theme.of(context).textTheme.displayLarge : null,
  );

  /// Keeps the main button, and its focus, when Rattraper comes or goes
  /// beside it and the row around it changes (#24).
  final _mainSlot = GlobalKey(debugLabel: 'home-main');
  final _catchUpSlot = GlobalKey(debugLabel: 'home-catch-up');

  Widget _button(String label, VoidCallback onPressed, {bool working = false}) {
    return KeyedSubtree(
      key: _mainSlot,
      child: _ring(label, onPressed, working),
    );
  }

  Widget _ring(String label, VoidCallback onPressed, bool working) {
    return TiedFocusRing(
      key: const ValueKey('home-main-ring'),
      child: FilledButton(
        key: const ValueKey('home-main'),
        focusNode: _main,
        style: bigButtonStyle(Theme.of(context)),
        // Still pressable while it works, so that it keeps the focus.
        onPressed: onPressed,
        child: working
            ? ButtonStatus(label)
            : Text(label, textAlign: TextAlign.center),
      ),
    );
  }

  /// Nothing was ever read: being read, or not possible.
  List<Widget> _unread(AsyncValue<HomeView> state, _Layout layout) {
    if (!state.hasError) {
      return [
        _in(
          layout,
          DefaultTextStyle.merge(
            style: Theme.of(context).textTheme.titleMedium,
            child: ButtonStatus(_labels.loadingLabel),
          ),
        ),
      ];
    }
    final signIn = failureAction(state.error!) == FailureAction.signIn;
    return [
      _in(layout, _title(_labels.homeLoadError, layout)),
      _in(
        layout,
        _button(
          state.isLoading
              ? _labels.loadingLabel
              : signIn
              ? _labels.errorSignInAgain
              : _labels.loadErrorRetry,
          signIn ? widget.onSignIn : _retry,
          working: state.isLoading,
        ),
      ),
    ];
  }

  /// Nothing to resume. What waits for an answer is said first.
  List<Widget> _nothing(
    HomeView view,
    AsyncValue<List<MyJoinRequest>> asked,
    _Layout layout,
  ) => [
    if (asked.hasError && !asked.isLoading)
      _in(
        layout,
        StateCard(
          title: _labels.waitLoadError,
          message: failureText(_labels, asked.error!),
          actionLabel: _labels.loadErrorRetry,
          onAction: () => ref.invalidate(myJoinRequestsProvider),
        ),
      ),
    for (final request in asked.value ?? const <MyJoinRequest>[])
      _in(
        layout,
        WaitingCard(
          request: request,
          onTap: () => widget.onRequest(request.id),
        ),
      ),
    _in(
      layout,
      Focus(
        focusNode: _head,
        child: _title(
          view.fresh ? _labels.homeHello : _labels.homeNothing,
          layout,
        ),
      ),
    ),
    ..._stale(layout),
    if (view.fresh) ...[
      _in(layout, _field()),
      _in(
        layout,
        TiedFocusRing(
          child: OutlinedButton(
            key: const ValueKey('home-create'),
            onPressed: widget.onCreate,
            child: Text(_labels.roomCreate, textAlign: TextAlign.center),
          ),
        ),
      ),
      _in(layout, PasteLinkButton(onInvitation: widget.onInvitation)),
    ] else
      _in(layout, _button(_labels.searchTitle, () => widget.onSearch(null))),
  ];

  /// The button is beside the field, in the same outline: inside the field, it
  /// would be under it for a screen reader (#10).
  Widget _field() {
    final palette = TiedTheme.of(context).palette;
    return TiedFocusRing(
      child: ListenableBuilder(
        listenable: _queryFocus,
        builder: (context, field) => DecoratedBox(
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: BorderRadius.circular(TiedRadii.control),
            border: Border.all(
              color: _queryFocus.hasFocus
                  ? palette.accent
                  : palette.onSurfaceMuted,
              width: TiedSizes.stateOutline,
            ),
          ),
          child: field,
        ),
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                // Its own node: without it the field covers the button for a
                // screen reader (#10).
                container: true,
                child: TextField(
                  key: const ValueKey('home-query'),
                  controller: _query,
                  focusNode: _queryFocus,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _search(),
                  inputFormatters: [
                    LengthLimitingTextInputFormatter(searchMaxLength),
                  ],
                  decoration: InputDecoration(
                    labelText: _labels.searchTitle,
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: TiedSpacing.lg,
                      vertical: TiedSpacing.sm,
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(TiedSpacing.xs),
              child: TiedFocusRing(
                child: IconButton.filled(
                  key: const ValueKey('home-search'),
                  constraints: const BoxConstraints.tightFor(
                    width: 48,
                    height: 48,
                  ),
                  style: IconButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.primary,
                    foregroundColor: Theme.of(context).colorScheme.onPrimary,
                  ),
                  onPressed: _search,
                  icon: Icon(Icons.search, semanticLabel: _labels.homeSearch),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The cards on screen are those of an earlier read.
  List<Widget> _stale(_Layout layout) {
    final state = ref.watch(homeProvider);
    if (!state.hasError || state.isLoading || _note != null) return const [];
    final signIn = failureAction(state.error!) == FailureAction.signIn;
    return [
      _in(
        layout,
        _NoteLine((
          text: _labels.homeStale,
          action: signIn ? _labels.errorSignInAgain : _labels.loadErrorRetry,
          onAction: signIn ? widget.onSignIn : _retry,
        )),
      ),
    ];
  }

  List<Widget> _cards(HomeView view, Resume first, _Layout layout) {
    final rows = view.cards.skip(1).toList();
    final shown = _all ? rows : rows.take(_few).toList();
    final theme = Theme.of(context);
    final room = first.room;
    final headline = _headline(view, first);
    final next = canStartAfter(first.state) ? first.next : null;
    final (String label, VoidCallback onPressed) = switch (first) {
      _ when _starting => (_labels.currentStarting, () {}),
      Resume(room: null, :final workId!) => (
        _labels.soloWatched,
        () => widget.onWatched(workId),
      ),
      Resume(state: TitleState.toWatch) => (
        _labels.sessionConfirm,
        () => widget.onRoomSession(room!.id),
      ),
      _ when next != null => (
        _labels.currentStart(_name(view, next.workId)),
        () => _start(room!.id, next),
      ),
      _ => (_labels.homeOpenRoom, () => widget.onRoom(room!.id)),
    };
    final pill = _pill(view, first);
    final missed = first.missed;
    final gaps = [
      for (final gap in ref.watch(catchUpsProvider).value ?? const <CatchUp>[])
        if (!gap.dropped) gap,
    ];
    // The first card's gap has its own button; the section lists the others.
    final firstGap = switch ((room, missed.isEmpty ? null : first.workId)) {
      (final room?, final work?) => gapOf(gaps, room.id, work),
      _ => null,
    };
    final names = {
      for (final card in view.cards) ?card.room?.id: card.room?.name,
    };
    final others = [
      for (final gap in gaps)
        // An archived room has no card, and a catch-up there is refused.
        if (gap != firstGap && names[gap.roomId] != null) gap,
    ];
    final faces = view.people.isEmpty
        ? null
        : MemberAvatarStack(
            members: view.people,
            ringColor: theme.colorScheme.surface,
            size: 32,
          );
    return [
      if (room == null)
        _in(
          layout,
          Text(
            _labels.homeSolo.toUpperCase(),
            semanticsLabel: _labels.homeSolo,
            style: theme.textTheme.titleLarge,
          ),
        )
      else
        _in(
          layout,
          Row(
            spacing: TiedSpacing.md,
            children: [
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: _Way(
                    key: const ValueKey('home-open'),
                    label: _labels.homeRoomSpoken(room.name),
                    onTap: () => _open(first),
                    child: Text(
                      room.name.toUpperCase(),
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                ),
              ),
              // Large, they would cut the name inside its words.
              if (!layout.large) ?faces,
            ],
          ),
        ),
      if (layout.large && faces != null)
        _in(
          layout,
          Align(alignment: AlignmentDirectional.centerStart, child: faces),
        ),
      _in(
        layout,
        room == null
            ? _Way(
                key: const ValueKey('home-open'),
                label: headline,
                header: true,
                onTap: () => _open(first),
                child: _title(headline, (
                  edge: layout.edge,
                  // The mark after it.
                  room: layout.room - 24 - TiedSpacing.xs,
                  wide: layout.wide,
                  large: layout.large,
                )),
              )
            : _title(headline, layout),
      ),
      if (pill != null)
        _in(
          layout,
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Semantics(
              label: pill,
              excludeSemantics: true,
              child: PreviewPill(label: pill),
            ),
          ),
        ),
      if (_why(first) case final why?)
        _in(
          layout,
          _Signal(
            why,
            spoken: _why(first, aloud: true),
            fresh: first.newEpisodes != null,
            main: true,
          ),
        ),
      if (missed.isNotEmpty)
        _in(
          layout,
          // Long, the numbers say nothing at a glance; the room has them.
          contiguousRanges(missed.toSet()).length > 2
              ? Text(
                  _labels.homeCatchUpCount(missed.length),
                  style: theme.textTheme.bodyLarge,
                )
              : EpisodeRangeLabel(
                  episodes: missed,
                  wrap: _labels.forYouCatchUp,
                  style: theme.textTheme.bodyLarge,
                ),
        ),
      ..._stale(layout),
      if (_note case final note?) _in(layout, _NoteLine(note)),
      _in(layout, switch ((room, missed.isEmpty ? null : first.workId)) {
        // The gap as the server has it now: its viewing goes with the tap.
        (final room?, _?) when !_starting => switch (firstGap) {
          final gap? => () {
            final catchUp = TiedFocusRing(
              key: _catchUpSlot,
              child: OutlinedButton(
                key: const ValueKey('home-catch-up'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 64),
                  textStyle: theme.textTheme.titleMedium?.copyWith(
                    fontSize: 18,
                  ),
                ),
                onPressed: () => widget.onCatchUp(room.id, gap.cycleId),
                child: Text(_labels.catchUpAction),
              ),
            );
            // Side by side as drawn; large, one under the other.
            return layout.large
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: TiedSpacing.sm,
                    children: [_button(label, onPressed), catchUp],
                  )
                : Row(
                    spacing: TiedSpacing.sm,
                    children: [
                      Expanded(child: _button(label, onPressed)),
                      catchUp,
                    ],
                  );
          }(),
          null => _button(label, onPressed),
        },
        _ => _button(label, onPressed, working: _starting),
      }),
      if (rows.isNotEmpty) ...[
        const SizedBox(height: TiedSpacing.xs),
        _in(
          layout,
          Semantics(
            header: true,
            child: Text(
              _labels.homeAlso.toUpperCase(),
              semanticsLabel: _labels.homeAlso,
              style: theme.textTheme.titleLarge,
            ),
          ),
        ),
        for (final card in shown)
          Padding(
            key: ValueKey('home-row-${_idOf(card)}'),
            padding: EdgeInsetsDirectional.only(
              start: layout.wide ? layout.edge : 0,
              end: layout.edge,
            ),
            child: _ResumeRow(
              mark: _film(view, card)
                  ? _labels.searchFilm
                  : card.state == TitleState.upToDate
                  ? _labels.currentUpToDate
                  : switch (_episode(view, card)) {
                      null => null,
                      final n => _labels.homeEpisodeShort(n),
                    },
              title: _headline(view, card),
              place: card.room?.name ?? _labels.homeSolo,
              spoken: _spoken(view, card),
              signal: switch (_why(card)) {
                final why? => _Signal(why, fresh: card.newEpisodes != null),
                null => null,
              },
              people: card.room?.memberCount ?? 1,
              start: layout.wide ? 20 : layout.edge,
              large: layout.large,
              focusNode: _idOf(card) == _firstNewId ? _firstNew : null,
              onTap: () => _open(card),
            ),
          ),
        if (shown.length < rows.length)
          _in(
            layout,
            TiedFocusRing(
              child: OutlinedButton(
                key: const ValueKey('home-all'),
                onPressed: _showAll,
                child: Text(_labels.homeAll),
              ),
            ),
          ),
      ],
      if (others.isNotEmpty) ...[
        const SizedBox(height: TiedSpacing.xs),
        _in(
          layout,
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 3,
            children: [
              Semantics(
                header: true,
                child: Text(
                  _labels.vocabCatchUp.toUpperCase(),
                  semanticsLabel: _labels.vocabCatchUp,
                  style: theme.textTheme.titleLarge,
                ),
              ),
              Text(
                _labels.catchUpLeaves,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: TiedTheme.of(context).palette.onSurfaceMuted,
                ),
              ),
            ],
          ),
        ),
        for (final gap in others)
          Padding(
            key: ValueKey('home-gap-${gap.roomId}-${gap.cycleId}'),
            padding: EdgeInsetsDirectional.only(
              start: layout.wide ? layout.edge : 0,
              end: layout.edge,
            ),
            child: _ResumeRow(
              mark: _whole(gap.episodes),
              title: _name(view, gap.titleId),
              place: names[gap.roomId]!,
              spoken: _labels.catchUpRowSpoken(
                gap.episodes.length,
                _name(view, gap.titleId),
                _labels.episodeNumbersSpoken(gap.episodes),
                names[gap.roomId]!,
              ),
              people: null,
              start: layout.wide ? 20 : layout.edge,
              large: layout.large,
              focusNode: null,
              onTap: () => widget.onCatchUp(gap.roomId, gap.cycleId),
            ),
          ),
      ],
    ];
  }

  /// [episodes] in words, each range kept on one line: "6 à 9" never breaks.
  String _whole(Iterable<int> episodes) => _labels.listOf([
    for (final range in contiguousRanges(episodes.toSet()))
      _labels.episodeSpan(range.first, range.last).replaceAll(' ', '\u00a0'),
  ]);
}

/// The margins of the page, the width between them, whether the ribbon is on
/// the left, and whether the text is large.
typedef _Layout = ({double edge, double room, bool wide, bool large});

/// The knot of the first card: one strand for each person of the room, and
/// the ribbon of its title, with the episode on it.
class _Panel extends StatefulWidget {
  const _Panel({
    required this.tie,
    required this.rope,
    required this.to,
    required this.still,
    required this.people,
    required this.word,
  });

  final AnimationController tie;
  final AnimationController rope;

  /// How far the ribbon goes, from 0 to 1.
  final double to;
  final bool still;
  final int people;
  final String? word;

  @override
  State<_Panel> createState() => _PanelState();
}

class _PanelState extends State<_Panel> {
  @override
  void initState() {
    super.initState();
    _pull();
  }

  @override
  void didUpdateWidget(_Panel old) {
    super.didUpdateWidget(old);
    if (old.to != widget.to) _pull();
  }

  void _pull() => widget.still
      ? widget.rope.value = widget.to
      : widget.rope
            .animateTo(
              widget.to,
              duration: const Duration(milliseconds: 700),
              curve: Curves.easeOutCubic,
            )
            .ignore();

  /// More strands than this are too thin to be told apart.
  static const _most = 10;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: ListenableBuilder(
      listenable: Listenable.merge([widget.tie, widget.rope]),
      builder: (context, _) {
        final t = widget.tie.value;
        final ring = ((t - 0.44) / 0.56).clamp(0.0, 1.0);
        final people = widget.people.clamp(1, _most);
        return TiedKnot(
          pose: AlwaysStoppedAnimation(
            KnotPose(
              vertical: Curves.easeOutCubic.transform((t / 0.56).clamp(0, 1)),
              horizontal: widget.rope.value,
              people: people,
              slots: people.toDouble(),
              word: widget.word,
              rings: widget.word == null
                  ? const []
                  : [
                      ...SignInMotion.ring((ring / 0.75).clamp(0, 1), width: 9),
                      ...SignInMotion.ring(
                        ((ring - 0.25) / 0.75).clamp(0, 1),
                        width: 9,
                      ),
                    ],
            ),
          ),
        );
      },
    ),
  );
}

/// Words that open something, with the mark that says so.
class _Way extends StatelessWidget {
  const _Way({
    super.key,
    required this.label,
    required this.onTap,
    required this.child,
    this.header = false,
  });

  final String label;
  final VoidCallback onTap;
  final Widget child;
  final bool header;

  @override
  Widget build(BuildContext context) => TiedFocusRing(
    // The focus of the ink well is read with the words.
    child: MergeSemantics(
      child: InkWell(
        borderRadius: BorderRadius.circular(TiedRadii.control),
        onTap: onTap,
        child: Semantics(
          button: true,
          header: header,
          label: label,
          excludeSemantics: true,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: TiedSizes.button),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: TiedSpacing.xs,
              children: [
                Flexible(child: child),
                const Icon(Icons.chevron_right),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// What went wrong, and the button that helps.
class _NoteLine extends StatelessWidget {
  const _NoteLine(this.note);

  final _Note note;

  @override
  Widget build(BuildContext context) {
    final palette = TiedTheme.of(context).palette;
    return NoteBox(
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        spacing: TiedSpacing.md,
        children: [
          Text(note.text, style: Theme.of(context).textTheme.titleMedium),
          if (note.action case final action?)
            TiedFocusRing(
              child: TextButton(
                key: const ValueKey('home-note-action'),
                style: TextButton.styleFrom(
                  backgroundColor: palette.onSurface,
                  foregroundColor: palette.background,
                ),
                onPressed: note.onAction,
                child: Text(action),
              ),
            ),
        ],
      ),
    );
  }
}

/// Why to come back to a title (#23): new episodes, or how long it has been.
class _Signal extends StatelessWidget {
  const _Signal(
    this.words, {
    this.spoken,
    required this.fresh,
    this.main = false,
  });

  final String words;

  /// Null in a row, whose name says it.
  final String? spoken;

  /// New episodes; otherwise, a title left aside.
  final bool fresh;

  /// On the first card, larger than in a row.
  final bool main;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final palette = TiedTheme.of(context).palette;
    // As drawn: 1.4 times larger with large text.
    final scale = MediaQuery.textScalerOf(context).scale(10).clamp(10, 14) / 10;
    return Row(
      spacing: TiedSpacing.sm * scale,
      children: [
        CustomPaint(
          size: Size(18, 8) * scale,
          painter: _EndPainter(
            whole: fresh,
            color: fresh ? palette.accent : palette.onSurfaceMuted,
          ),
        ),
        Expanded(
          child: Text(
            words,
            semanticsLabel: spoken,
            style: fresh
                ? (main ? text.titleMedium : text.titleSmall)
                : text.bodyMedium?.copyWith(
                    color: palette.onSurfaceMuted,
                    fontSize: main ? TiedTypeScale.rowTitle : null,
                  ),
          ),
        ),
      ],
    );
  }
}

/// The end of a ribbon, whole, or cut in two.
class _EndPainter extends CustomPainter {
  const _EndPainter({required this.whole, required this.color});

  final bool whole;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final Size(:width, :height) = size;
    final paint = Paint()..color = color;
    if (whole) {
      canvas.drawPath(
        Path()
          ..lineTo(width, 0)
          ..lineTo(width * .72, height / 2)
          ..lineTo(width, height)
          ..lineTo(0, height)
          ..close(),
        paint,
      );
      return;
    }
    canvas
      ..drawRect(Rect.fromLTWH(0, 0, width * .38, height), paint)
      ..drawRect(Rect.fromLTRB(width * .66, 0, width, height), paint);
  }

  @override
  bool shouldRepaint(_EndPainter old) =>
      old.whole != whole || old.color != color;
}

/// Something else in progress: a ribbon with the strands of its people.
class _ResumeRow extends StatelessWidget {
  const _ResumeRow({
    required this.mark,
    required this.title,
    required this.place,
    required this.spoken,
    this.signal,
    required this.people,
    required this.start,
    required this.large,
    required this.focusNode,
    required this.onTap,
  });

  /// The next episode, or null when there is none to say.
  final String? mark;
  final String title;
  final String place;
  final String spoken;
  final Widget? signal;

  /// One strand each; null for none, as in the rows of gaps.
  final int? people;

  /// The space before the words.
  final double start;
  final bool large;
  final FocusNode? focusNode;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = TiedTheme.of(context).palette;
    final mark = this.mark;
    final people = this.people;
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          style: theme.textTheme.titleMedium,
          maxLines: large || people == null ? null : 2,
          overflow: large || people == null ? null : TextOverflow.ellipsis,
        ),
        Text(
          place,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: palette.onSurfaceMuted,
          ),
        ),
        ?signal,
      ],
    );
    final number = mark == null
        ? null
        : ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: large ? 0 : (people == null ? 72 : 58),
            ),
            child: Text(
              mark.toUpperCase(),
              style: theme.textTheme.headlineSmall,
            ),
          );
    return TiedFocusRing(
      // Its edge touches the edge of the window.
      inside: true,
      radius: TiedSpacing.xs,
      child: MergeSemantics(
        child: ClipPath(
          clipper: const _Notch(),
          child: Material(
            color: palette.surface,
            child: InkWell(
              focusNode: focusNode,
              onTap: onTap,
              child: Semantics(
                button: true,
                label: spoken,
                excludeSemantics: true,
                child: CustomPaint(
                  painter: people == null
                      ? null
                      : _StrandsPainter(
                          people: people,
                          ground: palette.background,
                          strand: secondRibbon(context),
                        ),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 64),
                    alignment: AlignmentDirectional.centerStart,
                    padding: EdgeInsetsDirectional.fromSTEB(
                      start,
                      TiedSpacing.sm,
                      people == null ? 32 : 76,
                      TiedSpacing.sm,
                    ),
                    child: large
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [?number, words],
                          )
                        : LayoutBuilder(
                            builder: (context, room) => Row(
                              spacing: 14,
                              children: [
                                // A long gap wraps between its ranges; the
                                // title keeps the rest of the row.
                                if (number != null)
                                  ConstrainedBox(
                                    constraints: BoxConstraints(
                                      maxWidth: room.maxWidth * .45,
                                    ),
                                    child: number,
                                  ),
                                Expanded(child: words),
                              ],
                            ),
                          ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The end of a ribbon, cut to a point.
class _Notch extends CustomClipper<Path> {
  const _Notch();

  @override
  Path getClip(Size size) => Path()
    ..lineTo(size.width, 0)
    ..lineTo(size.width - 13, size.height / 2)
    ..lineTo(size.width, size.height)
    ..lineTo(0, size.height)
    ..close();

  @override
  bool shouldReclip(_Notch old) => false;
}

/// One strand for each person, across the ribbon, near its end.
class _StrandsPainter extends CustomPainter {
  const _StrandsPainter({
    required this.people,
    required this.ground,
    required this.strand,
  });

  final int people;
  final Color ground;
  final Color strand;

  @override
  void paint(Canvas canvas, Size size) {
    final count = people.clamp(1, _PanelState._most);
    // The strands share the width of three.
    final gap = count == 1 ? 0.0 : 3 * math.min(1, 3 / count).toDouble();
    final width = switch (count) {
      1 => 12.0,
      2 => 5.0,
      _ => (21 - gap * (count - 1)) / count,
    };
    final all = width * count + gap * (count - 1);
    final paint = Paint();
    var x = size.width - 36 - all;
    canvas.drawRect(
      Rect.fromLTWH(x - 4, 0, all + 8, size.height),
      paint..color = ground,
    );
    paint.color = strand;
    for (var i = 0; i < count; i++, x += width + gap) {
      canvas.drawRect(Rect.fromLTWH(x, 0, width, size.height), paint);
    }
  }

  @override
  bool shouldRepaint(_StrandsPainter old) =>
      old.people != people || old.ground != ground || old.strand != strand;
}
