import 'package:flutter/foundation.dart';

/// Debug builds only: `--dart-define=TIED_START_SIGNED_OUT=true` starts the
/// app with nobody signed in, to replay "sign in, then come back" before
/// real sign-in exists (#14). Ignored by every other build.
const startSignedOutVariable = 'TIED_START_SIGNED_OUT';

bool startSignedOutFromEnvironment() =>
    kDebugMode && const bool.fromEnvironment(startSignedOutVariable);
