import '../data/data_errors.dart';
import 'app_localizations.dart';

/// The line that explains [error] to a person, under a title that says what
/// happened to their data (`loadErrorTitle`, `errorNotSavedTitle`).
///
/// Takes any object because `AsyncValue.error` is one: what is not a
/// [DataFailure] reads as unexpected, and `toString()` is never shown.
String failureText(AppLocalizations labels, Object error) =>
    switch (error is DataFailure ? error.kind : FailureKind.unexpected) {
      FailureKind.offline => labels.errorOffline,
      FailureKind.timeout => labels.errorTimeout,
      FailureKind.authExpired => labels.errorAuthExpired,
      FailureKind.tooManyRequests => labels.errorTooManyRequests,
      FailureKind.server => labels.errorServer,
      FailureKind.notFound => labels.errorNotFound,
      FailureKind.refused => labels.errorRefused,
      FailureKind.unexpected => labels.errorUnexpected,
    };
