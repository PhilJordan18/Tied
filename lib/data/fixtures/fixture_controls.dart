/// Test controls of the fixture repositories: a delay before each answer and
/// a failure thrown instead of it, to exercise loading and error states.
///
/// Off by default. The only way to turn them on is to override
/// `fixtureControlsProvider` in a test: no build-time value, setting or menu
/// reaches them.
class FixtureControls {
  const FixtureControls({this.delay = Duration.zero, this.failure});

  final Duration delay;

  /// Makes every repository call fail when not null, as the `cause` of a
  /// `DataFailure`.
  final Object? failure;
}
