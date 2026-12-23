import 'data_errors.dart';

/// The longest a person waits for one operation, retries included: the
/// design leaves "loading" and "saving" for the error state after 8 seconds.
const operationBudget = Duration(seconds: 8);

const _pauses = [Duration(milliseconds: 500), Duration(seconds: 2)];

const _worthRetrying = {
  FailureKind.offline,
  FailureKind.timeout,
  FailureKind.server,
};

/// Runs [attempt] under the retry rule of #76 and throws only [DataFailure].
///
/// [idempotent] is true for a read, or for a write that carries an
/// idempotency key: running it twice then has the effect of running it once.
/// Such an operation is retried at most twice, when Tied could not be reached
/// or failed. Any other write is attempted once, whatever happens.
///
/// When the budget ends, the attempt under way is abandoned, not cancelled:
/// a write may still have reached the server.
///
/// [stillWanted], when given, is asked after each pause: once it says no,
/// for a search the person replaced (#33), no further attempt is made.
/// The attempt already sent is not cancelled: the caller ignores the answer
/// and the error of a replaced operation.
Future<T> withRetry<T>(
  Future<T> Function() attempt, {
  required bool idempotent,
  bool Function()? stillWanted,
}) {
  DataFailure? last;
  var expired = false;

  Future<T> run() async {
    for (var retries = 0; ; retries++) {
      try {
        return await attempt();
      } on Object catch (error, stackTrace) {
        final failure = last = failureFrom(error);
        if (!idempotent ||
            retries == _pauses.length ||
            !_worthRetrying.contains(failure.kind)) {
          Error.throwWithStackTrace(failure, stackTrace);
        }
      }
      await Future<void>.delayed(_pauses[retries]);
      if (expired || stillWanted?.call() == false) throw last!;
    }
  }

  return run().timeout(
    operationBudget,
    onTimeout: () {
      expired = true;
      throw last ?? const DataFailure(FailureKind.timeout);
    },
  );
}

/// For the `retry` of a `ProviderScope`. Riverpod retries a failed provider up
/// to ten times by default, behind the screen's back; here [withRetry] is the
/// only automatic retry.
Duration? noProviderRetry(int retryCount, Object error) => null;
