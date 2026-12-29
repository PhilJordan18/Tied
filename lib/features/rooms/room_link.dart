import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../app/app_routes.dart';
import '../../app/screens/placeholder_screen.dart' show PageHeading;
import '../../components/big_form.dart';
import '../../components/state_views.dart';
import '../../data/data_errors.dart';
import '../../data/invitations_repository.dart';
import '../../data/repository_providers.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/failure_text.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_tokens.dart';
import 'confirm_sheet.dart';
import 'room_provider.dart';

/// Opens the share sheet of the phone. Null where there is none: the page
/// then only copies.
final shareLinkProvider =
    Provider<Future<void> Function(String link, Rect? from)?>(
      (ref) => kIsWeb
          ? null
          : switch (defaultTargetPlatform) {
              TargetPlatform.iOS || TargetPlatform.android =>
                (link, from) => SharePlus.instance.share(
                  // Not `uri`: iOS would open the address for a preview.
                  ShareParams(text: link, sharePositionOrigin: from),
                ),
              _ => null,
            },
    );

/// [date] on the device's calendar: "29 déc.".
String shortDay(BuildContext context, DateTime date) =>
    MaterialLocalizations.of(context).formatShortMonthDay(date.toLocal());

/// Whether nothing is open over the page of [context]. Sheets open over the
/// tabs: each navigator above has its say.
bool onTop(BuildContext context) {
  final route = ModalRoute.of(context);
  return route == null || route.isCurrent && onTop(route.navigator!.context);
}

