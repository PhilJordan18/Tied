/// The data source is `supabase`, but no Supabase-backed class exists yet for
/// this repository. Never replaced by fixtures: that would be a silent
/// fallback (decision record 0004).
class DataSourceNotAvailableError implements Exception {
  const DataSourceNotAvailableError({
    required this.repository,
    required this.deliveredBy,
  });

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
class DataNotFoundError implements Exception {
  const DataNotFoundError(this.what, this.id);

  final String what;
  final String id;

  @override
  String toString() => 'DataNotFoundError: no $what "$id".';
}

/// A write that the rules refuse, for example an attendee who is not a member
/// of the room.
class InvalidDataRequestError implements Exception {
  const InvalidDataRequestError(this.message);

  final String message;

  @override
  String toString() => 'InvalidDataRequestError: $message';
}
