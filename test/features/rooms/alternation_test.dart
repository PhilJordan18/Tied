import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:tied/features/rooms/alternation.dart';

/// Titles named by their proposer: 'a1' is A's first title.
List<String> run(List<String> waiting) =>
    alternate(waiting, {for (final id in waiting) id: id.codeUnitAt(0)});

void main() {
  test('stocks of 5, 2 and 1 give A B C A B A A A', () {
    expect(run(['a1', 'a2', 'a3', 'a4', 'a5', 'b1', 'b2', 'c1']), [
      'a1', 'b1', 'c1', 'a2', 'b2', 'a3', 'a4', 'a5', //
    ]);
  });

  test('the turn starts with whoever is first now, whatever the numbers', () {
    final order = alternate(
      ['c1', 'a1', 'a2', 'c2', 'b1'],
      {'c1': 1, 'c2': 1, 'a1': 3, 'a2': 3, 'b1': 2},
    );
    expect(order, ['c1', 'a1', 'b1', 'c2', 'a2']);
  });

  test('each member keeps the order of their own titles', () {
    expect(run(['b2', 'a1', 'b1', 'a2']), ['b2', 'a1', 'b1', 'a2']);
    expect(run(['a2', 'a1', 'b1']), ['a2', 'b1', 'a1']);
  });

  test('even stocks, one member, one title, nothing', () {
    expect(run(['a1', 'a2', 'b1', 'b2', 'c1', 'c2']), [
      'a1', 'b1', 'c1', 'a2', 'b2', 'c2', //
    ]);
    expect(run(['a1', 'a2', 'a3']), ['a1', 'a2', 'a3']);
    expect(run(['a1']), ['a1']);
    expect(run([]), isEmpty);
  });

  test('a list already alternating stays as it is', () {
    final order = ['a1', 'b1', 'c1', 'a2', 'b2', 'a3'];
    expect(run(order), order);
    expect(run(run(['a1', 'a2', 'a3', 'b1', 'b2', 'c1'])), order);
  });

  test('someone who has left keeps their turn with their own group', () {
    // Z left the room: the server still gives Z's titles a group.
    expect(run(['a1', 'a2', 'z1', 'z2', 'b1']), ['a1', 'z1', 'b1', 'a2', 'z2']);
  });

  test('a title without a group is refused, not guessed', () {
    expect(
      () => alternate(['a1', 'b1'], {'a1': 1}),
      throwsA(isA<ArgumentError>()),
    );
  });

  test('always the same titles, in the same order for the same input', () {
    final random = Random(42);
    for (var round = 0; round < 500; round++) {
      final members = 1 + random.nextInt(5);
      final waiting = <String>[];
      final groups = <String, int>{};
      for (var i = 0, n = random.nextInt(14); i < n; i++) {
        final id = 't$i';
        waiting.add(id);
        groups[id] = random.nextInt(members);
      }
      waiting.shuffle(random);
      final order = alternate(waiting, groups);
      expect(order.toSet(), waiting.toSet());
      expect(order, hasLength(waiting.length));
      expect(alternate(waiting, groups), order);
      // Nobody gets two turns in a row while someone else still has titles.
      for (var i = 1; i < order.length; i++) {
        if (groups[order[i]] == groups[order[i - 1]]) {
          final rest = order.sublist(i);
          expect(rest.every((id) => groups[id] == groups[order[i]]), isTrue);
        }
      }
    }
  });
}
