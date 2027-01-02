import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Where the draws of #43 come from; tests give their own.
final shuffleRandomProvider = Provider<Random>((_) => Random());

/// [ids] in a new order, never the same one when there are two or more.
List<String> shuffled(List<String> ids, Random random) {
  final order = [...ids]..shuffle(random);
  // A draw that changed nothing: one turn always changes it, and ends.
  if (ids.length > 1 && listEquals(order, ids)) order.add(order.removeAt(0));
  return order;
}
