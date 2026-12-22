import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:tied/data/data_errors.dart';

/// Third acceptance criterion of #76: transport errors to typed errors.
void main() {
  final errors = <Object, FailureKind>{
    http.ClientException('Failed host lookup'): FailureKind.offline,
    TimeoutException('slow'): FailureKind.timeout,
    const DataNotFoundError('room', 'x'): FailureKind.notFound,
    const InvalidDataRequestError('x'): FailureKind.refused,
    const DataSourceNotAvailableError(repository: 'rooms', deliveredBy: '#72'):
        FailureKind.unexpected,
    const FormatException('not JSON'): FailureKind.unexpected,
    StateError('a bug'): FailureKind.unexpected,
  };
  for (final MapEntry(key: error, value: kind) in errors.entries) {
    test('${error.runtimeType} is ${kind.name}', () {
      final failure = failureFrom(error);
      expect(failure.kind, kind);
      // A typed failure goes through as it is; anything else is its cause.
      expect(error is DataFailure ? failure : failure.cause, same(error));
    });
  }

  const statuses = {
    400: FailureKind.refused,
    401: FailureKind.authExpired,
    403: FailureKind.notFound,
    404: FailureKind.notFound,
    409: FailureKind.refused,
    429: FailureKind.tooManyRequests,
    499: FailureKind.refused,
    500: FailureKind.server,
    503: FailureKind.server,
    599: FailureKind.server,
    302: FailureKind.unexpected,
  };
  for (final MapEntry(key: status, value: kind) in statuses.entries) {
    test('HTTP $status is ${kind.name}', () {
      expect(failureFromStatus(status).kind, kind);
    });
  }

  test('toString tells a developer the kind and the cause', () {
    expect('${failureFromStatus(503)}', 'DataFailure: server (HTTP 503)');
  });
}
