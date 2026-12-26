import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

/// Seed and case count can be overridden to widen a search or replay one:
/// `PROPERTY_SEED=7 PROPERTY_CASES=5000 flutter test test/property`.
final int propertySeed =
    int.tryParse(Platform.environment['PROPERTY_SEED'] ?? '') ?? 20261226;
final int propertyCases =
    int.tryParse(Platform.environment['PROPERTY_CASES'] ?? '') ?? 400;

/// Checks [check] over generated lists, then removes items from the first
/// failing list while it still fails. [check] returns null when the property
/// holds and a description of the mismatch otherwise.
Future<void> forAllLists<T>({
  required List<T> Function(Random random) generate,
  required Future<String?> Function(List<T> items) check,
  int? cases,
}) async {
  final total = cases ?? propertyCases;
  var failures = 0;
  List<T>? smallest;
  String? message;
  for (var i = 0; i < total; i++) {
    var items = generate(Random(propertySeed + i));
    var problem = await check(items);
    if (problem == null) continue;
    failures++;
    if (failures > 25) continue; // enough samples to shrink from
    var shrunk = true;
    while (shrunk) {
      shrunk = false;
      for (var k = 0; k < items.length; k++) {
        final candidate = [...items]..removeAt(k);
        final candidateProblem = await check(candidate);
        if (candidateProblem != null) {
          items = candidate;
          problem = candidateProblem;
          shrunk = true;
          break;
        }
      }
    }
    if (smallest == null || items.length < smallest.length) {
      smallest = items;
      message = problem;
    }
  }
  if (smallest != null) {
    fail(
      '$failures of $total cases failed (seed $propertySeed, '
      'TZ=${Platform.environment['TZ']}).\n'
      'Smallest: ${smallest.join('\n          ')}\n$message',
    );
  }
}