/// Creating, checking and ending the link of a room (#16), for the two pages
/// that do it. The link stays in the memory of the page that created it.
mixin RoomLinkActions<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  String get roomId;

  /// Called when an action failed, for the page to show it moves.
  void linkRefused() {}

  /// The link this page created and is showing, or null.
  NewInvitation? link;

  /// Whether [link] was ended or replaced since.
  bool linkEnded = false;
  bool creatingLink = false;
  bool endingLink = false;

  /// Whether the page is doing something else that ends the link.
  bool get otherwiseBusy => false;

  /// Reading the link again before asking whether to end it.
  bool checkingLink = false;

  /// What to say of the last action, or null.
  ({String title, String message, bool signIn, bool retry})? linkProblem;

  /// On the button that creates a link: it is there before and after.
  final createLinkFocus = FocusNode();

  /// On the button that ends it.
  final endLinkFocus = FocusNode();
  late final AppLifecycleListener _lifecycle;
  bool _busy = false;
  int _turn = 0;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        checkLink();
        readRequests();
        // The person may not be in it any more.
        ref
          ..invalidate(archiveRequestProvider(roomId))
          ..invalidate(roomProvider(roomId));
      },
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    createLinkFocus.dispose();
    endLinkFocus.dispose();
    super.dispose();
  }

  AppLocalizations get _labels => AppLocalizations.of(context);

  bool works(Invitation? invitation) => invitation != null && invitation.live;

  /// To call from `build`. The other page of the room may be open under this
  /// one, and replace or end the link shown here.
  void watchLink() {
    if (link == null) return; // Only its creator has one.
    ref.listen(newestInvitationProvider(roomId), (_, next) {
      if (!next.isLoading && !next.hasError) _compare(next.value);
    });
  }

  void _compare(Invitation? newest) {
    final shown = link;
    if (shown == null || linkEnded) return;
    if (newest?.id == shown.id && works(newest)) return;
    setState(() => linkEnded = true);
    // The button that had the focus is gone.
    focusOn(createLinkFocus);
  }

  Future<Invitation?> readNewest() =>
      ref.refresh(newestInvitationProvider(roomId).future);

  /// Reads again who asks to join: a link takes its requests with it.
  void readRequests() => ref.invalidate(joinRequestsProvider(roomId));

  /// How many requests would close, or null when nobody knows.
  Future<int?> countWaiting() async {
    try {
      final waiting = await ref
          .read(joinRequestsRepositoryProvider)
          .waiting(roomId);
      return waiting.length;
    } on Object {
      return null; // The sheet says so; the person decides.
    }
  }

  /// Asks, and asks again when more people wait than what was said.
  Future<bool> _sure(bool replace, bool live, int? waiting) async {
    final sure = await askToEndLink(
      context,
      replace: replace,
      live: live,
      waiting: waiting,
    );
    if (!sure || waiting == null) return sure;
    final now = await countWaiting();
    if (!mounted) return false;
    return now == null || now <= waiting || await _sure(replace, live, now);
  }

  Future<void> createLink() async {
    if (_busy || otherwiseBusy) return;
    _busy = true;
    _turn++;
    setState(() {
      creatingLink = true;
      linkProblem = null;
    });
    String? before;
    var sent = false;
    try {
      // Before anything is sent: the link of today must not end for nothing.
      if (ref.read(publicAddressProvider) == null) {
        const error = PublicAddressMissingError();
        debugPrint('$error');
        throw error;
      }
      final count = countWaiting();
      final newest = await readNewest();
      final waiting = await count;
      if (!mounted) return;
      before = newest?.id;
      if (works(newest) || waiting != 0) {
        setState(() => creatingLink = false);
        final sure = await _sure(true, works(newest), waiting);
        if (!sure || !mounted) return;
        setState(() => creatingLink = true);
      }
      sent = true;
      final created = await ref
          .read(invitationsRepositoryProvider)
          .create(roomId);
      if (!mounted) return;
      setState(() {
        link = created;
        linkEnded = false;
      });
      checkLink().ignore();
    } on Object catch (error) {
      if (!mounted) return;
      _fail(_labels.linkNotCreatedTitle, error, creating: true);
      if (sent) _lookForLost(before, _turn).ignore();
    } finally {
      _busy = false;
      if (mounted) {
        readRequests();
        setState(() => creatingLink = false);
        // Working, the button could not keep the focus.
        if (link == null || linkEnded) focusOn(createLinkFocus);
      }
    }
  }

  /// After a failure nobody knows whether the server created the link.
  Future<void> _lookForLost(String? before, int turn) async {
    final Invitation? newest;
    try {
      newest = await readNewest();
    } on Object {
      return;
    }
    if (!mounted || turn != _turn) return;
    if (works(newest) && newest?.id != before) {
      setState(
        () => linkProblem = (
          title: _labels.linkLostTitle,
          message: _labels.linkLostBody,
          signIn: false,
          retry: false,
        ),
      );
    }
  }

  void _fail(
    String title,
    Object error, {
    bool creating = false,
    String? before,
  }) {
    final action = failureAction(error);
    setState(
      () => linkProblem = (
        title: title,
        message: [?before, failureText(_labels, error)].join(' '),
        signIn: action == FailureAction.signIn,
        retry: creating && action == FailureAction.retry,
      ),
    );
    // The room is not what this page thinks: archived, or lost.
    if (action == FailureAction.leave) ref.invalidate(roomProvider(roomId));
    linkRefused();
  }

  /// A call that was given up can still reach the server later, and end the
  /// link on screen. Read again after each creation, each copy or share, and
  /// when the app comes back to the front.
  Future<void> checkLink() async {
    final shown = link;
    if (shown == null) {
      ref.invalidate(newestInvitationProvider(roomId));
      return;
    }
    final Invitation? newest;
    try {
      newest = await readNewest();
    } on Object {
      return;
    }
    if (mounted && link == shown) _compare(newest);
  }

  void closeLink() {
    _turn++;
    setState(() {
      link = null;
      linkProblem = null;
    });
    readRequests();
    focusOn(createLinkFocus);
  }

  Future<void> endLink() async {
    if (_busy || otherwiseBusy) return;
    _busy = true;
    _turn++;
    setState(() {
      checkingLink = true;
      linkProblem = null;
    });
    try {
      // Another device may have replaced the link of the page.
      final count = countWaiting();
      final newest = await readNewest();
      final waiting = await count;
      if (!mounted) return;
      setState(() => checkingLink = false);
      if (!works(newest)) return focusOn(createLinkFocus);
      final sure = await _sure(false, true, waiting);
      if (!mounted) return;
      if (!sure) return focusOn(endLinkFocus);
      setState(() => endingLink = true);
      await ref.read(invitationsRepositoryProvider).revoke(newest!.id);
      if (!mounted) return;
      try {
        final other = await readNewest();
        if (mounted && works(other)) {
          setState(
            () => linkProblem = (
              title: _labels.linkOtherTitle,
              message: _labels.linkOtherBody,
              signIn: false,
              retry: false,
            ),
          );
          return focusOn(endLinkFocus);
        }
      } on Object {
        // The page then says that it does not know.
      }
      if (mounted) focusOn(createLinkFocus);
    } on Object catch (error) {
      if (!mounted) return;
      _fail(_labels.linkNotEndedTitle, error, before: _labels.linkNotEndedBody);
      focusOn(endLinkFocus);
      _lookIfEnded(_turn).ignore();
    } finally {
      _busy = false;
      if (mounted) {
        readRequests();
        setState(() => checkingLink = endingLink = false);
      }
    }
  }

  /// After a failure the server may have ended the link all the same.
  Future<void> _lookIfEnded(int turn) async {
    final Invitation? newest;
    try {
      newest = await readNewest();
    } on Object {
      return;
    }
    if (!mounted || turn != _turn || works(newest)) return;
    setState(() => linkProblem = null);
    focusOn(createLinkFocus);
  }

  /// Reads the link again after a read that failed.
  void retryLink() {
    setState(() => linkProblem = null);
    ref.invalidate(newestInvitationProvider(roomId));
  }

  void focusOn(FocusNode node) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        // Not from under a sheet or a page opened meanwhile.
        if (mounted && onTop(context)) node.requestFocus();
      });

  /// The last problem, or nothing.
  Widget buildLinkProblem() {
    final problem = linkProblem;
    if (problem == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: TiedSpacing.lg),
      child: StateCard(
        title: problem.title,
        message: problem.message,
        actionLabel: problem.signIn ? _labels.errorSignInAgain : null,
        onAction: problem.signIn ? signInAgain : null,
      ),
    );
  }

  void signInAgain() => ref.read(authClientProvider).signOut();

  /// The button that creates a link, with [label] at rest.
  Widget buildCreateLink(String label, {bool secondary = false}) {
    final theme = Theme.of(context);
    final child = creatingLink
        ? ButtonStatus(_labels.linkCreating)
        : Text(linkProblem?.retry ?? false ? _labels.loadErrorRetry : label);
    final onPressed =
        creatingLink || endingLink || checkingLink || otherwiseBusy
        ? null
        : createLink;
    const key = ValueKey('link-create');
    return SizedBox(
      width: double.infinity,
      child: TiedFocusRing(
        child: secondary
            ? OutlinedButton(
                key: key,
                focusNode: createLinkFocus,
                onPressed: onPressed,
                child: child,
              )
            : FilledButton(
                key: key,
                focusNode: createLinkFocus,
                style: bigButtonStyle(theme, working: creatingLink),
                onPressed: onPressed,
                child: child,
              ),
      ),
    );
  }

  /// The link that was just created: copy it or share it, once.
  Widget buildLink(NewInvitation link) => linkEnded
      ? Column(
          key: const ValueKey('link-ended'),
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              liveRegion: true,
              child: PageHeading(title: _labels.linkEndedTitle),
            ),
            const SizedBox(height: TiedSpacing.md),
            Text(
              _labels.linkEndedBody,
              style: Theme.of(context).textTheme.bodyLarge,
            ),
            const SizedBox(height: TiedSpacing.xl),
            buildLinkProblem(),
            buildCreateLink(_labels.linkCreateNew),
          ],
        )
      : _LinkReady(
          key: ValueKey(link.id),
          url: ref
              .read(publicAddressProvider)!
              .resolve(AppPaths.invitation(link.token))
              .toString(),
          expiresAt: link.expiresAt,
          share: ref.watch(shareLinkProvider),
          onUsed: checkLink,
        );
}

