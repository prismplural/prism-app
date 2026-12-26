import 'dart:math';

import 'package:flutter/material.dart' show DateTimeRange;
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_plurality/domain/models/fronting_session.dart';
import 'package:prism_plurality/domain/models/member.dart';
import 'package:prism_plurality/features/fronting/services/derive_periods.dart';
import 'package:prism_plurality/features/fronting/utils/period_day_grouping.dart';
import 'package:prism_plurality/features/settings/providers/analytics_providers.dart';

import 'property_runner.dart';

// The model is a roster: for every slot, who is fronting. It shares no code
// or algorithm with the sweep it checks.
const _slots = 14; // visible window is slots 0..12, now = slot 12
const _now = 12;
final _origin = DateTime(2026, 5, 4, 20);
DateTime _at(int slot) => _origin.add(Duration(minutes: 30 * slot));

class Row {
  Row(this.id, this.member, this.start, this.end);
  final String id;
  final String member;
  final int start;
  final int? end;
  bool covers(int slot) => start <= slot && slot < (end ?? _now);
  @override
  String toString() => '$id: $member [$start, ${end ?? 'open'})';
}

List<Row> _rows(Random r, {required bool allowSelfOverlap}) {
  final rows = <Row>[];
  final count = 1 + r.nextInt(7);
  for (var i = 0; i < count; i++) {
    final member = const ['a', 'b', 'c', 'host'][r.nextInt(4)];
    // Half the time, start exactly where an earlier row ended.
    final ends = [
      for (final x in rows)
        if (x.end != null) x.end!,
    ];
    final start = ends.isNotEmpty && r.nextBool()
        ? ends[r.nextInt(ends.length)]
        : r.nextInt(_now) - 1;
    if (start >= _now) continue;
    final end = r.nextInt(5) == 0
        ? null
        : min(start + 1 + r.nextInt(5), _slots - 1);
    final row = Row('s$i', member, start, end);
    final overlapsSelf = rows.any(
      (x) =>
          x.member == member &&
          x.start < (end ?? _slots) &&
          start < (x.end ?? _slots),
    );
    if (!allowSelfOverlap && overlapsSelf) continue;
    rows.add(row);
  }
  return rows;
}

List<FrontingPeriod> _derive(List<Row> rows) => deriveMaximalPeriods(
  DerivePeriodsInput(
    sessions: [
      for (final r in rows)
        FrontingSession(
          id: r.id,
          memberId: r.member,
          startTime: _at(r.start),
          endTime: r.end == null ? null : _at(r.end!),
        ),
    ],
    members: {
      'host': Member(
        id: 'host',
        name: 'host',
        createdAt: DateTime(2026),
        isAlwaysFronting: true,
      ),
    },
    rangeStart: _at(0),
    now: _at(_now),
  ),
);

/// Maximal runs of slots with the same non-empty set of foreground members.
List<(int, int, Set<String>)> _expectedRuns(List<Row> rows) {
  final runs = <(int, int, Set<String>)>[];
  for (var slot = 0; slot < _now; slot++) {
    final set = {
      for (final r in rows)
        if (r.member != 'host' && r.covers(slot)) r.member,
    };
    if (set.isEmpty) continue;
    if (runs.isNotEmpty &&
        runs.last.$2 == slot &&
        runs.last.$3.length == set.length &&
        runs.last.$3.containsAll(set)) {
      runs.last = (runs.last.$1, slot + 1, set);
    } else {
      runs.add((slot, slot + 1, set));
    }
  }
  return runs;
}

int _slotOf(DateTime t) => t.difference(_origin).inMinutes ~/ 30;

Set<String> _overlapping(List<Row> rows, int from, int to, bool host) => {
  for (final r in rows)
    if ((r.member == 'host') == host)
      for (var s = from; s < to; s++)
        if (r.covers(s)) host ? r.member : r.id,
};

String? _same(Object got, Object want, String what) =>
    got.toString() == want.toString()
    ? null
    : '$what\n  got  $got\n  want $want';

List<String> _sorted(Iterable<String> x) => x.toList()..sort();

