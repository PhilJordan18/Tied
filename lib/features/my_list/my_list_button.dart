import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../components/big_form.dart' show ButtonStatus;
import '../../components/state_views.dart';
import '../../data/catalog_repository.dart' show TitleKind;
import '../../data/data_errors.dart';
import '../../data/my_list_repository.dart';
import '../../data/repository_providers.dart';
import '../../data/work_repository.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_tokens.dart';
import '../rooms/confirm_sheet.dart' show showTiedSheet;
import 'my_list_provider.dart';
import 'my_list_words.dart';
import 'status_sheet.dart';

/// One title in the person's list, null when it is not there. A read that
/// fails is not said: adding reads again first.
final titleEntryProvider = AsyncNotifierProvider.autoDispose
    .family<TitleEntry, ListEntry?, String>(
      TitleEntry.new,
      retry: (_, _) => null,
    );

class TitleEntry extends AsyncNotifier<ListEntry?> {
  TitleEntry(this.workId);

  final String workId;

  MyListRepository get _repository => ref.read(myListRepositoryProvider);

  @override
  Future<ListEntry?> build() =>
      ref.watch(myListRepositoryProvider).entry(workId);

  /// Adds it as planned. One that is there already keeps its status.
  Future<void> add() async {
    final repository = _repository;
    ListStatus status;
    try {
      status = await repository.add(workId, ListStatus.planned);
    } on DataFailure {
      // Only the answer may be lost: what the server holds says it.
      final now = await entryOrNull(repository, workId);
      if (now == null) rethrow;
      status = now.status;
    }
    await _settle((workId: workId, status: status, seen: 0, total: null));
  }

  Future<void> change(ListStatus status) async {
    final repository = _repository;
    await sendOnce(
      ref,
      repository,
      workId,
      () => repository.change(workId, status),
      made: (now) => now?.status == status,
    );
    final before = ref.mounted ? state.value : null;
    await _settle((
      workId: workId,
      status: status,
      seen: before?.seen ?? 0,
      total: before?.total,
    ));
  }

  Future<void> remove() async {
    final repository = _repository;
    await sendOnce(
      ref,
      repository,
      workId,
      () => repository.remove(workId),
      made: (now) => now == null,
    );
    await _settle(null);
  }

  /// [now] is what was written: it stays if the read that follows fails.
  Future<void> _settle(ListEntry? now) async {
    if (!ref.mounted) return;
    state = AsyncData(now);
    ref.invalidateSelf();
    try {
      await future;
    } on Object {
      // Written all the same.
    }
  }
}

/// On the page of a title (#21): adds it to the person's list, then carries
/// its status and opens the sheet that changes it.
class MyListButton extends ConsumerStatefulWidget {
  const MyListButton({
    super.key,
    required this.work,
    required this.onProblem,
    required this.onSignIn,
  });

  final Work work;

  /// What went wrong, for the page to show; null once it no longer holds.
  final ValueChanged<String?> onProblem;
  final VoidCallback onSignIn;

  @override
  ConsumerState<MyListButton> createState() => _MyListButtonState();
}

class _MyListButtonState extends ConsumerState<MyListButton> {
  late final AppLifecycleListener _lifecycle;
  bool? _visible;
  bool _sending = false;
  bool _signIn = false;

  /// The sheet that is open: it says itself what went wrong.
  Object? _sheet;

  TitleEntry get _entry =>
      ref.read(titleEntryProvider(widget.work.id).notifier);
  AppLocalizations get _labels => AppLocalizations.of(context);

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _readAgain);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The page stays alive behind the other tabs, where the list changes.
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible && _visible == false) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _readAgain());
    }
    _visible = visible;
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  void _readAgain() {
    if (mounted) ref.invalidate(titleEntryProvider(widget.work.id));
  }

  /// What an earlier try said may no longer be true.
  void _onRead(AsyncValue<ListEntry?>? _, AsyncValue<ListEntry?> now) {
    if (_sending || now.isLoading || now.hasError) return;
    if (_signIn) setState(() => _signIn = false);
    if (now.value != null) widget.onProblem(null);
  }

  /// Null once it is done.
  Future<DataFailure?> _send(
    Future<void> Function() what, {
    required String problem,
    required String Function() done,
    Object? from,
  }) async {
    setState(() {
      _sending = true;
      _signIn = false;
    });
    widget.onProblem(null);
    DataFailure? failure;
    try {
      await what();
    } on DataFailure catch (error) {
      failure = error;
    }
    if (!mounted) return failure;
    setState(() => _sending = false);
    if (failure == null) {
      SemanticsService.sendAnnouncement(
        View.of(context),
        done(),
        Directionality.of(context),
      ).ignore();
    } else if (from == null || !identical(from, _sheet)) {
      setState(() => _signIn = failureAction(failure!) == FailureAction.signIn);
      widget.onProblem(problem);
    }
    return failure;
  }

  void _add() => _send(
    _entry.add,
    problem: _labels.listNotAdded,
    done: () => _spoken(
      ref.read(titleEntryProvider(widget.work.id)).value?.status ??
          ListStatus.planned,
    ),
  );

  Future<void> _edit(ListEntry entry) async {
    widget.onProblem(null);
    final sheet = _sheet = Object();
    final work = widget.work;
    await showTiedSheet<void>(
      context,
      StatusSheet(
        title: (
          entry: entry,
          work: (
            titles: work.titles,
            film: work.kind == TitleKind.film,
            airing: false,
          ),
        ),
        onChange: (status) => _send(
          () => _entry.change(status),
          problem: _labels.listNotChanged,
          done: () => _spoken(status),
          from: sheet,
        ),
        onRemove: () => _send(
          _entry.remove,
          problem: _labels.listNotRemoved,
          done: () => switch (work.titles.shown(
            Localizations.localeOf(context).languageCode,
          )) {
            final name? => _labels.listRemoved(name),
            null => _labels.listGoneRemoved,
          },
          from: sheet,
        ),
        onSignIn: widget.onSignIn,
      ),
    );
    if (identical(_sheet, sheet)) _sheet = null;
  }

  String _spoken(ListStatus status) => [
    _labels.shellMyList,
    statusWord(_labels, status),
  ].join(_labels.listSeparator);

  void _press(ListEntry? entry) {
    // A second tap while one is under way sends nothing more.
    if (_sending) return;
    if (_signIn) return widget.onSignIn();
    entry == null ? _add() : _edit(entry);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(titleEntryProvider(widget.work.id), _onRead);
    final entry = ref.watch(titleEntryProvider(widget.work.id)).value;
    return TiedFocusRing(
      child: OutlinedButton(
        key: const ValueKey('my-list-button'),
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: TiedSpacing.md,
          ),
        ),
        // Still pressable while it works, so that it keeps the focus.
        onPressed: () => _press(entry),
        child: _sending
            ? ButtonStatus(_labels.sessionSaving)
            : _signIn
            ? Text(_labels.errorSignInAgain, textAlign: TextAlign.center)
            : Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                spacing: 10,
                children: [
                  Icon(entry == null ? Icons.add : Icons.check, size: 18),
                  Flexible(
                    child: Text(
                      entry == null
                          ? _labels.shellMyList
                          : statusWord(_labels, entry.status),
                      semanticsLabel: entry == null
                          ? _labels.listAdd
                          : _spoken(entry.status),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
