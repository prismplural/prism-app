import 'dart:async';

import 'package:flutter/material.dart' show TimeOfDay;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_plurality/core/services/local_notification_service.dart';
import 'package:prism_plurality/core/services/reminder_scheduler_service.dart';
import 'package:prism_plurality/domain/models/fronting_session.dart';
import 'package:prism_plurality/domain/models/reminder.dart';
import 'package:prism_plurality/features/fronting/providers/fronting_providers.dart';
import 'package:prism_plurality/features/reminders/providers/reminders_providers.dart';
import 'package:prism_plurality/features/settings/providers/settings_providers.dart';

// ── Fake LocalNotificationService ─────────────────────────────────────────────

/// A [LocalNotificationService] subclass that captures scheduling/cancel calls
/// without touching the notification plugin. Safe to use in unit tests where
/// no platform channel is available.
class _FakeLocalNotificationService extends LocalNotificationService {
  final List<String> methodCalls = [];
  Completer<void>? cancellation;
  final Map<int, PendingNotificationRequest> pendingRequests = {};
  final List<int> cancelCalls = [];
  final List<(int, int)> cancelRangeCalls = []; // (base, count)
  final List<(int, TimeOfDay)> scheduleExactDailyCalls = []; // (id, time)
  final List<(int, int, TimeOfDay)> scheduleExactWeeklyCalls =
      []; // (id, weekday, time)
  final List<({int idBase, int intervalDays, TimeOfDay time})>
  scheduleExactIntervalCalls = [];
  final List<({int id, DateTime scheduledFor, String title, String body})>
  scheduleOneShotCalls = [];
  final immediatePayloads = <String?>[];
  final List<(int, String, String)> showImmediateCalls =
      []; // (id, title, body)

  void resetCalls() {
    methodCalls.clear();
    cancelCalls.clear();
    cancelRangeCalls.clear();
    scheduleExactDailyCalls.clear();
    scheduleExactWeeklyCalls.clear();
    scheduleExactIntervalCalls.clear();
    scheduleOneShotCalls.clear();
    showImmediateCalls.clear();
  }

  @override
  Future<void> scheduleExactDaily({
    required int id,
    required String title,
    required String body,
    required TimeOfDay time,
    required NotificationDetails details,
    DateTime? notBefore,
    String? payload,
  }) async {
    methodCalls.add('scheduleExactDaily');
    scheduleExactDailyCalls.add((id, time));
    _addPending(id, title, body, payload);
  }

  @override
  Future<void> scheduleExactWeekly({
    required int id,
    required String title,
    required String body,
    required TimeOfDay time,
    required int weekday,
    required NotificationDetails details,
    DateTime? notBefore,
    String? payload,
  }) async {
    methodCalls.add('scheduleExactWeekly');
    scheduleExactWeeklyCalls.add((id, weekday, time));
    _addPending(id, title, body, payload);
  }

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
  }) async {
    methodCalls.add('scheduleExactInterval');
    scheduleExactIntervalCalls.add((
      idBase: idBase,
      intervalDays: intervalDays,
      time: time,
    ));
    final n =
        maxOccurrences ??
        (30 / intervalDays).ceil().clamp(
          2,
          LocalNotificationService.maxIntervalOccurrences,
        );
    for (var i = 0; i < n; i++) {
      _addPending(idBase + i, title, body, payload);
    }
  }

  @override
  Future<void> showImmediate({
    required int id,
    required String title,
    required String body,
    required NotificationDetails details,
    String? payload,
  }) async {
    immediatePayloads.add(payload);
    methodCalls.add('showImmediate');
    showImmediateCalls.add((id, title, body));
  }

  @override
  Future<void> scheduleOneShot({
    required int id,
    required String title,
    required String body,
    required DateTime scheduledFor,
    required NotificationDetails details,
    String? payload,
  }) async {
    methodCalls.add('scheduleOneShot');
    scheduleOneShotCalls.add((
      id: id,
      scheduledFor: scheduledFor,
      title: title,
      body: body,
    ));
    _addPending(id, title, body, payload);
  }

  @override
  Future<void> cancel(int id) async {
    methodCalls.add('cancel');
    cancelCalls.add(id);
    pendingRequests.remove(id);
  }

  @override
  Future<void> cancelRange(int base, int count) async {
    methodCalls.add('cancelRange');
    cancelRangeCalls.add((base, count));
    await cancellation?.future;
    for (var i = 0; i < count; i++) {
      pendingRequests.remove(base + i);
    }
  }

  @override
  Future<List<PendingNotificationRequest>> pendingNotificationRequests() async {
    methodCalls.add('pendingNotificationRequests');
    return pendingRequests.values.toList();
  }

  void _addPending(int id, String title, String body, String? payload) {
    pendingRequests[id] = PendingNotificationRequest(id, title, body, payload);
  }
}

