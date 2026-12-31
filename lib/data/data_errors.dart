import 'dart:async' show TimeoutException;

import 'package:http/http.dart' show ClientException;
import 'package:supabase_flutter/supabase_flutter.dart'
    show
        AuthException,
        AuthRetryableFetchException,
        FunctionException,
        FunctionsFetchException,
        PostgrestException;

import 'sessions_repository.dart' show SessionRefusal, SessionRefused;

/// What went wrong, as far as a person is concerned. Each kind has its text
/// in `lib/l10n/failure_text.dart`.
enum FailureKind {
  /// Tied could not be reached. On the web a browser does not say why, so
  /// this is never proof that the device has no network.
  offline,
  timeout,
  authExpired,

  /// Too many attempts (HTTP 429). Never retried automatically.
  tooManyRequests,
  server,

  /// Missing, or not for this person (HTTP 404 and 403). One kind for both, so
  /// nobody learns that something they may not see exists.
  notFound,

  /// The server or a rule said no: sending the same thing again is useless.
  refused,
  unexpected,
}

/// The only error a repository lets out, and the only one a screen handles
/// (`lib/data/README.md`). [cause] and [toString] are for developers.
class DataFailure implements Exception {
  const DataFailure(this.kind, [this.cause]);

  final FailureKind kind;
  final Object? cause;

  @override
  String toString() => 'DataFailure: ${kind.name} ($cause)';
}

/// Turns whatever a repository caught into a [DataFailure]. Called by
/// repositories, never by a screen.
///
/// `package:http` reports a socket failure as a [ClientException] on every
/// platform, so nothing here needs `dart:io`, which the web does not have.
/// The exceptions of another transport are added here by the card that brings
/// it.
DataFailure failureFrom(Object error) => switch (error) {
  DataFailure() => error,
  TimeoutException() => DataFailure(FailureKind.timeout, error),
  ClientException() => DataFailure(FailureKind.offline, error),
  // A success nobody could read: the SDK puts the whole answer in the message,
  // and that of `create_invitation` holds a working link.
  PostgrestException(:final code?)
      when code.length == 3 && code.startsWith('2') =>
    const DataFailure(FailureKind.unexpected),
  PostgrestException() => DataFailure(_postgrestKind(error), error),
  // The SDK refreshes an expired session before it sends a request.
  AuthRetryableFetchException() => DataFailure(FailureKind.offline, error),
  AuthException() => DataFailure(FailureKind.authExpired, error),
  // Edge Functions (#33): the request never left, or the function answered.
  FunctionsFetchException() => DataFailure(FailureKind.offline, error),
  FunctionException(:final status) => DataFailure(
    failureFromStatus(status).kind,
    error,
  ),
  _ => DataFailure(FailureKind.unexpected, error),
};

/// PostgREST gives its own code, the SQLSTATE of the database, or the HTTP
/// status when the answer had no body it could read.
FailureKind _postgrestKind(PostgrestException error) {
  final code = error.code ?? '';
  if (code.length == 3) {
    return failureFromStatus(int.tryParse(code) ?? 0).kind;
  }
  return switch (code) {
    'PGRST301' || 'PGRST302' || 'PGRST303' => FailureKind.authExpired,
    'PGRST000' || 'PGRST001' || 'PGRST002' || 'PGRST003' => FailureKind.server,
    // The functions of #73 raise it for a missing session too.
    '42501' when error.message == 'not_authenticated' =>
      FailureKind.authExpired,
    '42501' => FailureKind.notFound,
    'P0001' => FailureKind.refused,
    _ => switch (code.length == 5 ? code.substring(0, 2) : '') {
      '22' || '23' => FailureKind.refused,
      '08' || '40' || '53' || '57' || '58' => FailureKind.server,
      _ => FailureKind.unexpected,
    },
  };
}

/// The database's own refusal `room_unavailable` (42501): the person is not
/// in the room, or it is gone. Still [FailureKind.notFound] everywhere; only
/// a caller that must tell it from a passing 404 asks (#50).
bool isRoomUnavailable(DataFailure failure) => switch (failure.cause) {
  PostgrestException(code: '42501', message: 'room_unavailable') => true,
  _ => false,
};

/// The database's own refusal `session_deleted` (#256): the session this key
/// saved had arrived, and someone deleted it since. Told only to who saved it.
/// The fixtures say it without the server's cause.
bool isSessionDeleted(DataFailure failure) => switch (failure) {
  SessionRefused(refusal: SessionRefusal.deleted) => true,
  DataFailure(cause: PostgrestException(message: 'session_deleted')) => true,
  _ => false,
};

/// The failure an HTTP error status stands for.
DataFailure failureFromStatus(int status) => DataFailure(switch (status) {
  401 => FailureKind.authExpired,
  403 || 404 => FailureKind.notFound,
  429 => FailureKind.tooManyRequests,
  >= 400 && < 500 => FailureKind.refused,
  >= 500 && < 600 => FailureKind.server,
  _ => FailureKind.unexpected,
}, 'HTTP $status');

/// The data source is `supabase`, but no Supabase-backed class exists yet for
/// this repository. Never replaced by fixtures: that would be a silent
/// fallback (decision record 0004).
class DataSourceNotAvailableError extends DataFailure {
  const DataSourceNotAvailableError({
    required this.repository,
    required this.deliveredBy,
  }) : super(FailureKind.unexpected);

  /// The repository that was asked for, for example `sessions`.
  final String repository;

  /// The card that will deliver the Supabase-backed class.
  final String deliveredBy;

  @override
  String toString() =>
      'DataSourceNotAvailableError: the $repository repository has no '
      'Supabase implementation yet ($deliveredBy). Use '
      'TIED_DATA_SOURCE=fixtures until then.';
}

/// Something asked for by identifier does not exist.
class DataNotFoundError extends DataFailure {
  const DataNotFoundError(this.what, this.id) : super(FailureKind.notFound);

  final String what;
  final String id;

  @override
  String toString() => 'DataNotFoundError: no $what "$id".';
}

/// A write that the rules refuse, for example an attendee who is not a member
/// of the room.
class InvalidDataRequestError extends DataFailure {
  const InvalidDataRequestError(this.message) : super(FailureKind.refused);

  final String message;

  @override
  String toString() => 'InvalidDataRequestError: $message';
}

/// The build does not say where a link would lead.
class PublicAddressMissingError extends DataFailure {
  const PublicAddressMissingError() : super(FailureKind.unexpected);

  @override
  String toString() =>
      'PublicAddressMissingError: TIED_PUBLIC_ADDRESS is missing or is not '
      'an https origin. No invitation link was created.';
}