void main() {
  for (final selfOverlap in [false, true]) {
    group(selfOverlap ? 'overlapping own rows' : 'clean history', () {
      List<Row> gen(Random r) => _rows(r, allowSelfOverlap: selfOverlap);

      test('one period per maximal run of the same fronters', () {
        return forAllLists<Row>(
          generate: gen,
          check: (rows) async => _same(
            [
              for (final p in _derive(rows))
                '${_slotOf(p.start)}-${_slotOf(p.end)} ${_sorted(p.activeMembers)}',
            ],
            [
              for (final (a, b, m) in _expectedRuns(rows))
                '$a-$b ${_sorted(m)}',
            ],
            'periods',
          ),
        );
      });

      test('a period lists every always-present member it overlaps', () {
        return forAllLists<Row>(
          generate: gen,
          check: (rows) async {
            for (final p in _derive(rows)) {
              final a = _slotOf(p.start), b = _slotOf(p.end);
              final problem = _same(
                _sorted(p.alwaysPresentMembers),
                _sorted(_overlapping(rows, a, b, true)),
                'always-present members of period $a-$b',
              );
              if (problem != null) return problem;
            }
            return null;
          },
        );
      });

      test('a period lists every session it overlaps', () {
        return forAllLists<Row>(
          generate: gen,
          check: (rows) async {
            for (final p in _derive(rows)) {
              final a = _slotOf(p.start), b = _slotOf(p.end);
              final problem = _same(
                _sorted(p.sessionIds),
                _sorted(_overlapping(rows, a, b, false)),
                'sessions of period $a-$b',
              );
              if (problem != null) return problem;
            }
            return null;
          },
        );
      });
    });
  }

  test('day slices cover a period exactly, one local day each', () {
    return forAllLists<Row>(
      generate: (r) => _rows(r, allowSelfOverlap: false),
      check: (rows) async {
        for (final p in _derive(rows)) {
          final slices = splitPeriodAtMidnight(p);
          var cursor = p.start;
          for (final s in slices) {
            if (s.displayStart != cursor) return 'gap before $cursor';
            final last = s.displayEnd.subtract(const Duration(microseconds: 1));
            if (last.day != s.displayStart.day) return 'slice spans two days';
            cursor = s.displayEnd;
          }
          if (cursor != p.end) return 'slices end at $cursor, not ${p.end}';
        }
        return null;
      },
    );
  });

  test('analytics totals, gaps and pairs match the roster', () {
    return forAllLists<Row>(
      generate: (r) => _rows(r, allowSelfOverlap: false),
      check: (rows) async {
        final result = computeAnalyticsFromRows([
          for (final r in rows)
            AnalyticsSessionRow(
              memberId: r.member,
              startTime: _at(r.start),
              endTime: _at(r.end ?? _now),
            ),
        ], DateTimeRange(start: _at(0), end: _at(_now)));
        final slots = [
          for (var s = 0; s < _now; s++)
            _sorted({
              for (final r in rows)
                if (r.covers(s)) r.member,
            }),
        ];
        final want = <String, int>{};
        final pairs = <String, int>{};
        for (final set in slots) {
          for (final m in set) {
            want[m] = (want[m] ?? 0) + 30;
          }
          for (var i = 0; i < set.length; i++) {
            for (var j = i + 1; j < set.length; j++) {
              final k = '${set[i]}${set[j]}';
              pairs[k] = (pairs[k] ?? 0) + 30;
            }
          }
        }
        final got = {
          for (final m in result.memberStats) m.memberId: m.totalTime.inMinutes,
        };
        for (final pair in result.topCoFrontingPairs) {
          final k = '${pair.memberIdA}${pair.memberIdB}';
          if (pair.totalTime.inMinutes != pairs[k]) return 'pair $k';
        }
        return _same(
              _sorted(got.entries.map((e) => '$e')),
              _sorted(want.entries.map((e) => '$e')),
              'member minutes',
            ) ??
            _same(
              result.totalGapTime.inMinutes,
              slots.where((s) => s.isEmpty).length * 30,
              'gap minutes',
            );
      },
    );
  });

  test('time-of-day buckets account for a member\'s whole time', () {
    // Seconds matter here, so rows are (start second, length in seconds).
    return forAllLists<(int, int)>(
      generate: (r) => [
        for (var i = 0; i < 1 + r.nextInt(12); i++)
          (i * 9000 + r.nextInt(3600), 20 + r.nextInt(5000)),
      ],
      check: (rows) async {
        if (rows.isEmpty) return null;
        final start = DateTime(2026, 5, 4);
        final result = computeAnalyticsFromRows([
          for (final (s, len) in rows)
            AnalyticsSessionRow(
              memberId: 'a',
              startTime: start.add(Duration(seconds: s)),
              endTime: start.add(Duration(seconds: s + len)),
            ),
        ], DateTimeRange(start: start, end: DateTime(2026, 5, 8)));
        final m = result.memberStats.single;
        final bucketed = m.timeOfDayBreakdown.values.fold(0, (a, b) => a + b);
        // Four buckets, so allow each to be rounded by up to a minute.
        return (m.totalTime.inMinutes - bucketed).abs() <= 4
            ? null
            : 'total ${m.totalTime}, buckets add up to $bucketed min';
      },
    );
  });
}