// ── Helpers ────────────────────────────────────────────────────────────────────

Reminder _reminder({
  required String id,
  String name = 'Test',
  String message = 'msg',
  ReminderTrigger trigger = ReminderTrigger.scheduled,
  ReminderFrequency frequency = ReminderFrequency.daily,
  List<int>? weeklyDays,
  int? intervalDays,
  String? timeOfDay = '09:00',
  int? delayHours,
  String? targetMemberId,
  bool isActive = true,
}) {
  final now = DateTime(2026, 1, 1);
  return Reminder(
    id: id,
    name: name,
    message: message,
    trigger: trigger,
    frequency: frequency,
    weeklyDays: weeklyDays,
    intervalDays: intervalDays,
    timeOfDay: timeOfDay,
    delayHours: delayHours,
    targetMemberId: targetMemberId,
    isActive: isActive,
    createdAt: now,
    modifiedAt: now,
  );
}

void main() {
  test(
    'disabling during cancellation prevents a late scheduled reminder',
    () async {
      final fake = _FakeLocalNotificationService()
        ..cancellation = Completer<void>();
      final service = ReminderSchedulerService(fake);
      final reminder = _reminder(id: 'race');
      final scheduling = service.scheduleReminder(reminder);
      final disabling = service.cancelReminder(reminder.id);
      fake.cancellation!.complete();
      await Future.wait([scheduling, disabling]);
      expect(fake.scheduleExactDailyCalls, isEmpty);
    },
  );

  test('overlapping reschedules leave the newest disabled state', () async {
    final fake = _FakeLocalNotificationService()
      ..cancellation = Completer<void>();
    final service = ReminderSchedulerService(fake);
    final reminders = [_reminder(id: 'race')];
    final enabling = service.rescheduleAll(reminders);
    final disabling = service.rescheduleAll(reminders, remindersEnabled: false);
    fake.cancellation!.complete();
    await Future.wait([enabling, disabling]);
    expect(fake.pendingRequests, isEmpty);
  });

  // ── scheduleReminder: daily routing ────────────────────────────────

  group('scheduleReminder — daily', () {
    test('routes to scheduleExactDaily exactly once', () async {
      final fake = _FakeLocalNotificationService();
      final service = ReminderSchedulerService(fake);
      final reminder = _reminder(id: 'r1', frequency: ReminderFrequency.daily);

      await service.scheduleReminder(reminder);

      expect(
        fake.methodCalls.where((m) => m == 'scheduleExactDaily').length,
        1,
      );
      expect(
        fake.methodCalls.where((m) => m == 'scheduleExactWeekly').length,
        0,
      );
      expect(
        fake.methodCalls.where((m) => m == 'scheduleExactInterval').length,
        0,
      );
    });

    test('schedules at the parsed reminder time', () async {
      final fake = _FakeLocalNotificationService();
      final service = ReminderSchedulerService(fake);
      final reminder = _reminder(
        id: 'r1',
        frequency: ReminderFrequency.daily,
        timeOfDay: '14:30',
      );

      await service.scheduleReminder(reminder);

      expect(fake.scheduleExactDailyCalls, hasLength(1));
      final (_, time) = fake.scheduleExactDailyCalls.first;
      expect(time.hour, 14);
      expect(time.minute, 30);
    });
  });

  // ── scheduleReminder: weekly routing ───────────────────────────────

  group('scheduleReminder — weekly', () {
    test('weeklyDays [1,3,5] → three scheduleExactWeekly calls', () async {
      final fake = _FakeLocalNotificationService();
      final service = ReminderSchedulerService(fake);
      final reminder = _reminder(
        id: 'r-weekly',
        frequency: ReminderFrequency.weekly,
        weeklyDays: [1, 3, 5],
      );

      await service.scheduleReminder(reminder);

      expect(fake.scheduleExactWeeklyCalls, hasLength(3));
      expect(
        fake.methodCalls.where((m) => m == 'scheduleExactDaily').length,
        0,
      );
      expect(
        fake.methodCalls.where((m) => m == 'scheduleExactInterval').length,
        0,
      );
    });

    test('weekly IDs are consecutive base..base+2', () async {
      final fake = _FakeLocalNotificationService();
      final service = ReminderSchedulerService(fake);
      final reminder = _reminder(
        id: 'r-weekly-ids',
        frequency: ReminderFrequency.weekly,
        weeklyDays: [1, 3, 5],
      );

      await service.scheduleReminder(reminder);

      final ids = fake.scheduleExactWeeklyCalls.map((c) => c.$1).toList();
      expect(ids, hasLength(3));
      expect(ids[1], ids[0] + 1);
      expect(ids[2], ids[0] + 2);
    });

    test('weekday values match order [1, 3, 5]', () async {
      final fake = _FakeLocalNotificationService();
      final service = ReminderSchedulerService(fake);
      final reminder = _reminder(
        id: 'r-weekly-order',
        frequency: ReminderFrequency.weekly,
        weeklyDays: [1, 3, 5],
      );

      await service.scheduleReminder(reminder);

      final weekdays = fake.scheduleExactWeeklyCalls.map((c) => c.$2).toList();
      expect(weekdays, [1, 3, 5]);
    });

    test('weeklyDays [] → zero scheduling calls', () async {
      final fake = _FakeLocalNotificationService();
      final service = ReminderSchedulerService(fake);
      final reminder = _reminder(
        id: 'r-weekly-empty',
        frequency: ReminderFrequency.weekly,
        weeklyDays: [],
      );

      await service.scheduleReminder(reminder);

      expect(
        fake.methodCalls.where((m) => m.startsWith('scheduleExact')).length,
        0,
      );
    });

    test('weeklyDays null → zero calls, no crash', () async {
      final fake = _FakeLocalNotificationService();
      final service = ReminderSchedulerService(fake);
      final reminder = _reminder(
        id: 'r-weekly-null',
        frequency: ReminderFrequency.weekly,
        weeklyDays: null,
      );

      await service.scheduleReminder(reminder);

      expect(
        fake.methodCalls.where((m) => m.startsWith('scheduleExact')).length,
        0,
      );
    });

    test(
      'weeklyDays [1, 1, 3] → dedup to 2 calls with weekdays [1, 3]',
      () async {
        final fake = _FakeLocalNotificationService();
        final service = ReminderSchedulerService(fake);
        final reminder = _reminder(
          id: 'r-weekly-dedup',
          frequency: ReminderFrequency.weekly,
          weeklyDays: [1, 1, 3],
        );

        await service.scheduleReminder(reminder);

        expect(fake.scheduleExactWeeklyCalls, hasLength(2));
        final weekdays = fake.scheduleExactWeeklyCalls
            .map((c) => c.$2)
            .toList();
        expect(weekdays, [1, 3]);
      },
    );

    test('weeklyDays [-1, 7, 99] → zero calls (all invalid)', () async {
      final fake = _FakeLocalNotificationService();
      final service = ReminderSchedulerService(fake);
      final reminder = _reminder(
        id: 'r-weekly-invalid',
        frequency: ReminderFrequency.weekly,
        weeklyDays: [-1, 7, 99],
      );

      await service.scheduleReminder(reminder);

      expect(
        fake.methodCalls.where((m) => m.startsWith('scheduleExact')).length,
        0,
      );
    });

    test('weeklyDays [1, -1, 3] → 2 calls with weekdays [1, 3]', () async {
      final fake = _FakeLocalNotificationService();
      final service = ReminderSchedulerService(fake);
      final reminder = _reminder(
        id: 'r-weekly-mixed',
        frequency: ReminderFrequency.weekly,
        weeklyDays: [1, -1, 3],
      );

      await service.scheduleReminder(reminder);

      expect(fake.scheduleExactWeeklyCalls, hasLength(2));
      final weekdays = fake.scheduleExactWeeklyCalls.map((c) => c.$2).toList();
      expect(weekdays, [1, 3]);
    });

    test('weekly with intervalDays=1 → weekly path wins (not daily)', () async {
      final fake = _FakeLocalNotificationService();
      final service = ReminderSchedulerService(fake);
      final reminder = _reminder(
        id: 'r-weekly-with-interval',
        frequency: ReminderFrequency.weekly,
        intervalDays: 1,
        weeklyDays: [2],
      );

      await service.scheduleReminder(reminder);

      expect(
        fake.methodCalls.where((m) => m == 'scheduleExactWeekly').length,
        1,
      );
      expect(
        fake.methodCalls.where((m) => m == 'scheduleExactDaily').length,
        0,
      );
    });
  });

  // ── scheduleReminder: interval routing ─────────────────────────────

  group('scheduleReminder — interval', () {
    test('intervalDays=3 → exactly one scheduleExactInterval', () async {
      final fake = _FakeLocalNotificationService();
      final service = ReminderSchedulerService(fake);
      final reminder = _reminder(
        id: 'r-interval',
        frequency: ReminderFrequency.interval,
        intervalDays: 3,
      );

      await service.scheduleReminder(reminder);

      expect(fake.scheduleExactIntervalCalls, hasLength(1));
      expect(fake.scheduleExactIntervalCalls.first.intervalDays, 3);
      expect(
        fake.methodCalls.where((m) => m == 'scheduleExactDaily').length,
        0,
      );
      expect(
        fake.methodCalls.where((m) => m == 'scheduleExactWeekly').length,
        0,
      );
    });
  });

  // ── Notification ID range bump ──────────────────────────────────────

  group('notification ID range', () {
    test('daily notification id is >= 20000', () async {
      final fake = _FakeLocalNotificationService();
      final service = ReminderSchedulerService(fake);
      final reminder = _reminder(id: 'id-range-daily');

      await service.scheduleReminder(reminder);

      expect(fake.scheduleExactDailyCalls, hasLength(1));
      final id = fake.scheduleExactDailyCalls.first.$1;
      expect(id, greaterThanOrEqualTo(20000));
    });

    test('weekly notification ids are all >= 20000', () async {
      final fake = _FakeLocalNotificationService();
      final service = ReminderSchedulerService(fake);
      final reminder = _reminder(
        id: 'id-range-weekly',
        frequency: ReminderFrequency.weekly,
        weeklyDays: [1, 2, 3],
      );

      await service.scheduleReminder(reminder);

      for (final (id, _, _) in fake.scheduleExactWeeklyCalls) {
        expect(id, greaterThanOrEqualTo(20000));
      }
    });

    test('interval notification id base is >= 20000', () async {
      final fake = _FakeLocalNotificationService();
      final service = ReminderSchedulerService(fake);
      final reminder = _reminder(
        id: 'id-range-interval',
        frequency: ReminderFrequency.interval,
        intervalDays: 3,
      );

      await service.scheduleReminder(reminder);

      expect(fake.scheduleExactIntervalCalls, hasLength(1));
      expect(
        fake.scheduleExactIntervalCalls.first.idBase,
        greaterThanOrEqualTo(20000),
      );
    });
  });

  // ── cancelReminder ──────────────────────────────────────────────────

  group('cancelReminder', () {
    test('cancels a full range (>= 7 slots to cover weekly)', () async {
      final fake = _FakeLocalNotificationService();
      final service = ReminderSchedulerService(fake);

      await service.cancelReminder('r-cancel');

      expect(fake.cancelRangeCalls, hasLength(1));
      final (_, count) = fake.cancelRangeCalls.first;
      // Must be at least 7 to cover all possible weekly slots.
      expect(count, greaterThanOrEqualTo(7));
    });

    test(
      'rescheduleAll cancels a scheduled reminder that is now absent',
      () async {
        final fake = _FakeLocalNotificationService();
        final service = ReminderSchedulerService(fake);

        await service.scheduleReminder(_reminder(id: 'deleted-reminder'));
        final scheduledId = fake.scheduleExactDailyCalls.single.$1;
        fake.resetCalls();

        await service.rescheduleAll(const []);

        expect(fake.cancelCalls, contains(scheduledId));
        expect(fake.pendingRequests, isNot(contains(scheduledId)));
      },
    );

    test(
      'rescheduleAll cancels an inactive reminder instead of rescheduling',
      () async {
        final fake = _FakeLocalNotificationService();
        final service = ReminderSchedulerService(fake);

        await service.scheduleReminder(_reminder(id: 'inactive-reminder'));
        final scheduledId = fake.scheduleExactDailyCalls.single.$1;
        fake.resetCalls();

        await service.rescheduleAll([
          _reminder(id: 'inactive-reminder', isActive: false),
        ]);

        expect(fake.cancelCalls, contains(scheduledId));
        expect(fake.cancelRangeCalls, isNotEmpty);
        expect(fake.scheduleExactDailyCalls, isEmpty);
      },
    );

    test(
      'rescheduleAll cancels everything when reminders feature is disabled',
      () async {
        final fake = _FakeLocalNotificationService();
        final service = ReminderSchedulerService(fake);

        await service.scheduleReminder(_reminder(id: 'feature-off-reminder'));
        final scheduledId = fake.scheduleExactDailyCalls.single.$1;
        fake.resetCalls();

        await service.rescheduleAll([
          _reminder(id: 'feature-off-reminder'),
        ], remindersEnabled: false);

        expect(fake.cancelCalls, contains(scheduledId));
        expect(fake.cancelRangeCalls, isNotEmpty);
        expect(fake.scheduleExactDailyCalls, isEmpty);
      },
    );

    test(
      'rescheduleAll cancels old scheduled notification when trigger changes',
      () async {
        final fake = _FakeLocalNotificationService();
        final service = ReminderSchedulerService(fake);

        await service.rescheduleAll([_reminder(id: 'trigger-changed')]);
        final scheduledId = fake.scheduleExactDailyCalls.single.$1;
        fake.resetCalls();

        await service.rescheduleAll([
          _reminder(
            id: 'trigger-changed',
            trigger: ReminderTrigger.onFrontChange,
          ),
        ]);

        expect(fake.cancelCalls, contains(scheduledId));
        expect(fake.pendingRequests, isNot(contains(scheduledId)));
        expect(fake.scheduleExactDailyCalls, isEmpty);

        await service.fireFrontChangeReminders({
          'alex',
        }, previousFronterIds: const {});

        expect(fake.showImmediateCalls, hasLength(1));
        expect(fake.immediatePayloads, [
          'prism:reminder:immediate:trigger-changed',
        ]);
      },
    );

    test(
      'rescheduleAll cancels stale scheduled notification after fresh startup',
      () async {
        final fake = _FakeLocalNotificationService();
        final oldService = ReminderSchedulerService(fake);

        await oldService.rescheduleAll([_reminder(id: 'fresh-trigger')]);
        final scheduledId = fake.scheduleExactDailyCalls.single.$1;
        fake.pendingRequests[scheduledId] = PendingNotificationRequest(
          scheduledId,
          'Test',
          'msg',
          null,
        );
        fake.resetCalls();

        final freshService = ReminderSchedulerService(fake);
        await freshService.rescheduleAll([
          _reminder(
            id: 'fresh-trigger',
            trigger: ReminderTrigger.onFrontChange,
          ),
        ]);

        expect(fake.cancelCalls, contains(scheduledId));
        expect(fake.pendingRequests, isNot(contains(scheduledId)));
        expect(fake.scheduleExactDailyCalls, isEmpty);
      },
    );

    test(
      'rescheduleAll preserves unchanged delayed front-change one-shot',
      () async {
        final fake = _FakeLocalNotificationService();
        final service = ReminderSchedulerService(fake);

        final reminder = _reminder(
          id: 'delayed-front-change',
          trigger: ReminderTrigger.onFrontChange,
          delayHours: 4,
          message: 'old message',
        );
        await service.rescheduleAll([reminder]);
        await service.fireFrontChangeReminders({
          'alex',
        }, previousFronterIds: const {});
        final delayedId = fake.scheduleOneShotCalls.single.id;
        fake.resetCalls();

        await service.rescheduleAll([reminder]);

        expect(fake.cancelCalls, isNot(contains(delayedId)));
        expect(fake.pendingRequests, contains(delayedId));
        expect(fake.scheduleOneShotCalls, isEmpty);
      },
    );

    test(
      'rescheduleAll cancels changed delayed front-change one-shot before re-arming',
      () async {
        final fake = _FakeLocalNotificationService();
        final service = ReminderSchedulerService(fake);

        await service.rescheduleAll([
          _reminder(
            id: 'delayed-front-change',
            trigger: ReminderTrigger.onFrontChange,
            delayHours: 4,
            message: 'old message',
          ),
        ]);
        await service.fireFrontChangeReminders({
          'alex',
        }, previousFronterIds: const {});
        final delayedId = fake.scheduleOneShotCalls.single.id;
        fake.resetCalls();

        await service.rescheduleAll([
          _reminder(
            id: 'delayed-front-change',
            trigger: ReminderTrigger.onFrontChange,
            delayHours: 2,
            message: 'updated message',
          ),
        ]);

        expect(fake.cancelCalls, contains(delayedId));
        expect(fake.pendingRequests, isNot(contains(delayedId)));
        expect(fake.scheduleOneShotCalls, isEmpty);

        await service.fireFrontChangeReminders({
          'alex',
        }, previousFronterIds: const {});

        expect(fake.scheduleOneShotCalls, hasLength(1));
        expect(fake.scheduleOneShotCalls.single.body, 'updated message');
      },
    );
  });

  // ── Inactive / onFrontChange routing guards ────────────────────────

  group('scheduleReminder — guards', () {
    test('inactive reminder is skipped', () async {
      final fake = _FakeLocalNotificationService();
      final service = ReminderSchedulerService(fake);
      final reminder = _reminder(id: 'r-inactive', isActive: false);

      await service.scheduleReminder(reminder);

      expect(
        fake.methodCalls.where((m) => m.startsWith('scheduleExact')).length,
        0,
      );
    });

    test(
      'onFrontChange reminder does not call the notification plugin',
      () async {
        final fake = _FakeLocalNotificationService();
        final service = ReminderSchedulerService(fake);
        final reminder = _reminder(
          id: 'r-fc',
          trigger: ReminderTrigger.onFrontChange,
        );

        await service.scheduleReminder(reminder);

        expect(
          fake.methodCalls.where((m) => m.startsWith('scheduleExact')).length,
          0,
        );
      },
    );
  });

  // ── Per-member firing filter (plan 06) ──────────────────────────────

  group('fireFrontChangeReminders — target filter', () {
    test('null target fires on any switch', () async {
      final fake = _FakeLocalNotificationService();
      final service = ReminderSchedulerService(fake);
      await service.scheduleReminder(
        _reminder(
          id: 'r-any',
          trigger: ReminderTrigger.onFrontChange,
          // targetMemberId intentionally null.
        ),
      );

      await service.fireFrontChangeReminders({
        'alex',
      }, previousFronterIds: const {});
      await service.fireFrontChangeReminders({
        'sam',
      }, previousFronterIds: const {});
      await service.fireFrontChangeReminders(
        const <String>{},
        previousFronterIds: const {},
      );

      expect(fake.showImmediateCalls, hasLength(3));
    });

    test('member target fires only when that member starts fronting', () async {
      final fake = _FakeLocalNotificationService();
      final service = ReminderSchedulerService(fake);
      await service.scheduleReminder(
        _reminder(
          id: 'r-alex',
          trigger: ReminderTrigger.onFrontChange,
          targetMemberId: 'alex',
        ),
      );
      var previous = <String>{};
      Future<int> change(Set<String> current) async {
        fake.showImmediateCalls.clear();
        await service.fireFrontChangeReminders(
          current,
          previousFronterIds: previous,
        );
        previous = current;
        return fake.showImmediateCalls.length;
      }

      expect(await change({'sam'}), 0);
      expect(await change({'sam', 'alex'}), 1);
      expect(await change({'alex'}), 0, reason: 'sam left, alex stayed');
      expect(await change({'alex', 'kit'}), 0, reason: 'kit joined');
      expect(await change({'kit'}), 0, reason: 'alex left');
      expect(await change({'alex'}), 1, reason: 'alex came back');
    });

    test(
      'mix: null target always fires, targeted only when matching',
      () async {
        final fake = _FakeLocalNotificationService();
        final service = ReminderSchedulerService(fake);
        await service.scheduleReminder(
          _reminder(
            id: 'r-any',
            name: 'any',
            trigger: ReminderTrigger.onFrontChange,
          ),
        );
        await service.scheduleReminder(
          _reminder(
            id: 'r-alex',
            name: 'alex',
            trigger: ReminderTrigger.onFrontChange,
            targetMemberId: 'alex',
          ),
        );

        await service.fireFrontChangeReminders({
          'sam',
        }, previousFronterIds: const {});
        // Only the null-target reminder fires.
        expect(fake.showImmediateCalls, hasLength(1));
        expect(fake.showImmediateCalls.single.$2, 'any');

        fake.showImmediateCalls.clear();
        await service.fireFrontChangeReminders({
          'alex',
        }, previousFronterIds: const {});
        // Both fire.
        expect(fake.showImmediateCalls, hasLength(2));
      },
    );

    test(
      'delayHours schedules a delayed notification instead of immediate',
      () async {
        final fake = _FakeLocalNotificationService();
        final service = ReminderSchedulerService(fake);
        await service.scheduleReminder(
          _reminder(
            id: 'r-delay',
            name: 'hydrate',
            message: 'check in',
            trigger: ReminderTrigger.onFrontChange,
            delayHours: 4,
          ),
        );

        final before = DateTime.now();
        await service.fireFrontChangeReminders({
          'alex',
        }, previousFronterIds: const {});
        final after = DateTime.now();

        expect(fake.showImmediateCalls, isEmpty);
        expect(fake.scheduleOneShotCalls, hasLength(1));
        final call = fake.scheduleOneShotCalls.single;
        expect(call.title, 'hydrate');
        expect(call.body, 'check in');
        expect(
          call.scheduledFor.isBefore(before.add(const Duration(hours: 4))),
          isFalse,
        );
        expect(
          call.scheduledFor.isAfter(after.add(const Duration(hours: 4))),
          isFalse,
        );
      },
    );
  });

  // ── activeFronterMemberIds helper (per-member set computation) ─────

  group('activeFronterMemberIds', () {
    test('empty session list → empty set', () {
      expect(activeFronterMemberIds(const []), isEmpty);
    });

    test('single member session → one-element set', () {
      final s = _session(id: 's1', memberId: 'alex');
      expect(activeFronterMemberIds([s]), {'alex'});
    });

    test('two per-member sessions → two-element set (co-fronting)', () {
      final a = _session(id: 's1', memberId: 'alex');
      final b = _session(id: 's2', memberId: 'sam');
      expect(activeFronterMemberIds([a, b]), {'alex', 'sam'});
    });

    test('duplicate member_ids dedupe to one entry', () {
      final a = _session(id: 's1', memberId: 'alex');
      final aDup = _session(id: 's2', memberId: 'alex');
      expect(activeFronterMemberIds([a, aDup]), {'alex'});
    });

    test('null member_id rows are skipped defensively', () {
      final a = _session(id: 's1', memberId: 'alex');
      final orphan = _session(id: 's2', memberId: null);
      expect(activeFronterMemberIds([a, orphan]), {'alex'});
    });
  });

  // ── Listener: active-fronter-set change detection ──────────────────
  //
  // Drives reminderSchedulerListenerProvider via overridden providers and
  // asserts that fireFrontChangeReminders fires exactly when the set of
  // active member_ids changes between emissions of activeSessionsProvider.

  group('reminderSchedulerListenerProvider — set-change detection', () {
    late StreamController<List<FrontingSession>> sessions;
    late _FakeLocalNotificationService fake;
    late ProviderContainer container;
    late Reminder fcReminder;

    setUp(() async {
      sessions = StreamController<List<FrontingSession>>.broadcast();
      fake = _FakeLocalNotificationService();
      fcReminder = _reminder(
        id: 'fc-any',
        trigger: ReminderTrigger.onFrontChange,
      );
      container = ProviderContainer(
        overrides: [
          localNotificationServiceProvider.overrideWithValue(fake),
          activeSessionsProvider.overrideWith((ref) => sessions.stream),
          remindersEnabledProvider.overrideWithValue(true),
          // Empty stream — we drive the on-front-change reminder by
          // registering it directly on the service to bypass the 500ms
          // rescheduleAll debounce.
          remindersProvider.overrideWith(
            (ref) => const Stream<List<Reminder>>.empty(),
          ),
        ],
      );
      // Pre-register the on-front-change reminder on the service so its
      // pending list is populated before the listener fires.
      await container
          .read(reminderSchedulerServiceProvider)
          .scheduleReminder(fcReminder);
    });

    tearDown(() async {
      container.dispose();
      await sessions.close();
    });

    Future<void> emit(List<FrontingSession> next) async {
      sessions.add(next);
      // Yield to let the stream subscriber observe the new value and the
      // listener fire its callback. pumpEventQueue drains the microtask
      // queue, which is where stream events are dispatched.
      await pumpEventQueue();
    }

    /// Force the listener provider + its dependencies to build, ensuring
    /// the StreamProvider's subscription to our controller is attached
    /// before we add the first event (broadcast streams drop pre-subscribe
    /// events).
    ///
    /// We hold an explicit `container.listen` on `activeSessionsProvider`
    /// because `ref.listen` inside the listener provider alone is not
    /// enough to keep the StreamProvider's source subscription alive in
    /// the test container — without an external observer, Riverpod skips
    /// dispatching state updates and our callback never runs.
    Future<void> attach() async {
      container.read(reminderSchedulerListenerProvider);
      container.listen<AsyncValue<List<FrontingSession>>>(
        activeSessionsProvider,
        (_, _) {},
        fireImmediately: true,
      );
      await pumpEventQueue();
    }

    test('initial emission alone does not fire (no prior set)', () async {
      // Read the listener provider so it subscribes.
      await attach();
      await emit([_session(id: 's1', memberId: 'alex')]);

      expect(fake.showImmediateCalls, isEmpty);
    });

    test('no active fronters across emissions → no fire', () async {
      await attach();
      await emit(const []);
      await emit(const []);

      expect(fake.showImmediateCalls, isEmpty);
    });

    test('first member becomes active → fires (set {} → {alex})', () async {
      await attach();
      await emit(const []); // establish prior empty set
      await emit([_session(id: 's1', memberId: 'alex')]);

      expect(fake.showImmediateCalls, hasLength(1));
    });

    test('co-fronter added → fires (set {alex} → {alex, sam})', () async {
      await attach();
      await emit([_session(id: 's1', memberId: 'alex')]);
      await emit([
        _session(id: 's1', memberId: 'alex'),
        _session(id: 's2', memberId: 'sam'),
      ]);

      expect(fake.showImmediateCalls, hasLength(1));
    });

    test(
      'targeted reminder stays quiet while its member keeps fronting',
      () async {
        await container
            .read(reminderSchedulerServiceProvider)
            .scheduleReminder(
              _reminder(
                id: 'fc-alex',
                name: 'alex only',
                trigger: ReminderTrigger.onFrontChange,
                targetMemberId: 'alex',
              ),
            );
        int alexCalls() =>
            fake.showImmediateCalls.where((c) => c.$2 == 'alex only').length;
        final alex = _session(id: 's1', memberId: 'alex');
        final sam = _session(id: 's2', memberId: 'sam');

        await attach();
        await emit(const []);
        await emit([alex]);
        expect(alexCalls(), 1);
        await emit([alex, sam]);
        await emit([alex]);
        expect(alexCalls(), 1);
      },
    );

    test('co-fronter removed → fires (set {alex, sam} → {alex})', () async {
      await attach();
      await emit([
        _session(id: 's1', memberId: 'alex'),
        _session(id: 's2', memberId: 'sam'),
      ]);
      await emit([_session(id: 's1', memberId: 'alex')]);

      expect(fake.showImmediateCalls, hasLength(1));
    });

    test('one ends, another starts → fires (swap {alex} → {sam})', () async {
      await attach();
      await emit([_session(id: 's1', memberId: 'alex')]);
      await emit([_session(id: 's2', memberId: 'sam')]);

      expect(fake.showImmediateCalls, hasLength(1));
    });

    test('same member set across emissions → no fire', () async {
      await attach();
      await emit([_session(id: 's1', memberId: 'alex')]);
      // Same active member_id, but a different session row id (e.g. an
      // edit replaced the row). Member set unchanged → no reminder.
      await emit([_session(id: 's1-edited', memberId: 'alex')]);

      expect(fake.showImmediateCalls, isEmpty);
    });

    test('all fronters end → fires (set {alex} → {})', () async {
      await attach();
      await emit([_session(id: 's1', memberId: 'alex')]);
      await emit(const []);

      expect(fake.showImmediateCalls, hasLength(1));
    });
  });
}

FrontingSession _session({
  required String id,
  required String? memberId,
  DateTime? startTime,
  DateTime? endTime,
}) {
  return FrontingSession(
    id: id,
    startTime: startTime ?? DateTime(2026, 1, 1, 9),
    endTime: endTime,
    memberId: memberId,
  );
}
