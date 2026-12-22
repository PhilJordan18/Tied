import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/data_errors.dart';
import '../l10n/app_localizations.dart';
import '../l10n/failure_text.dart';
import '../theme/tied_focus_ring.dart';
import '../theme/tied_theme.dart';
import '../theme/tied_tokens.dart';
import 'dashed_border.dart';

/// The shared states of a screen (#6): loading, empty, error and
/// unknown. Three surfaces, three meanings: filled is content, a solid
/// outline is a confirmed fact, a dashed outline is unknown or not there yet.

enum StateSurface { solid, dashed }

/// A card that says a state in words, with at most one action.
///
/// It holds no wording of its own: the screen passes its texts.
class StateCard extends StatelessWidget {
  const StateCard({
    super.key,
    required this.title,
    this.message,
    this.actionLabel,
    this.onAction,
    this.surface = StateSurface.solid,
  }) : assert((actionLabel == null) == (onAction == null));

  /// Nothing to show yet: a dashed card, since nothing is there.
  const StateCard.empty({
    super.key,
    required this.title,
    this.message,
    this.actionLabel,
    this.onAction,
  }) : surface = StateSurface.dashed;

  final String title;
  final String? message;
  final String? actionLabel;
  final VoidCallback? onAction;
  final StateSurface surface;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = TiedTheme.of(context).palette;
    final content = Padding(
      padding: const EdgeInsets.all(TiedSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: theme.textTheme.titleMedium),
          if (message != null) ...[
            const SizedBox(height: TiedSpacing.xs),
            Text(
              message!,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: palette.onSurfaceMuted,
              ),
            ),
          ],
          if (onAction != null) ...[
            const SizedBox(height: TiedSpacing.md),
            TiedFocusRing(
              child: FilledButton(
                onPressed: onAction,
                child: Text(actionLabel!),
              ),
            ),
          ],
        ],
      ),
    );
    // Announced when it replaces what was on screen.
    return Semantics(
      container: true,
      liveRegion: true,
      child: SizedBox(
        width: double.infinity,
        child: switch (surface) {
          StateSurface.dashed => DashedBorder(
            color: palette.onSurfaceMuted,
            radius: TiedRadii.card,
            child: content,
          ),
          StateSurface.solid => DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(color: palette.onSurfaceMuted),
              borderRadius: BorderRadius.circular(TiedRadii.card),
            ),
            child: content,
          ),
        },
      ),
    );
  }
}

/// Grey shapes that stand for content while it loads. They do not move, so
/// nothing changes for a person who asked for reduced motion. The shapes are
/// faint, so "Loading" is also written, and a screen reader hears it once.
class LoadingSkeleton extends StatelessWidget {
  /// Rows of a list: a tile and two lines of text each.
  const LoadingSkeleton.rows({super.key, this.count = 3}) : _card = false;

  /// One card.
  const LoadingSkeleton.card({super.key}) : count = 1, _card = true;

  final int count;
  final bool _card;

  @override
  Widget build(BuildContext context) {
    final palette = TiedTheme.of(context).palette;
    Widget block(double? width, double height) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(TiedSpacing.sm),
      ),
    );
    final row = Padding(
      padding: const EdgeInsets.only(bottom: TiedSpacing.md),
      child: Row(
        children: [
          block(38, 52),
          const SizedBox(width: TiedSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                block(160, 14),
                const SizedBox(height: TiedSpacing.sm),
                block(96, 12),
              ],
            ),
          ),
        ],
      ),
    );
    return Semantics(
      container: true,
      liveRegion: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            AppLocalizations.of(context).loadingLabel,
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: palette.onSurfaceMuted),
          ),
          const SizedBox(height: TiedSpacing.md),
          if (_card)
            block(double.infinity, 96)
          else
            for (var i = 0; i < count; i++) row,
        ],
      ),
    );
  }
}

/// What a screen offers after a failed read (`lib/data/README.md`).
enum FailureAction { retry, signIn, leave }

/// Trying again is offered only where it can help.
FailureAction failureAction(Object error) =>
    switch (error is DataFailure ? error.kind : FailureKind.unexpected) {
      FailureKind.authExpired => FailureAction.signIn,
      FailureKind.notFound || FailureKind.refused => FailureAction.leave,
      FailureKind.offline ||
      FailureKind.timeout ||
      FailureKind.tooManyRequests ||
      FailureKind.server ||
      FailureKind.unexpected => FailureAction.retry,
    };

/// Shows loading, an error with the action that helps, an empty state or the content of an
/// asynchronous value, so that a screen does not rebuild that choice by
/// hand. Under [errorTitle] the person reads the cause in the words of #76
/// (`failureText`), never the error itself.
class AsyncStateView<T> extends StatelessWidget {
  const AsyncStateView({
    super.key,
    required this.value,
    required this.onRetry,
    required this.onSignIn,
    required this.leaveLabel,
    required this.onLeave,
    required this.errorTitle,
    this.isEmpty,
    this.empty,
    this.loading = const LoadingSkeleton.rows(),
    required this.builder,
  }) : assert((isEmpty == null) == (empty == null));

  final AsyncValue<T> value;
  final VoidCallback onRetry;

  /// For a session that has expired.
  final VoidCallback onSignIn;

  /// The way out of a page that trying again cannot open.
  final String leaveLabel;
  final VoidCallback onLeave;
  final String errorTitle;

  /// When it answers true for the loaded value, [empty] is shown instead.
  final bool Function(T value)? isEmpty;
  final Widget? empty;
  final Widget loading;
  final Widget Function(T value) builder;

  @override
  Widget build(BuildContext context) => value.when(
    // Retry shows the loading state, so the press has an effect.
    skipLoadingOnRefresh: false,
    loading: () => loading,
    error: (error, _) {
      final labels = AppLocalizations.of(context);
      final (label, onAction) = switch (failureAction(error)) {
        FailureAction.retry => (labels.loadErrorRetry, onRetry),
        FailureAction.signIn => (labels.errorSignInAgain, onSignIn),
        FailureAction.leave => (leaveLabel, onLeave),
      };
      return StateCard(
        title: errorTitle,
        message: failureText(labels, error),
        actionLabel: label,
        onAction: onAction,
      );
    },
    data: (data) => isEmpty?.call(data) ?? false ? empty! : builder(data),
  );
}
