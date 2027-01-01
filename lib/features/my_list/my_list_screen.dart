import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../components/big_form.dart' show ButtonStatus, bigButtonStyle;
import '../../components/bookmark.dart';
import '../../components/dashed_border.dart';
import '../../components/large_title.dart';
import '../../components/poster.dart';
import '../../components/state_views.dart';
import '../../data/data_errors.dart';
import '../../data/history_repository.dart' show PastWork;
import '../../data/my_list_repository.dart';
import '../../data/title_search_repository.dart' show foldForSearch;
import '../../l10n/app_localizations.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';
import '../rewatch/rewatch_provider.dart';
import '../rooms/confirm_sheet.dart' show showTiedSheet;
import '../rooms/room_link.dart' show onTop;
import '../rooms/room_playlist.dart' show NoteBox;
import 'arrow_group.dart';
import 'my_list_provider.dart';
import 'my_list_words.dart';
import 'status_sheet.dart';

/// The person's own list (#21): one status at a time, each title on a ribbon
/// that stops where they are. Under the statuses, the titles pinned as
/// "À revoir" (#25).
class MyListScreen extends ConsumerStatefulWidget {
  const MyListScreen({
    super.key,
    required this.onTitle,
    required this.onSearch,
    required this.onSignIn,
  });

  final ValueChanged<String> onTitle;
  final VoidCallback onSearch;
  final VoidCallback onSignIn;

  @override
  ConsumerState<MyListScreen> createState() => _MyListScreenState();
}

/// A pinned title and its names, null when Tied does not know it.
typedef _Pinned = ({String workId, PastWork? work});

/// What the bar at the bottom says, and what its button does.
typedef _Message = ({String text, String? action, VoidCallback? onAction});