class _LinkReady extends StatefulWidget {
  const _LinkReady({
    super.key,
    required this.url,
    required this.expiresAt,
    required this.share,
    required this.onUsed,
  });

  final String url;
  final DateTime expiresAt;
  final Future<void> Function(String link, Rect? from)? share;

  /// The link has just left the app.
  final VoidCallback onUsed;

  @override
  State<_LinkReady> createState() => _LinkReadyState();
}

class _LinkReadyState extends State<_LinkReady> {
  final _shareKey = GlobalKey();
  final _first = FocusNode();
  bool _copied = false;
  ({String title, String? message})? _problem;

  @override
  void initState() {
    super.initState();
    // The button that was pressed is gone. Not `autofocus`: it gives way to
    // whatever had the focus before.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _first.requestFocus();
    });
  }

  @override
  void dispose() {
    _first.dispose();
    super.dispose();
  }

  Future<void> _copy() async {
    var copied = true;
    try {
      await Clipboard.setData(ClipboardData(text: widget.url));
    } on Object {
      copied = false;
    }
    if (!mounted) return;
    final labels = AppLocalizations.of(context);
    setState(() {
      _copied = copied;
      _problem = copied
          ? null
          : (
              title: labels.linkNotCopiedTitle,
              message: labels.linkNotCopiedBody,
            );
    });
    if (!copied) return;
    // The button already says so the second time.
    SemanticsService.sendAnnouncement(
      View.of(context),
      labels.linkCopied,
      Directionality.of(context),
    ).ignore();
    widget.onUsed();
  }

  Future<void> _share() async {
    final box = _shareKey.currentContext?.findRenderObject() as RenderBox?;
    try {
      await widget.share!(
        widget.url,
        box == null ? null : box.localToGlobal(Offset.zero) & box.size,
      );
    } on Object {
      if (!mounted) return;
      final labels = AppLocalizations.of(context);
      setState(() => _problem = (title: labels.errorUnexpected, message: null));
      return;
    }
    if (!mounted) return;
    setState(() => _problem = null);
    widget.onUsed();
  }

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final problem = _problem;
    final copy = _copied
        ? ButtonStatus(labels.linkCopied, done: true)
        : Text(labels.linkCopy);
    const copyKey = ValueKey('link-copy');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          liveRegion: true,
          child: PageHeading(title: labels.linkReadyTitle),
        ),
        const SizedBox(height: TiedSpacing.md),
        Text(
          labels.linkReadyBody(shortDay(context, widget.expiresAt)),
          style: theme.textTheme.bodyLarge,
        ),
        const SizedBox(height: TiedSpacing.sm),
        Semantics(
          liveRegion: true,
          child: Text(
            labels.linkReadyOnce,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(height: TiedSpacing.xl),
        if (problem != null) ...[
          StateCard(title: problem.title, message: problem.message),
          const SizedBox(height: TiedSpacing.lg),
        ],
        if (widget.share != null) ...[
          SizedBox(
            key: _shareKey,
            width: double.infinity,
            child: TiedFocusRing(
              child: FilledButton(
                key: const ValueKey('link-share'),
                focusNode: _first,
                style: bigButtonStyle(theme),
                onPressed: _share,
                child: Text(labels.linkShare),
              ),
            ),
          ),
          const SizedBox(height: TiedSpacing.md),
        ],
        SizedBox(
          width: double.infinity,
          child: TiedFocusRing(
            child: widget.share != null
                ? OutlinedButton(key: copyKey, onPressed: _copy, child: copy)
                : FilledButton(
                    key: copyKey,
                    focusNode: _first,
                    style: bigButtonStyle(theme),
                    onPressed: _copy,
                    child: copy,
                  ),
          ),
        ),
      ],
    );
  }
}
