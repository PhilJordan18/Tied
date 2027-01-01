/// #42: one title per member in turn, whatever the stocks.
///
/// Two answers still wait for Philippe (issue #42). Both live here, and each is
/// a small change:
/// 1. The turn starts with the member whose title comes first in the list now,
///    then goes in the order in which the members' first titles appear.
/// 2. The titles of someone who has left the room keep their turn like anyone
///    else's: the server gives them a group like any other.
library;

/// The new order of [waiting], the IDs of the titles in their order now.
/// [groups] gives each title the number of whoever proposed it; the numbers
/// mean nothing else. Each member keeps the order of their own titles; a member
/// with none left is skipped and the others go on. The same input always gives
/// the same order.
List<String> alternate(List<String> waiting, Map<String, int> groups) {
  // In order of first appearance, whatever the numbers are (answer 1).
  final stocks = <int, List<String>>{};
  for (final id in waiting) {
    final group = groups[id];
    if (group == null) throw ArgumentError.value(id, 'waiting', 'no group');
    (stocks[group] ??= []).add(id);
  }
  final queues = [for (final stock in stocks.values) stock.iterator];
  final order = <String>[];
  while (order.length < waiting.length) {
    for (final queue in queues) {
      if (queue.moveNext()) order.add(queue.current);
    }
  }
  return order;
}