class _MyListScreenState extends ConsumerState<MyListScreen>
    with TickerProviderStateMixin {
  late final AppLifecycleListener _lifecycle;
  final _scroll = ScrollController();

  /// What the page says when it has no row, or its only button.
  final _head = FocusNode(debugLabel: 'list-head', skipTraversal: true);
  final _main = FocusNode(debugLabel: 'list-main');

  /// On the title at [_aimed].
  final _row = FocusNode(debugLabel: 'list-row');
  String? _aimed;

  /// Chosen when the first titles arrive, then by the person only.
  ListStatus? _shown;

  /// The pinned titles are shown instead (#25).
  bool _onPins = false;
  _Message? _message;

  /// The button of [_message] is at work.
  bool _working = false;

  /// The sheet that is open: it says itself what went wrong.
  Object? _sheet;
  bool? _visible;

  late final _loop = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  /// The ribbons of the rows.
  late final _unroll = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _readAgain);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The page stays alive behind the other tabs: read again on the way back.
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible && _visible == false) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _readAgain());
    }
    // The way to undo goes with the page.
    if (!visible && !_working) _message = null;
    _visible = visible;
    if (_loop.isDismissed) _run(_loop);
    // Already read by another page: no first answer will come.
    if (_unroll.isDismissed && ref.read(myListProvider).hasValue) {
      _run(_unroll);
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _scroll.dispose();
    _head.dispose();
    _main.dispose();
    _row.dispose();
    _loop.dispose();
    _unroll.dispose();
    super.dispose();
  }

  AppLocalizations get _labels => AppLocalizations.of(context);

  void _run(AnimationController motion) =>
      MediaQuery.disableAnimationsOf(context) ||
          MediaQuery.reduceMotionOf(context)
      ? motion.value = 1
      : motion.forward(from: 0).ignore();

  void _readAgain() {
    if (!mounted) return;
    ref
      ..invalidate(myListProvider)
      ..invalidate(rewatchProvider)
      ..invalidate(rewatchTitlesProvider);
  }

  Future<void> _refresh() async {
    _readAgain();
    for (final read in [myListProvider.future, rewatchTitlesProvider.future]) {
      try {
        await ref.read(read);
      } on Object {
        // The page says it.
      }
    }
  }

  /// From a button that goes away once it worked.
  Future<void> _retry() async {
    await _refresh();
    if (mounted) _aimIfLost();
  }

  void _aimIfLost() => WidgetsBinding.instance.addPostFrameCallback((_) {
    // Not from where the person has gone since.
    final now = FocusManager.instance.primaryFocus;
    if (mounted && (now == null || now is FocusScopeNode)) _aimAt(null);
  });

  void _say(String words) => SemanticsService.sendAnnouncement(
    View.of(context),
    words,
    Directionality.of(context),
  ).ignore();

  void _onRead(
    AsyncValue<List<ListedTitle>>? before,
    AsyncValue<List<ListedTitle>> now,
  ) {
    if (now.isLoading) return;
    // Neither is a live region: each is announced once.
    if (now.hasError) {
      final pins = ref.read(rewatchTitlesProvider);
      // One line on screen for both reads.
      final said =
          _onPins && pins.hasError && !pins.isLoading && _pinned().isNotEmpty;
      if (!now.hasValue) {
        _say(_labels.playlistLoadError);
      } else if (!said) {
        _say(_labels.homeStale);
      }
    } else if (before?.value == null) {
      _run(_unroll);
    }
    _keepFocus();
  }

  void _onPinsRead(
    AsyncValue<Map<String, PastWork?>>? _,
    AsyncValue<Map<String, PastWork?>> now,
  ) {
    if (now.isLoading) return;
    if (now.hasError && _onPins) {
      final list = ref.read(myListProvider);
      if (_pinned().isEmpty) {
        _say(_labels.rewatchUnavailable);
      } else if (!list.hasError || list.isLoading) {
        // One line on screen for both reads.
        _say(_labels.homeStale);
      }
    }
    _keepFocus();
  }

  /// The titles on screen, in their order.
  List<String> _ids = const [];

  List<String> _idsNow() => _onPins
      ? [for (final pinned in _pinned()) pinned.workId]
      : [
          for (final title in _of(_shown ?? ListStatus.watching))
            title.entry.workId,
        ];

  /// The row with the focus may be gone: its status was changed on the page of
  /// the title, or elsewhere. The focus then goes to the one in its place.
  void _keepFocus() {
    final place = FocusManager.instance.primaryFocus?.context;
    final id =
        place?.findAncestorWidgetOfExactType<_Row>()?.title.entry.workId ??
        place?.findAncestorWidgetOfExactType<_PinRow>()?.pinned.workId;
    if (id == null || _shown == null) return;
    final now = _idsNow();
    if (now.contains(id)) return;
    final at = _ids.indexOf(id);
    _aimAt(now.isEmpty ? null : now[at.clamp(0, now.length - 1)]);
  }

  // The list ------------------------------------------------------------------

  List<ListedTitle>? _sortedFrom;
  String? _sortedIn;
  List<ListedTitle> _sorted = const [];

  /// By name in the language of the app; what has no name comes last.
  List<ListedTitle> _inOrder(List<ListedTitle> titles) {
    final language = Localizations.localeOf(context).languageCode;
    if (identical(titles, _sortedFrom) && language == _sortedIn) {
      return _sorted;
    }
    _sortedFrom = titles;
    _sortedIn = language;
    return _sorted = _byName(
      titles,
      name: (title) => listedName(title, language),
      id: (title) => title.entry.workId,
    );
  }

  static List<T> _byName<T>(
    Iterable<T> titles, {
    required String? Function(T title) name,
    required String Function(T title) id,
  }) {
    final named = [
      for (final title in titles)
        (
          title: title,
          key: switch (name(title)) {
            final name? => foldForSearch(name),
            null => null,
          },
        ),
    ];
    named.sort((a, b) {
      final byName = switch ((a.key, b.key)) {
        (null, null) => 0,
        (null, _) => 1,
        (_, null) => -1,
        (final x?, final y?) => x.compareTo(y),
      };
      return byName != 0 ? byName : id(a.title).compareTo(id(b.title));
    });
    return [for (final one in named) one.title];
  }

  /// The pinned titles whose names are read, by name like the others.
  List<_Pinned> _pinned() {
    final language = Localizations.localeOf(context).languageCode;
    final pins = ref.read(rewatchProvider).value ?? const {};
    final works = ref.read(rewatchTitlesProvider).value ?? const {};
    return _byName(
      [
        for (final MapEntry(key: id, value: work) in works.entries)
          if (pins.contains(id)) (workId: id, work: work),
      ],
      name: (pinned) => pinned.work?.titles.shown(language),
      id: (pinned) => pinned.workId,
    );
  }

  List<ListedTitle> _of(ListStatus status) => [
    for (final title in _inOrder(ref.read(myListProvider).value ?? const []))
      if (title.entry.status == status) title,
  ];

  void _show(ListStatus status) {
    setState(() {
      _message = null;
      if (_shown == status && !_onPins) return;
      _shown = status;
      _onPins = false;
      if (_scroll.hasClients) _scroll.jumpTo(0);
      _run(_unroll);
    });
  }

  void _showPins() {
    setState(() {
      _message = null;
      if (_onPins) return;
      _onPins = true;
      if (_scroll.hasClients) _scroll.jumpTo(0);
    });
    _sayUnavailable();
  }

  /// The pins failed before they were on screen: said when they are.
  void _sayUnavailable() {
    final works = ref.read(rewatchTitlesProvider);
    if (works.hasError && !works.isLoading && _pinned().isEmpty) {
      _say(_labels.rewatchUnavailable);
    }
  }

  /// The focus on the title [workId], else on the first one, else on what the
  /// page says without any.
  void _aimAt(String? workId) {
    final rows = _idsNow();
    var at = workId == null ? -1 : rows.indexOf(workId);
    if (at < 0 && rows.isNotEmpty) at = 0;
    setState(() => _aimed = at < 0 ? null : rows[at]);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => at < 0 ? _land() : _reach(at, rows.length, 0),
    );
  }

  /// A row too far away to be built has no place to go to: scrolls to where it
  /// should be, then by what the list has measured, for a large text.
  void _reach(int at, int count, int tries) {
    if (!mounted) return;
    if (_row.parent != null || !_scroll.hasClients || tries == 3) {
      return _land();
    }
    final end = _scroll.position.maxScrollExtent;
    _scroll.jumpTo(
      tries == 0
          ? math.min(end, at * (_Row.height + _Row.gap))
          : end * at / math.max(1, count - 1),
    );
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _reach(at, count, tries + 1),
    );
  }

  void _land() {
    // Never behind a sheet that was opened meanwhile, nor on another tab.
    if (!mounted || !onTop(context) || _visible == false) return;
    for (final node in [_row, _main, _head]) {
      if (node.parent == null) continue;
      node.requestFocus();
      if (!_whollyVisible(node.context!)) {
        Scrollable.ensureVisible(node.context!, alignment: 0.5).ignore();
      }
      return;
    }
  }

  /// The page does not move under the finger for what is already on screen.
  static bool _whollyVisible(BuildContext context) {
    final box = context.findRenderObject();
    final at = Scrollable.maybeOf(context)?.position.pixels;
    final viewport = RenderAbstractViewport.maybeOf(box);
    if (box == null || at == null || viewport == null) return false;
    return at <= viewport.getOffsetToReveal(box, 0).offset &&
        at >= viewport.getOffsetToReveal(box, 1).offset;
  }

  // Changing it ---------------------------------------------------------------

  Future<void> _edit(ListedTitle title) async {
    setState(() => _message = null);
    final sheet = _sheet = Object();
    await showTiedSheet<void>(
      context,
      StatusSheet(
        title: title,
        onChange: (status) => _change(title, status, from: sheet),
        onRemove: () => _remove(title, from: sheet),
        onSignIn: widget.onSignIn,
      ),
    );
    if (identical(_sheet, sheet)) _sheet = null;
  }

  /// Null once it is done; the sheet says what went wrong.
  Future<DataFailure?> _change(
    ListedTitle title,
    ListStatus status, {
    Object? from,
  }) async {
    try {
      await ref.read(myListProvider.notifier).change(title, status);
    } on DataFailure catch (failure) {
      _failed(
        _labelsOrNull?.listNotChanged,
        failure,
        () => _change(title, status),
        from: from,
      );
      return failure;
    }
    if (!mounted) return null;
    // The page follows the title.
    _show(status);
    _sayStatus(title, status);
    _aimAt(title.entry.workId);
    return null;
  }

  void _sayStatus(ListedTitle title, ListStatus status) => _say(
    [
      listedName(title, Localizations.localeOf(context).languageCode) ??
          _labels.listGone,
      statusWord(_labels, status),
    ].join(_labels.listSeparator),
  );

  Future<DataFailure?> _remove(ListedTitle title, {Object? from}) async {
    final before = _of(title.entry.status);
    final at = before.indexWhere((t) => t.entry.workId == title.entry.workId);
    try {
      await ref.read(myListProvider.notifier).remove(title);
    } on DataFailure catch (failure) {
      _failed(
        _labelsOrNull?.listNotRemoved,
        failure,
        () => _remove(title),
        from: from,
      );
      return failure;
    }
    if (!mounted) return null;
    setState(() => _message = _removed(title));
    // The next title, or the one before at the end.
    final left = _of(title.entry.status);
    _aimAt(
      left.isEmpty ? null : left[at.clamp(0, left.length - 1)].entry.workId,
    );
    return null;
  }

  AppLocalizations? get _labelsOrNull => mounted ? _labels : null;

  /// On the page only when the sheet, which says it too, was closed.
  void _failed(
    String? text,
    DataFailure failure,
    Future<void> Function() again, {
    required Object? from,
  }) {
    if (!mounted || text == null) return;
    if (from != null && identical(from, _sheet)) return;
    setState(() => _message = _problem(text, failure, again));
  }

  _Message _removed(ListedTitle title) => (
    text: switch (listedName(
      title,
      Localizations.localeOf(context).languageCode,
    )) {
      final name? => _labels.listRemoved(name),
      null => _labels.listGoneRemoved,
    },
    action: _labels.listUndo,
    onAction: () => _work(() => _putBack(title)),
  );

  _Message _problem(
    String text,
    DataFailure failure,
    Future<void> Function() again,
  ) => switch (failureAction(failure)) {
    FailureAction.signIn => (
      text: text,
      action: _labels.errorSignInAgain,
      onAction: widget.onSignIn,
    ),
    FailureAction.leave => (text: text, action: null, onAction: null),
    FailureAction.retry => (
      text: text,
      action: _labels.loadErrorRetry,
      onAction: () => _work(again),
    ),
  };

  /// What the button of the message does, once at a time.
  Future<void> _work(Future<void> Function() what) async {
    if (_working) return;
    setState(() => _working = true);
    await what();
    if (mounted) setState(() => _working = false);
  }

  Future<void> _putBack(ListedTitle title) async {
    try {
      await ref.read(myListProvider.notifier).putBack(title);
    } on DataFailure catch (failure) {
      if (!mounted) return;
      return setState(
        () => _message = _problem(
          _labels.listNotPutBack,
          failure,
          () => _putBack(title),
        ),
      );
    }
    if (!mounted) return;
    // It may have come back elsewhere, with another status: that one counts.
    try {
      await ref.read(myListProvider.future);
    } on Object {
      // The page says it.
    }
    if (!mounted) return;
    setState(() => _message = null);
    final id = title.entry.workId;
    for (final now in ref.read(myListProvider).value ?? const []) {
      if (now.entry.workId == id) _sayStatus(now, now.entry.status);
    }
    _aimAt(id);
  }

  // The pins (#25) ------------------------------------------------------------

  String _nameOf(_Pinned pinned) =>
      pinned.work?.titles.shown(Localizations.localeOf(context).languageCode) ??
      _labels.listGone;

  /// From its row: the bar says that it is at work.
  void _startUnpin(_Pinned pinned) {
    if (_working) return;
    _message = (text: '', action: null, onAction: null);
    _work(() => _unpin(pinned)).ignore();
  }

  Future<void> _unpin(_Pinned pinned) async {
    final at = _idsNow().indexOf(pinned.workId);
    try {
      await ref
          .read(rewatchProvider.notifier)
          .set(pinned.workId, pinned: false);
    } on DataFailure catch (failure) {
      if (!mounted) return;
      return setState(
        () => _message = _problem(
          _labels.listNotRemoved,
          failure,
          () => _unpin(pinned),
        ),
      );
    }
    if (!mounted) return;
    setState(
      () => _message = (
        text: _labels.rewatchRemoved(_nameOf(pinned)),
        action: _labels.listUndo,
        onAction: () => _work(() => _pinAgain(pinned)),
      ),
    );
    // Not from another tab of the page, where the person has gone since.
    if (!_onPins) return;
    final left = _idsNow();
    _aimAt(left.isEmpty ? null : left[at.clamp(0, left.length - 1)]);
  }

  Future<void> _pinAgain(_Pinned pinned) async {
    try {
      await ref.read(rewatchProvider.notifier).set(pinned.workId, pinned: true);
    } on DataFailure catch (failure) {
      if (!mounted) return;
      return setState(
        () => _message = _problem(
          _labels.listNotPutBack,
          failure,
          () => _pinAgain(pinned),
        ),
      );
    }
    if (!mounted) return;
    try {
      await ref.read(rewatchTitlesProvider.future);
    } on Object {
      // The page says it.
    }
    if (!mounted) return;
    setState(() => _message = null);
    _say(
      [
        _nameOf(pinned),
        _labels.vocabRewatchReminder,
      ].join(_labels.listSeparator),
    );
    _onPins ? _aimAt(pinned.workId) : _aimIfLost();
  }

  // Building ------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    ref
      ..listen(myListProvider, _onRead)
      ..listen(rewatchTitlesProvider, _onPinsRead);
    final state = ref.watch(myListProvider);
    final pins = ref.watch(rewatchProvider);
    final works = ref.watch(rewatchTitlesProvider);
    if (_shown == null) {
      if (state.value case final titles?) {
        final used = {for (final title in titles) title.entry.status};
        if (used.isNotEmpty) {
          _shown = ListStatus.values.firstWhere(used.contains);
        } else if (pins.hasError || (pins.value?.isNotEmpty ?? false)) {
          // Nothing but pins, or none that can be read.
          _shown = ListStatus.watching;
          _onPins = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _sayUnavailable();
          });
        }
      }
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = math.max(
          1.0,
          MediaQuery.textScalerOf(context).scale(16) / 16,
        );
        final wide = constraints.maxWidth / scale >= 720;
        final slim = constraints.maxWidth < 360;
        final panelWidth = wide
            ? math.min(520.0, constraints.maxWidth * 0.42)
            : constraints.maxWidth;
        final edge = wide
            ? (constraints.maxWidth / 16)
                  .clamp(TiedSpacing.xl, 80.0)
                  .roundToDouble()
            : slim
            ? TiedSpacing.lg
            : TiedSpacing.xl;
        final panel = _Panel(motion: _loop, wide: wide, slim: slim, edge: edge);
        final layout = (
          edge: edge,
          room:
              (wide ? constraints.maxWidth - panelWidth : panelWidth) -
              2 * edge,
          wide: wide,
          slim: slim,
          large: scale > 1.3,
        );
        final message = _message;
        // Under the list, not over it: no title is hidden.
        final list = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: RefreshIndicator(
                onRefresh: _refresh,
                child: CustomScrollView(
                  controller: _scroll,
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    if (wide)
                      const SliverToBoxAdapter(
                        child: SizedBox(height: 2 * TiedSpacing.xl),
                      )
                    else
                      SliverToBoxAdapter(
                        child: SizedBox(height: slim ? 150 : 176, child: panel),
                      ),
                    const SliverToBoxAdapter(child: SizedBox(height: 20)),
                    ..._body(state, pins, works, layout),
                    const SliverToBoxAdapter(
                      child: SizedBox(height: TiedSpacing.xl),
                    ),
                  ],
                ),
              ),
            ),
            if (message != null)
              Padding(
                padding: EdgeInsets.fromLTRB(
                  wide ? edge : TiedSpacing.lg,
                  TiedSpacing.sm,
                  wide ? edge : TiedSpacing.lg,
                  TiedSpacing.lg,
                ),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  heightFactor: 1,
                  child: ConstrainedBox(
                    // A long name in a large text scrolls, with its button.
                    constraints: BoxConstraints(
                      maxHeight: constraints.maxHeight / 2,
                    ),
                    child: SingleChildScrollView(
                      child: _MessageBar(
                        message: message,
                        working: _working,
                        large: layout.large,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
        return wide
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(width: panelWidth, child: panel),
                  Expanded(child: list),
                ],
              )
            : list;
      },
    );
  }

  List<Widget> _body(
    AsyncValue<List<ListedTitle>> state,
    AsyncValue<Set<String>> pins,
    AsyncValue<Map<String, PastWork?>> works,
    ListLayout layout,
  ) {
    final theme = Theme.of(context);
    Widget one(Widget child, {double top = 0}) => SliverToBoxAdapter(
      child: Padding(
        padding: EdgeInsets.fromLTRB(layout.edge, top, layout.edge, 0),
        child: child,
      ),
    );
    Widget words(String text) => Focus(
      focusNode: _head,
      child: LargeTitle(
        text,
        room: layout.room - 2,
        style: layout.wide ? theme.textTheme.displayLarge : null,
      ),
    );
    Widget button(
      String label,
      VoidCallback onPressed, {
      bool working = false,
    }) => TiedFocusRing(
      child: FilledButton(
        key: const ValueKey('list-main'),
        focusNode: _main,
        style: bigButtonStyle(theme),
        // Still pressable while it works, so that it keeps the focus.
        onPressed: onPressed,
        child: working
            ? ButtonStatus(label)
            : Text(label, textAlign: TextAlign.center),
      ),
    );

    final loading = one(
      DefaultTextStyle.merge(
        style: theme.textTheme.titleMedium,
        child: ButtonStatus(_labels.loadingLabel),
      ),
    );
    final titles = state.value;
    final signIn = [
      state,
      if (_onPins) works,
    ].any((v) => v.hasError && failureAction(v.error!) == FailureAction.signIn);
    if (titles == null) {
      return state.hasError
          ? [
              one(words(_labels.playlistLoadError)),
              one(
                top: 18,
                button(
                  state.isLoading
                      ? _labels.loadingLabel
                      : signIn
                      ? _labels.errorSignInAgain
                      : _labels.loadErrorRetry,
                  signIn ? widget.onSignIn : _retry,
                  working: state.isLoading,
                ),
              ),
            ]
          : [loading];
    }
    // Also while it reads again: its button keeps the focus.
    final stale =
        state.hasError || (_onPins && works.hasError && _pinned().isNotEmpty)
        ? one(
            _StaleLine(
              action: signIn
                  ? _labels.errorSignInAgain
                  : _labels.loadErrorRetry,
              onAction: signIn ? widget.onSignIn : _retry,
            ),
          )
        : null;
    final count = pins.value?.length;
    // Empty only when nothing is pinned either.
    if (titles.isEmpty && count == null && !pins.hasError) return [loading];
    if (titles.isEmpty && count == 0) {
      _ids = const [];
      return [
        ?stale,
        one(top: stale == null ? 0 : 18, words(_labels.listEmpty)),
        one(top: 18, button(_labels.searchTitle, widget.onSearch)),
      ];
    }
    final shown = _shown!;
    final rows = _onPins ? const <ListedTitle>[] : _of(shown);
    final pinned = _onPins ? _pinned() : const <_Pinned>[];
    _ids = _idsNow();
    final places = {
      for (final (i, title) in rows.indexed)
        ValueKey('list-row-${title.entry.workId}'): i,
      for (final (i, title) in pinned.indexed)
        ValueKey('pin-row-${title.workId}'): i,
    };
    return [
      ?stale,
      one(
        top: stale == null ? 0 : 18,
        ArrowGroup(
          label: _labels.shellMyList,
          count: ListStatus.values.length + 1,
          chosen: _onPins ? ListStatus.values.length : shown.index,
          builder: (context, nodes) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: TiedSpacing.lg,
            children: [
              Wrap(
                spacing: TiedSpacing.sm,
                runSpacing: TiedSpacing.sm,
                children: [
                  for (final status in ListStatus.values)
                    _StatusButton(
                      key: ValueKey('list-${status.name}'),
                      word: statusWord(_labels, status),
                      count: titles
                          .where((t) => t.entry.status == status)
                          .length,
                      chosen: !_onPins && status == shown,
                      focusNode: nodes[status.index],
                      onPressed: () => _show(status),
                    ),
                ],
              ),
              _StatusButton(
                key: const ValueKey('list-pins'),
                word: _labels.vocabRewatchReminder,
                count: count,
                chosen: _onPins,
                pins: true,
                focusNode: nodes.last,
                onPressed: _showPins,
              ),
            ],
          ),
        ),
      ),
      const SliverToBoxAdapter(child: SizedBox(height: 20)),
      if (_onPins && count == 0)
        one(top: TiedSpacing.xl, words(_labels.rewatchNone))
      else if (_onPins && works.hasError && pinned.isEmpty) ...[
        one(top: TiedSpacing.md, words(_labels.rewatchUnavailable)),
        one(
          top: 18,
          button(
            works.isLoading
                ? _labels.loadingLabel
                : signIn
                ? _labels.errorSignInAgain
                : _labels.loadErrorRetry,
            signIn ? widget.onSignIn : _retry,
            working: works.isLoading,
          ),
        ),
      ] else if (_onPins && pinned.isEmpty)
        loading
      else if (_onPins)
        SliverList.separated(
          itemCount: pinned.length,
          findItemIndexCallback: (key) => places[key],
          separatorBuilder: (_, _) => const SizedBox(height: _Row.gap),
          itemBuilder: (context, i) {
            final title = pinned[i];
            final id = title.workId;
            return _PinRow(
              key: ValueKey('pin-row-$id'),
              pinned: title,
              name: _nameOf(title),
              layout: layout,
              focusNode: id == _aimed ? _row : null,
              onOpen: () => widget.onTitle(id),
              onRemove: () => _startUnpin(title),
            );
          },
        )
      else if (rows.isEmpty)
        one(top: TiedSpacing.xl, words(nothingWord(_labels, shown)))
      else
        // Only the rows near the screen are built: a list can be long.
        SliverList.separated(
          itemCount: rows.length,
          // A row that changes place keeps the focus.
          findItemIndexCallback: (key) => places[key],
          separatorBuilder: (_, _) => const SizedBox(height: _Row.gap),
          itemBuilder: (context, i) {
            final title = rows[i];
            final id = title.entry.workId;
            return _Row(
              key: ValueKey('list-row-$id'),
              title: title,
              layout: layout,
              motion: _unroll.drive(
                CurveTween(
                  curve: Interval(
                    math.min(i, 6) * 0.05,
                    0.7 + math.min(i, 6) * 0.05,
                    curve: Curves.easeOutExpo,
                  ),
                ),
              ),
              focusNode: id == _aimed ? _row : null,
              onOpen: () => widget.onTitle(id),
              onEdit: () => _edit(title),
            );
          },
        ),
    ];
  }
}

