import 'dart:math';

import 'package:flutter/material.dart' show TimeOfDay;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_plurality/core/database/database_providers.dart';
import 'package:prism_plurality/core/services/local_notification_service.dart';
import 'package:prism_plurality/domain/models/habit.dart';
import 'package:prism_plurality/domain/models/habit_completion.dart';
import 'package:prism_plurality/domain/repositories/habit_repository.dart';
import 'package:prism_plurality/features/habits/providers/habit_providers.dart';
import 'package:prism_plurality/features/habits/services/habit_notification_service.dart';
import 'package:prism_plurality/features/habits/utils/habit_due.dart';

import 'property_runner.dart';

// Run under a zone with clock changes, for example TZ=America/New_York.
// Under TZ=UTC these are a control: every property should hold.
//
// The model counts calendar days in UTC, where every day is 24 hours.
int _day(DateTime d) =>
    DateTime.utc(d.year, d.month, d.day).millisecondsSinceEpoch ~/ 86400000;
int _week(DateTime d) => (_day(d) + 3) ~/ 7; // 1970-01-01 was a Thursday

const _clockTimes = [(0, 10), (0, 45), (3, 30), (12, 0), (23, 20), (23, 50)];

/// Dates within three weeks of the US and EU clock changes in 2026.
DateTime _nearClockChange(Random r) {
  final (month, day) = const [
    (3, 1),
    (3, 20),
    (10, 18),
    (10, 25),
  ][r.nextInt(4)];
  final (h, m) = _clockTimes[r.nextInt(_clockTimes.length)];
  return DateTime(2026, month, day + r.nextInt(21), h, m);
}

HabitCompletion _done(DateTime at, [String id = 'c']) => HabitCompletion(
  id: id,
  habitId: 'h',
  completedAt: at,
  createdAt: at,
  modifiedAt: at,
);

Habit _habit(
  HabitFrequency f, {
  int? every,
  List<int>? days,
  bool remind = false,
}) => Habit(
  id: 'h',
  name: 'h',
  createdAt: DateTime(2026),
  modifiedAt: DateTime(2026),
  frequency: f,
  intervalDays: every,
  weeklyDays: days,
  notificationsEnabled: remind,
  reminderTime: remind ? '23:30' : null,
);

/// Recomputes streaks through the notifier's public edit path.
Future<Habit> _recompute(Habit habit, List<DateTime> times) async {
  final completions = [
    for (var i = 0; i < times.length; i++) _done(times[i], 'c$i'),
  ];
  final repo = _MutableFakeHabitRepository(
    habit: habit,
    completions: completions,
  );
  final container = ProviderContainer(
    overrides: [
      habitRepositoryProvider.overrideWithValue(repo),
      habitNotificationServiceProvider.overrideWithValue(
        _SpyHabitNotificationService(),
      ),
    ],
  );
  try {
    await container
        .read(habitNotifierProvider.notifier)
        .updateCompletion(
          completionId: 'c0',
          habitId: 'h',
          changedFields: {'notes': 'edited'},
        );
    final state = container.read(habitNotifierProvider);
    if (state.hasError) throw state.error!;
    return (await repo.getHabitById('h'))!;
  } finally {
    container.dispose();
  }
}

