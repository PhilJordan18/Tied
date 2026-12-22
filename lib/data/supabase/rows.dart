import '../data_errors.dart';

/// Reading what PostgREST returns: a row that is not what was agreed is a
/// failure. The row itself is never put in the error: it may hold a token.

List<T> rowsOf<T extends Object>(
  List<dynamic> rows,
  T? Function(Object? row) read,
) => [
  for (final row in rows)
    read(row) ?? (throw const DataFailure(FailureKind.unexpected)),
];

/// The one row expected.
T rowOf<T extends Object>(List<dynamic> rows, T? Function(Object? row) read) =>
    rows.length == 1
    ? rowsOf(rows, read).single
    : throw const DataFailure(FailureKind.unexpected);

final _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  caseSensitive: false,
);

/// [id], or "not found" before anything is sent: an address can carry
/// anything, and the database refuses what is not a UUID with a raw error.
String checkedUuid(String id) =>
    _uuid.hasMatch(id) ? id : throw const DataFailure(FailureKind.notFound);
