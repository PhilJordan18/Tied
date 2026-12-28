import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../components/big_form.dart' show ButtonStatus, bigButtonStyle;
import '../../components/dashed_border.dart';
import '../../components/large_title.dart';
import '../../components/poster.dart';
import '../../components/state_views.dart';
import '../../data/data_errors.dart';
import '../../data/my_list_repository.dart';
import '../../data/title_search_repository.dart' show foldForSearch;
import '../../l10n/app_localizations.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';
import '../rooms/confirm_sheet.dart' show showTiedSheet;
import '../rooms/room_link.dart' show onTop;
import '../rooms/room_playlist.dart' show NoteBox;
import 'arrow_group.dart';
import 'my_list_provider.dart';
import 'my_list_words.dart';
import 'status_sheet.dart';

/// The person's own list (#21): one status at a time, each title on a ribbon
/// that stops where they are.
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
    if (mounted) ref.invalidate(myListProvider);
  }

  Future<void> _refresh() async {
    _readAgain();
    try {
      await ref.read(myListProvider.future);
    } on Object {
      // The page says it.
    }
  }

  /// From a button that goes away once it worked.
  Future<void> _retry() async {
    await _refresh();
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Only when it was lost: not from where the person has gone since.
      final now = FocusManager.instance.primaryFocus;
      if (mounted && (now == null || now is FocusScopeNode)) _aimAt(null);
    });
  }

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
      _say(now.hasValue ? _labels.homeStale : _labels.playlistLoadError);
    } else if (before?.value == null) {
      _run(_unroll);
    }
    _keepFocus();
  }

  /// The row with the focus may be gone: its status was changed on the page of
  /// the title, or elsewhere. The focus then goes to the one in its place.
  void _keepFocus() {
    final shown = _shown;
    final id = FocusManager.instance.primaryFocus?.context
        ?.findAncestorWidgetOfExactType<_Row>()
        ?.title
        .entry
        .workId;
    if (id == null || shown == null) return;
    // Still the order on screen: `_of` makes the new one.
    final at = _sorted
        .where((title) => title.entry.status == shown)
        .toList()
        .indexWhere((title) => title.entry.workId == id);
    final now = _of(shown);
    if (now.any((title) => title.entry.workId == id)) return;
    _aimAt(now.isEmpty ? null : now[at.clamp(0, now.length - 1)].entry.workId);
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
    final named = [
      for (final title in titles)
        (
          title: title,
          key: switch (listedName(title, language)) {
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
      return byName != 0
          ? byName
          : a.title.entry.workId.compareTo(b.title.entry.workId);
    });
    return _sorted = [for (final one in named) one.title];
  }

  List<ListedTitle> _of(ListStatus status) => [
    for (final title in _inOrder(ref.read(myListProvider).value ?? const []))
      if (title.entry.status == status) title,
  ];

  void _show(ListStatus status) {
    setState(() {
      _message = null;
      if (_shown == status) return;
      _shown = status;
      if (_scroll.hasClients) _scroll.jumpTo(0);
      _run(_unroll);
    });
  }

  /// The focus on the title [workId], else on the first one, else on what the
  /// page says without any.
  void _aimAt(String? workId) {
    final rows = _of(_shown ?? ListStatus.watching);
    var at = rows.indexWhere((title) => title.entry.workId == workId);
    if (at < 0 && rows.isNotEmpty) at = 0;
    setState(() => _aimed = at < 0 ? null : rows[at].entry.workId);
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
      Scrollable.ensureVisible(node.context!, alignment: 0.5).ignore();
      return;
    }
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

  // Building ------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    ref.listen(myListProvider, _onRead);
    final state = ref.watch(myListProvider);
    final titles = state.value;
    if (_shown == null && titles != null && titles.isNotEmpty) {
      final used = {for (final title in titles) title.entry.status};
      _shown = ListStatus.values.firstWhere(used.contains);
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
                    ..._body(state, layout),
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
                      child: _MessageBar(message: message, working: _working),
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

  List<Widget> _body(AsyncValue<List<ListedTitle>> state, ListLayout layout) {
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

    final titles = state.value;
    final signIn =
        state.hasError && failureAction(state.error!) == FailureAction.signIn;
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
          : [
              one(
                DefaultTextStyle.merge(
                  style: theme.textTheme.titleMedium,
                  child: ButtonStatus(_labels.loadingLabel),
                ),
              ),
            ];
    }
    // Also while it reads again: its button keeps the focus.
    final stale = state.hasError
        ? one(
            _StaleLine(
              action: signIn
                  ? _labels.errorSignInAgain
                  : _labels.loadErrorRetry,
              onAction: signIn ? widget.onSignIn : _retry,
            ),
          )
        : null;
    if (titles.isEmpty) {
      return [
        ?stale,
        one(top: stale == null ? 0 : 18, words(_labels.listEmpty)),
        one(top: 18, button(_labels.searchTitle, widget.onSearch)),
      ];
    }
    final shown = _shown!;
    final rows = _of(shown);
    final places = {
      for (final (i, title) in rows.indexed)
        ValueKey('list-row-${title.entry.workId}'): i,
    };
    return [
      ?stale,
      one(
        top: stale == null ? 0 : 18,
        ArrowGroup(
          label: _labels.listStatus,
          count: ListStatus.values.length,
          chosen: shown.index,
          builder: (context, nodes) => Wrap(
            spacing: TiedSpacing.sm,
            runSpacing: TiedSpacing.sm,
            children: [
              for (final status in ListStatus.values)
                _StatusButton(
                  key: ValueKey('list-${status.name}'),
                  word: statusWord(_labels, status),
                  count: titles.where((t) => t.entry.status == status).length,
                  chosen: status == shown,
                  focusNode: nodes[status.index],
                  onPressed: () => _show(status),
                ),
            ],
          ),
        ),
      ),
      const SliverToBoxAdapter(child: SizedBox(height: 20)),
      if (rows.isEmpty)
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

/// One of the five statuses, and how many titles have it.
class _StatusButton extends StatelessWidget {
  const _StatusButton({
    super.key,
    required this.word,
    required this.count,
    required this.chosen,
    required this.focusNode,
    required this.onPressed,
  });

  final String word;
  final int count;
  final bool chosen;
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
          radius: TiedSizes.button / 2,
          child: OutlinedButton(
            focusNode: focusNode,
            style: OutlinedButton.styleFrom(
              foregroundColor: ink,
              backgroundColor: chosen ? palette.accent : null,
              shape: const StadiumBorder(),
              side: BorderSide(
                color: chosen ? palette.accent : palette.onSurfaceMuted,
                width: TiedSizes.stateOutline,
              ),
            ),
            onPressed: onPressed,
            child: Text.rich(
              TextSpan(
                text: word,
                children: [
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
                '$count',
              ].join(AppLocalizations.of(context).listSeparator),
              style: style.copyWith(color: ink),
            ),
          ),
        ),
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
  const _MessageBar({required this.message, required this.working});

  final _Message message;
  final bool working;

  @override
  Widget build(BuildContext context) {
    final palette = TiedTheme.of(context).palette;
    final style = Theme.of(context).textTheme.titleMedium!
        .copyWith(color: palette.background);
    return Container(
      key: const ValueKey('list-message'),
      constraints: const BoxConstraints(minHeight: 56, maxWidth: 420),
      padding: const EdgeInsets.fromLTRB(18, 4, 6, 4),
      decoration: BoxDecoration(
        color: palette.onSurface,
        borderRadius: BorderRadius.circular(TiedRadii.card),
      ),
      child: Row(
        children: [
          Expanded(
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.spaceBetween,
              spacing: TiedSpacing.md,
              children: [
                Semantics(
                  container: true,
                  liveRegion: true,
                  // Changes while it works, so that a second failure is
                  // read out too.
                  child: DefaultTextStyle.merge(
                    style: style,
                    child: working
                        ? ButtonStatus(
                            AppLocalizations.of(context).sessionSaving,
                          )
                        : Text(message.text),
                  ),
                ),
                if (message.action case final action?)
                  TiedFocusRing(
                    inside: true,
                    color: palette.background,
                    child: TextButton(
                      key: const ValueKey('list-message-action'),
                      style: TextButton.styleFrom(
                        foregroundColor: palette.background,
                        minimumSize: const Size(48, 48),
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
              ],
            ),
          ),
        ],
      ),
    );
  }
}