void main() {
  test('an interval habit is due N calendar days after its last completion', () {
    return forAllLists<DateTime>(
      generate: (r) => [_nearClockChange(r), _nearClockChange(r)]..sort(),
      check: (t) async {
        if (t.length < 2) return null;
        for (var every = 1; every <= 7; every++) {
          final habit = _habit(HabitFrequency.interval, every: every);
          final want = _day(t[1]) - _day(t[0]) >= every;
          final due = isHabitDueToday(
            habit: habit,
            todayCompletions: const [],
            allCompletions: [_done(t[0])],
            now: t[1],
          );
          final satisfied = isHabitCompletedForCurrentPeriod(
            habit: habit,
            todayCompletions: const [],
            allCompletions: [_done(t[0])],
            now: t[1],
          );
          if (due != want || satisfied == want) {
            return 'every $every days: due=$due, reminder skipped=$satisfied, '
                'want due=$want';
          }
        }
        return null;
      },
    );
  });

  test('best weekly streak counts consecutive Monday-to-Sunday weeks', () {
    return forAllLists<DateTime>(
      generate: (r) => [
        for (var i = 0; i < 1 + r.nextInt(8); i++) _nearClockChange(r),
      ],
      check: (times) async {
        if (times.isEmpty) return null;
        final weekday = times.first.weekday % 7;
        final weeks = {
          for (final t in times)
            if (t.weekday % 7 == weekday) _week(t),
        };
        var want = 0;
        for (final w in weeks) {
          var run = 0;
          while (weeks.contains(w + run)) {
            run++;
          }
          want = max(want, run);
        }
        final got = await _recompute(
          _habit(HabitFrequency.weekly, days: [weekday]),
          times,
        );
        return got.bestStreak == want
            ? null
            : 'weekday $weekday: best ${got.bestStreak}, want $want';
      },
    );
  });

  test(
    'best interval streak counts N-day windows from the first completion',
    () {
      return forAllLists<DateTime>(
        generate: (r) => [
          for (var i = 0; i < 1 + r.nextInt(8); i++) _nearClockChange(r),
        ],
        check: (times) async {
          if (times.isEmpty) return null;
          for (final every in [1, 2, 3]) {
            final days = {for (final t in times) _day(t)};
            final first = days.reduce(min), last = days.reduce(max);
            var run = 0, want = 0;
            for (var s = first; s <= last; s += every) {
              final hit = days.any((d) => s <= d && d < s + every);
              run = hit ? run + 1 : 0;
              want = max(want, run);
            }
            final got = await _recompute(
              _habit(HabitFrequency.interval, every: every),
              times,
            );
            if (got.bestStreak != want) {
              return 'every $every days: best ${got.bestStreak}, want $want';
            }
          }
          return null;
        },
      );
    },
  );

  test('current interval streak survives a clock change', () async {
    // One completion per window, counted back from today past every 2026
    // clock change that is behind us.
    final now = DateTime.now();
    for (final every in [1, 2, 3, 5]) {
      const windows = 120;
      final got =
          await _recompute(_habit(HabitFrequency.interval, every: every), [
            for (var i = 0; i < windows; i++)
              DateTime(now.year, now.month, now.day - i * every, 12),
          ]);
      expect(got.currentStreak, windows, reason: 'every $every days');
    }
  });

  test('a completed habit is not reminded again before its next period', () {
    return forAllLists<DateTime>(
      generate: (r) => [_nearClockChange(r)],
      check: (t) async {
        if (t.isEmpty) return null;
        for (final every in [1, 2, 3]) {
          final fake = _CapturingLocalService();
          await HabitNotificationService(fake).scheduleForHabit(
            _habit(HabitFrequency.interval, every: every, remind: true),
            skipCurrentPeriod: true,
            now: t.single,
          );
          final floor = fake.notBefore;
          if (floor == null) return 'nothing scheduled';
          if (_day(floor) != _day(t.single) + every) {
            return 'every $every days: reminders resume at $floor';
          }
        }
        return null;
      },
    );
  });
}

class _CapturingLocalService extends LocalNotificationService {
  DateTime? notBefore;

  @override
  Future<void> cancelRange(int base, int count) async {}

  @override
  Future<void> scheduleExactInterval({
    required int idBase,
    required String title,
    required String body,
    required TimeOfDay time,
    required int intervalDays,
    required NotificationDetails details,
    int? maxOccurrences,
    DateTime? notBefore,
    String? payload,
  }) async => this.notBefore = notBefore;
}

class _MutableFakeHabitRepository implements HabitRepository {
  _MutableFakeHabitRepository({
    required Habit habit,
    required List<HabitCompletion> completions,
  }) : _habit = habit,
       _completions = List.of(completions);

  Habit _habit;
  final List<HabitCompletion> _completions;

  // Track updateHabit calls so tests can inspect the updated habit.
  final List<Habit> updateHabitCalls = [];
  final List<Map<String, dynamic>> updateHabitFieldsCalls = [];
  // Allow override to simulate tombstoned completions.
  int updateCompletionFieldsResult = 1;
  int updateHabitFieldsResult = 1;
  int deleteCompletionResult = 1;
  bool getHabitByIdReturnsNull = false;

  @override
  Future<int> createCompletion(HabitCompletion completion) async {
    if (getHabitByIdReturnsNull) return 0;
    _completions.add(completion);
    return 1;
  }

  @override
  Future<void> createHabit(Habit habit) async => throw UnimplementedError();

  @override
  Future<int> deleteCompletion(String id) async {
    if (deleteCompletionResult == 0) return 0;
    final before = _completions.length;
    _completions.removeWhere((c) => c.id == id);
    return _completions.length == before ? 0 : 1;
  }

  @override
  Future<void> deleteHabit(String id) async => throw UnimplementedError();

  @override
  Future<List<HabitCompletion>> getAllCompletions() async =>
      List.unmodifiable(_completions);

  @override
  Future<List<Habit>> getAllHabits() async => [_habit];

  @override
  Future<List<HabitCompletion>> getCompletionsForHabit(
    String habitId, {
    DateTime? since,
  }) async {
    return _completions.where((c) {
      if (c.habitId != habitId) return false;
      return since == null || !c.completedAt.isBefore(since);
    }).toList();
  }

  @override
  Future<Habit?> getHabitById(String id) async =>
      !getHabitByIdReturnsNull && _habit.id == id ? _habit : null;

