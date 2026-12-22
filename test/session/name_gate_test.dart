import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/session/name_gate.dart';
import 'package:tied/session/session_gate.dart';

import '../app/support.dart';

void main() {
  late MemorySessionGate session;
  late FakeProfiles profiles;
  late NameGate gate;
  late int told;

  void start({String? member, String? name}) {
    session = MemorySessionGate(member);
    profiles = FakeProfiles(name)..hold = Completer();
    gate = NameGate(session, profiles);
    told = 0;
    gate.addListener(() => told++);
  }

  /// The clock of a widget test, which also fails on a timer left behind.
  void check(String name, Future<void> Function(WidgetTester clock) body) =>
      testWidgets(name, (clock) async {
        await body(clock);
        gate.dispose();
      });

  check('no name, answered in time after a sign-in: told', (clock) async {
    start();
    session.signIn('a');
    expect(gate.state, NameState.awaited);
    profiles.hold!.complete();
    await clock.pump();
    expect(gate.state, NameState.absent);
    expect(told, 1);
  });

  check('no name, answered after 2 seconds: kept, and nobody is told', (
    clock,
  ) async {
    start();
    session.signIn('a');
    await clock.pump(NameGate.patience);
    expect((gate.state, told), (NameState.unknown, 1));
    profiles.hold!.complete();
    await clock.pump();
    expect((gate.state, told), (NameState.absent, 1));
  });

  check('no name when the app reopens: kept, and nobody is told', (
    clock,
  ) async {
    start(member: 'a');
    expect(gate.state, NameState.unknown);
    profiles.hold!.complete();
    await clock.pump();
    expect((gate.state, told), (NameState.absent, 0));
  });

  check('a failure is not "no name", and ends the wait at once', (clock) async {
    start();
    session.signIn('a');
    profiles
      ..failure = const DataFailure(FailureKind.offline)
      ..hold!.complete();
    await clock.pump();
    expect((gate.state, told), (NameState.unknown, 1));
  });

  check('the name of the previous person never comes back', (clock) async {
    start(member: 'a', name: 'Anna');
    final late = profiles.hold!;
    profiles.hold = Completer();
    session.signOut();
    session.signIn('b');
    late.complete();
    await clock.pump();
    expect((gate.name, gate.state), (null, NameState.awaited));
    profiles
      ..name = 'Ben'
      ..hold!.complete();
    await clock.pump();
    expect(gate.name, 'Ben');
    session.signOut();
    expect((gate.name, gate.state), (null, NameState.unknown));
  });

  check('a saved name is told after onSaved, and an older answer is '
      'ignored', (clock) async {
    start(member: 'a');
    final read = profiles.hold!;
    profiles.hold = null;
    final order = <String>[];
    gate.addListener(() => order.add('told'));
    gate.save('Noah', onSaved: () async => order.add('saved')).ignore();
    await clock.pump();
    expect(order, ['saved', 'told']);
    profiles.name = null;
    read.complete();
    await clock.pump();
    expect((gate.name, gate.state), ('Noah', NameState.present));
  });
}