/// The margins of the page, the width between them, whether the ribbon is on
/// the left, whether the window is narrow, and whether the text is large.
typedef ListLayout = ({
  double edge,
  double room,
  bool wide,
  bool slim,
  bool large,
});

/// The name of the page on a ribbon that turns back: one strand, one person.
class _Panel extends StatelessWidget {
  const _Panel({
    required this.motion,
    required this.wide,
    required this.slim,
    required this.edge,
  });

  final Animation<double> motion;
  final bool wide;
  final bool slim;
  final double edge;

  @override
  Widget build(BuildContext context) {
    final palette = TiedTheme.of(context).palette;
    final title = AppLocalizations.of(context).shellMyList;
    final band = wide
        ? 96.0
        : slim
        ? 46.0
        : 52.0;
    final top = wide
        ? 300.0
        : slim
        ? 44.0
        : 48.0;
    final radius = wide
        ? 82.0
        : slim
        ? 31.0
        : 36.0;
    return LayoutBuilder(
      builder: (context, size) {
        // A low window keeps the whole ribbon.
        final first = math.min(
          top,
          math.max(band / 2, size.maxHeight - 2 * radius - band / 2),
        );
        final turn = size.maxWidth * 0.62;
        final start = wide ? math.min(60.0, edge) : edge;
        return CustomPaint(
          painter: _LoopPainter(
            motion: motion,
            ground: palette.accent,
            ribbon: palette.onAccent,
            band: band,
            top: first,
            radius: radius,
            turn: turn,
          ),
          child: Stack(
            children: [
              Positioned(
                left: start,
                top: first + 2 * radius - band / 2,
                height: band,
                width: math.max(0, turn - start),
                child: Semantics(
                  header: true,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(
                      title.toUpperCase(),
                      semanticsLabel: title,
                      style: Theme.of(context).textTheme.headlineLarge
                          ?.copyWith(
                            color: palette.accent,
                            fontSize: wide
                                ? 64
                                : slim
                                ? 30
                                : null,
                          ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _LoopPainter extends CustomPainter {
  _LoopPainter({
    required this.motion,
    required this.ground,
    required this.ribbon,
    required this.band,
    required this.top,
    required this.radius,
    required this.turn,
  }) : super(repaint: motion);

  final Animation<double> motion;
  final Color ground;
  final Color ribbon;
  final double band;
  final double top;
  final double radius;
  final double turn;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..clipRect(Offset.zero & size)
      ..drawRect(Offset.zero & size, Paint()..color = ground);
    final path =
        (Path()
              ..moveTo(-60, top)
              ..lineTo(turn, top)
              ..arcToPoint(
                Offset(turn, top + 2 * radius),
                radius: Radius.circular(radius),
              )
              ..lineTo(-60, top + 2 * radius))
            .computeMetrics()
            .single;
    canvas.drawPath(
      path.extractPath(
        0,
        path.length * Curves.easeInOutCubic.transform(motion.value),
      ),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = band
        ..color = ribbon,
    );
  }

  @override
  bool shouldRepaint(_LoopPainter old) =>
      old.motion != motion ||
      old.ground != ground ||
      old.ribbon != ribbon ||
      old.band != band ||
      old.top != top ||
      old.radius != radius ||
      old.turn != turn;
}

/// One of the five statuses, or the pinned titles on a ribbon (#25), and how
/// many titles it has.
class _StatusButton extends StatelessWidget {
  const _StatusButton({
    super.key,
    required this.word,
    required this.count,
    required this.chosen,
    required this.focusNode,
    required this.onPressed,
    this.pins = false,
  });

  final String word;

  /// Null when it is not known.
  final int? count;
  final bool chosen;
  final bool pins;
  final FocusNode focusNode;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = TiedTheme.of(context).palette;
    final style = Theme.of(context).textTheme.titleMedium!;
    final ink = chosen ? palette.onAccent : palette.onSurface;
    return MergeSemantics(
      child: Semantics(
        selected: chosen,
        inMutuallyExclusiveGroup: true,
        child: TiedFocusRing(
          radius: pins ? 0 : TiedSizes.button / 2,
          child: OutlinedButton(
            focusNode: focusNode,
            style: OutlinedButton.styleFrom(
              foregroundColor: ink,
              backgroundColor: chosen ? palette.accent : null,
              shape: pins ? const _RibbonBorder() : const StadiumBorder(),
              padding: pins
                  ? const EdgeInsets.fromLTRB(13, 8, 13 + _RibbonBorder.cut, 8)
                  : null,
              side: BorderSide(
                color: chosen ? palette.accent : palette.onSurfaceMuted,
                width: TiedSizes.stateOutline,
              ),
            ),
            onPressed: onPressed,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 9,
              children: [
                if (pins)
                  Bookmark(
                    size: MediaQuery.textScalerOf(context).scale(16) / 16 > 1.3
                        ? const Size(20, 32)
                        : const Size(12, 19),
                    color: ink,
                  ),
                Flexible(
                  child: Text.rich(
                    TextSpan(
                      text: word,
                      children: [
                        if (count != null)
                          TextSpan(
                            text: ' $count',
                            style: style.copyWith(
                              color: ink,
                              fontWeight: FontWeight.w500,
                              fontVariations: const [FontVariation.weight(500)],
                            ),
                          ),
                      ],
                    ),
                    semanticsLabel: [
                      word,
                      if (count != null) '$count',
                    ].join(AppLocalizations.of(context).listSeparator),
                    style: style.copyWith(color: ink),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A ribbon whose end is cut like a tail: not the shape of a status.
class _RibbonBorder extends OutlinedBorder {
  const _RibbonBorder({super.side});

  static const cut = 13.0;

  Path _path(Rect rect) => Path()
    ..addPolygon([
      rect.topLeft,
      rect.topRight,
      rect.centerRight.translate(-cut, 0),
      rect.bottomRight,
      rect.bottomLeft,
    ], true);

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) => _path(rect);

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      _path(rect.deflate(side.width));

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) =>
      canvas.drawPath(_path(rect.deflate(side.width / 2)), side.toPaint());

  @override
  _RibbonBorder copyWith({BorderSide? side}) =>
      _RibbonBorder(side: side ?? this.side);

  @override
  ShapeBorder scale(double t) => _RibbonBorder(side: side.scale(t));
}

/// A pinned title (#25): only its poster, its name and the way to unpin it.
class _PinRow extends StatelessWidget {
  const _PinRow({
    super.key,
    required this.pinned,
    required this.name,
    required this.layout,
    required this.focusNode,
    required this.onOpen,
    required this.onRemove,
  });

  final _Pinned pinned;
  final String name;
  final ListLayout layout;
  final FocusNode? focusNode;
  final VoidCallback onOpen;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final palette = TiedTheme.of(context).palette;
    final gone =
        pinned.work?.titles.shown(
          Localizations.localeOf(context).languageCode,
        ) ==
        null;
    final text = Text(
      name,
      style: theme.textTheme.titleMedium?.copyWith(
        height: 1.15,
        color: gone ? palette.onSurfaceMuted : null,
      ),
    );
    final title = ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: layout.large ? TiedSizes.button : _Row.height,
      ),
      child: Row(
        children: [
          // Large text needs the width more (#204).
          if (!layout.large) ...[
            ExcludeSemantics(
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  _Tile(
                    name: name,
                    poster: pinned.work?.titles.posterPath,
                    gone: gone,
                  ),
                  Positioned(
                    right: 8,
                    top: 0,
                    child: Bookmark(
                      size: const Size(16, 26),
                      color: palette.accent,
                      edge: palette.background,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 14),
          ],
          Expanded(child: text),
        ],
      ),
    );
    final open = gone
        ? Semantics(container: true, child: title)
        : TiedFocusRing(
            child: MergeSemantics(
              child: Semantics(
                button: true,
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    key: ValueKey('pin-open-${pinned.workId}'),
                    onTap: onOpen,
                    child: title,
                  ),
                ),
              ),
            ),
          );
    final remove = TiedFocusRing(
      child: TextButton(
        key: ValueKey('pin-remove-${pinned.workId}'),
        focusNode: focusNode,
        style: TextButton.styleFrom(
          foregroundColor: palette.onSurface,
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: TiedSpacing.md),
        ),
        onPressed: onRemove,
        child: Text(
          labels.rewatchRemove,
          semanticsLabel: labels.rewatchRemoveSpoken(name),
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w600,
            decoration: TextDecoration.underline,
          ),
        ),
      ),
    );
    return Padding(
      padding: EdgeInsets.only(
        left: layout.edge,
        right: layout.wide
            ? layout.edge
            : layout.slim
            ? TiedSpacing.sm
            : TiedSpacing.md,
      ),
      child: layout.large
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                open,
                // Its word starts where the name does.
                Transform.translate(
                  offset: const Offset(-TiedSpacing.md, 0),
                  child: remove,
                ),
              ],
            )
          : Row(
              spacing: TiedSpacing.sm,
              children: [
                Expanded(child: open),
                remove,
              ],
            ),
    );
  }
}

/// A title: its poster on a ribbon that comes from the edge and stops where
/// the person is, and the button that changes it.
class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.title,
    required this.layout,
    required this.motion,
    required this.focusNode,
    required this.onOpen,
    required this.onEdit,
  });

  static const height = 84.0;
  static const gap = 18.0;
  static const _poster = 56.0;

  final ListedTitle title;
  final ListLayout layout;
  final Animation<double> motion;
  final FocusNode? focusNode;
  final VoidCallback onOpen;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final palette = TiedTheme.of(context).palette;
    final found = listedName(
      title,
      Localizations.localeOf(context).languageCode,
    );
    final name = found ?? labels.listGone;
    final progress = progressWord(labels, title, gone: found == null);
    final (:seen, :total, :status, workId: _) = title.entry;
    final share = found == null || total == null || total == 0
        ? null
        : math.min(1.0, seen / total);
    final quiet = status == ListStatus.onHold || status == ListStatus.dropped;
    final left = layout.wide ? TiedSpacing.md : layout.edge;
    final rope = layout.large ? 24.0 : 16.0;
    return Padding(
      padding: EdgeInsetsDirectional.only(
        start: layout.wide ? layout.edge - TiedSpacing.md : 0,
        end: layout.wide
            ? layout.edge
            : layout.slim
            ? TiedSpacing.xs
            : 10,
      ),
      child: Row(
        children: [
          Expanded(
            child: TiedFocusRing(
              // Its edge touches the edge of the window.
              inside: true,
              radius: TiedSpacing.xs,
              child: MergeSemantics(
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    onTap: onOpen,
                    child: Semantics(
                      button: true,
                      label: [name, progress].join(labels.listSeparator),
                      excludeSemantics: true,
                      child: Stack(
                        children: [
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 6,
                            height: rope,
                            child: share == null
                                ? DashedBorder(
                                    color: palette.onSurfaceMuted,
                                    radius: 0,
                                    child: const SizedBox.expand(),
                                  )
                                : CustomPaint(
                                    painter: _RopePainter(
                                      motion: motion,
                                      share: share,
                                      behind:
                                          left + (layout.large ? 0 : _poster),
                                      track: palette.onSurfaceMuted.withValues(
                                        alpha: 0.22,
                                      ),
                                      ribbon: quiet
                                          ? palette.onSurfaceMuted
                                          : palette.accent,
                                    ),
                                  ),
                          ),
                          ConstrainedBox(
                            constraints: const BoxConstraints(
                              minHeight: height,
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                SizedBox(width: left),
                                // Large text needs the width more (#204).
                                if (!layout.large) ...[
                                  _Tile(
                                    name: name,
                                    poster: title.work?.titles.posterPath,
                                    gone: found == null,
                                  ),
                                  const SizedBox(width: 14),
                                ],
                                Expanded(
                                  child: Padding(
                                    padding: EdgeInsets.only(bottom: rope + 12),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      spacing: 2,
                                      children: [
                                        Text(
                                          name,
                                          style: theme.textTheme.titleMedium
                                              ?.copyWith(height: 1.12),
                                          maxLines: layout.large ? null : 2,
                                          overflow: layout.large
                                              ? null
                                              : TextOverflow.ellipsis,
                                        ),
                                        Text(
                                          progress,
                                          style: theme.textTheme.bodyMedium
                                              ?.copyWith(
                                                height: 1.15,
                                                color: palette.onSurfaceMuted,
                                              ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          TiedFocusRing(
            child: IconButton(
              key: ValueKey('list-edit-${title.entry.workId}'),
              focusNode: focusNode,
              constraints: const BoxConstraints.tightFor(width: 48, height: 48),
              onPressed: onEdit,
              icon: Icon(
                Icons.more_horiz,
                // Out of the catalog, it can only be taken out.
                semanticLabel: found == null
                    ? [
                        labels.listRemove,
                        name,
                        progress,
                      ].join(labels.listSeparator)
                    : labels.listChange(name),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RopePainter extends CustomPainter {
  _RopePainter({
    required this.motion,
    required this.share,
    required this.behind,
    required this.track,
    required this.ribbon,
  }) : super(repaint: motion);

  final Animation<double> motion;

  /// How much was seen, from 0 to 1.
  final double share;

  /// The part that the poster hides: what was seen starts after it.
  final double behind;
  final Color track;
  final Color ribbon;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = track);
    if (share == 0) return;
    final end = behind + share * (size.width - behind);
    canvas.drawRect(
      Rect.fromLTWH(0, 0, end * motion.value, size.height),
      Paint()..color = ribbon,
    );
  }

  @override
  bool shouldRepaint(_RopePainter old) =>
      old.motion != motion ||
      old.share != share ||
      old.behind != behind ||
      old.track != track ||
      old.ribbon != ribbon;
}

class _Tile extends StatelessWidget {
  const _Tile({required this.name, required this.poster, required this.gone});

  final String name;
  final String? poster;
  final bool gone;

  @override
  Widget build(BuildContext context) {
    final palette = TiedTheme.of(context).palette;
    Widget letter(String text, Color ink) => Text(
      text,
      textScaler: TextScaler.noScaling,
      style: Theme.of(context).textTheme.headlineSmall?.copyWith(color: ink),
    );
    // The colour of the page around it cuts the ribbon.
    return Container(
      width: _Row._poster,
      height: _Row.height,
      decoration: BoxDecoration(
        color: palette.background,
        borderRadius: BorderRadius.circular(10),
      ),
      child: gone
          ? DashedBorder(
              color: palette.onSurfaceMuted,
              radius: 10,
              child: Center(child: letter('?', palette.onSurface)),
            )
          : Padding(
              padding: const EdgeInsets.all(4),
              child: Poster(
                file: poster,
                width: _Row._poster - 8,
                height: _Row.height - 8,
                radius: 6,
                placeholder: Container(
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: palette.avatarFill,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: letter(
                    name.characters.take(1).toString().toUpperCase(),
                    palette.onAvatar,
                  ),
                ),
              ),
            ),
    );
  }
}

/// The titles on screen are those of an earlier read.
class _StaleLine extends StatelessWidget {
  const _StaleLine({required this.action, required this.onAction});

  final String action;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final palette = TiedTheme.of(context).palette;
    return NoteBox(
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        spacing: TiedSpacing.md,
        children: [
          Text(
            AppLocalizations.of(context).homeStale,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          TiedFocusRing(
            child: TextButton(
              key: const ValueKey('list-stale-action'),
              style: TextButton.styleFrom(
                backgroundColor: palette.onSurface,
                foregroundColor: palette.background,
              ),
              onPressed: onAction,
              child: Text(action),
            ),
          ),
        ],
      ),
    );
  }
}

/// What was just done, and the way to undo it.
class _MessageBar extends StatelessWidget {
  const _MessageBar({
    required this.message,
    required this.working,
    required this.large,
  });

  final _Message message;
  final bool working;

  /// In a large text the button is under the words, not beside them.
  final bool large;

  @override
  Widget build(BuildContext context) {
    final palette = TiedTheme.of(context).palette;
    final style = Theme.of(context).textTheme.titleMedium!
        .copyWith(color: palette.background);
    final words = Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: TiedSpacing.md,
        vertical: TiedSpacing.sm,
      ),
      child: Semantics(
        container: true,
        liveRegion: true,
        // Changes while it works, so that a second failure is read out too.
        child: DefaultTextStyle.merge(
          style: style,
          child: working
              ? ButtonStatus(AppLocalizations.of(context).sessionSaving)
              : Text(message.text),
        ),
      ),
    );
    final button = switch (message.action) {
      null => null,
      final action => TiedFocusRing(
        inside: true,
        color: palette.background,
        child: TextButton(
          key: const ValueKey('list-message-action'),
          style: TextButton.styleFrom(
            foregroundColor: palette.background,
            minimumSize: const Size(48, 48),
            // That of the words: under them, both start at the same place.
            padding: const EdgeInsets.symmetric(
              horizontal: TiedSpacing.md,
              vertical: TiedSpacing.sm,
            ),
          ),
          // Still pressable while it works: it keeps the focus.
          onPressed: message.onAction,
          child: Text(
            action,
            style: style.copyWith(
              decoration: TextDecoration.underline,
              decorationColor: palette.background,
            ),
          ),
        ),
      ),
    };
    return Container(
      key: const ValueKey('list-message'),
      constraints: const BoxConstraints(minHeight: 56, maxWidth: 420),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      decoration: BoxDecoration(
        color: palette.onSurface,
        borderRadius: BorderRadius.circular(TiedRadii.card),
      ),
      child: large
          ? Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [words, ?button],
            )
          : Row(
              children: [
                Expanded(child: words),
                ?button,
              ],
            ),
    );
  }
}