  @override
  Future<void> updateHabit(Habit habit) async {
    updateHabitCalls.add(habit);
    _habit = habit;
  }

  @override
  Future<int> updateHabitFields(
    String id,
    Map<String, dynamic> changedFields,
  ) async {
    if (updateHabitFieldsResult == 0) return 0;
    if (_habit.id != id) return 0;
    updateHabitFieldsCalls.add(Map<String, dynamic>.from(changedFields));
    _habit = _applyHabitPatch(_habit, changedFields);
    return 1;
  }

  @override
  Future<int> updateCompletionFields(
    String id,
    Map<String, dynamic> changedFields,
  ) async {
    if (updateCompletionFieldsResult == 0) return 0;
    final idx = _completions.indexWhere((c) => c.id == id);
    if (idx == -1) return 0;
    // Apply the patch to the in-memory completion for streak recalculation.
    final existing = _completions[idx];
    final completedAt = changedFields.containsKey('completed_at')
        ? DateTime.parse(changedFields['completed_at'] as String)
        : existing.completedAt;
    _completions[idx] = existing.copyWith(completedAt: completedAt);
    return 1;
  }

  @override
  Future<HabitCompletion?> getCompletionById(String id) async =>
      _completions.where((c) => c.id == id).firstOrNull;

  @override
  Stream<List<HabitCompletion>> watchAllCompletions() =>
      Stream.value(List.unmodifiable(_completions));

  @override
  Stream<List<Habit>> watchAllHabits() => Stream.value([_habit]);

  @override
  Stream<List<Habit>> watchActiveHabits() =>
      Stream.value([if (_habit.isActive) _habit]);

  @override
  Stream<Habit?> watchHabitById(String id) =>
      Stream.value(_habit.id == id ? _habit : null);

  @override
  Stream<List<HabitCompletion>> watchCompletionsForDate(DateTime date) {
    final start = DateTime(date.year, date.month, date.day);
    final end = start.add(const Duration(days: 1));
    return Stream.value(
      _completions.where((c) {
        return !c.completedAt.isBefore(start) && c.completedAt.isBefore(end);
      }).toList(),
    );
  }

  @override
  Stream<List<HabitCompletion>> watchCompletionsForDateRange(
    DateTime start,
    DateTime end,
  ) {
    final rangeStart = DateTime(start.year, start.month, start.day);
    final rangeEnd = DateTime(
      end.year,
      end.month,
      end.day,
    ).add(const Duration(days: 1));
    return Stream.value(
      _completions.where((c) {
        return !c.completedAt.isBefore(rangeStart) &&
            c.completedAt.isBefore(rangeEnd);
      }).toList(),
    );
  }

  @override
  Stream<List<HabitCompletion>> watchCompletionsForHabit(String habitId) =>
      Stream.value(_completions.where((c) => c.habitId == habitId).toList());
}

Habit _applyHabitPatch(Habit habit, Map<String, dynamic> fields) {
  return habit.copyWith(
    name: fields.containsKey('name') ? fields['name'] as String : habit.name,
    description: fields.containsKey('description')
        ? fields['description'] as String?
        : habit.description,
    icon: fields.containsKey('icon') ? fields['icon'] as String? : habit.icon,
    colorHex: fields.containsKey('color_hex')
        ? fields['color_hex'] as String?
        : habit.colorHex,
    isActive: fields.containsKey('is_active')
        ? fields['is_active'] as bool
        : habit.isActive,
    modifiedAt: fields.containsKey('modified_at')
        ? DateTime.parse(fields['modified_at'] as String)
        : habit.modifiedAt,
    currentStreak: fields.containsKey('current_streak')
        ? fields['current_streak'] as int
        : habit.currentStreak,
    bestStreak: fields.containsKey('best_streak')
        ? fields['best_streak'] as int
        : habit.bestStreak,
    totalCompletions: fields.containsKey('total_completions')
        ? fields['total_completions'] as int
        : habit.totalCompletions,
  );
}

// ── Spy notification service ──────────────────────────────────────────────────

class _SpyHabitNotificationService extends HabitNotificationService {
  _SpyHabitNotificationService() : super(_FakeLocalService());

  final List<({Habit habit, bool skipCurrentPeriod})> scheduleForHabitCalls =
      [];

  @override
  Future<void> scheduleForHabit(
    Habit habit, {
    bool skipCurrentPeriod = false,
    DateTime? now,
  }) async {
    scheduleForHabitCalls.add((
      habit: habit,
      skipCurrentPeriod: skipCurrentPeriod,
    ));
  }

  @override
  Future<void> cancelForHabit(String id) async {}
}

/// Minimal LocalNotificationService that the spy HabitNotificationService
/// constructor requires but never invokes (spy overrides scheduleForHabit
/// directly, so none of these are reached).
class _FakeLocalService extends LocalNotificationService {}
