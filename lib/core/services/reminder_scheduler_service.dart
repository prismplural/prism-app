import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show TimeOfDay;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:prism_plurality/core/services/local_notification_service.dart';
import 'package:prism_plurality/domain/models/fronting_session.dart';
import 'package:prism_plurality/domain/models/reminder.dart';
import 'package:prism_plurality/features/fronting/providers/fronting_providers.dart';
import 'package:prism_plurality/features/reminders/providers/reminders_providers.dart';
import 'package:prism_plurality/features/settings/providers/settings_providers.dart';

/// Service that schedules and cancels local notifications for reminders.
///
/// Delegates all plugin interaction to [LocalNotificationService] and tracks
/// pending front-change reminders in memory (fired when a front change is
/// detected).
class ReminderSchedulerService {
  ReminderSchedulerService(this._localService);

  final LocalNotificationService _localService;

  static const _channelId = 'reminders';
  static const _channelName = 'Reminders';
  static const _channelDesc = 'Custom reminder notifications';

  /// Start of the notification ID range for reminders. Non-overlapping with
  /// habits (3_000_000–3_100_029) and fronting (1000–2000). The 100k-wide
  /// hash space keeps birthday-paradox collisions negligible (~1% at 50
  /// items, ~5% at 100) compared to the previous 10k space (~12% at 50).
  static const _idRangeStart = 20000000;
  static const _idRangeMod = 100000;
  static const _idRangeEndExclusive =
      _idRangeStart +
      _idRangeMod +
      LocalNotificationService.maxIntervalOccurrences;
  static const _scheduledPayloadPrefix = 'prism:reminder:scheduled:';
  static const _frontChangeDelayedPayloadPrefix =
      'prism:reminder:front-change-delayed:';

  /// Active front-change reminders awaiting a front switch.
  final List<Reminder> _pendingFrontChangeReminders = [];
  final _generations = <String, int>{};
  Future<void> _rescheduling = Future.value();

  /// Schedule a single reminder notification.
  ///
  /// For [ReminderTrigger.scheduled] reminders, a repeating local notification
  /// is scheduled. For [ReminderTrigger.onFrontChange] reminders, the reminder
  /// is stored in [_pendingFrontChangeReminders] and fired when
  /// [fireFrontChangeReminders] is called.
  Future<void> scheduleReminder(Reminder reminder) async {
    if (!reminder.isActive) return;

    switch (reminder.trigger) {
      case ReminderTrigger.scheduled:
        final generation = _generations.update(
          reminder.id,
          (value) => value + 1,
          ifAbsent: () => 1,
        );
        await _scheduleRepeating(reminder, generation);
      case ReminderTrigger.onFrontChange:
        _pendingFrontChangeReminders.removeWhere((r) => r.id == reminder.id);
        _pendingFrontChangeReminders.add(reminder);
    }
  }

  /// Cancel a reminder notification by its id.
  Future<void> cancelReminder(String id) async {
    _generations.update(id, (value) => value + 1, ifAbsent: () => 1);
    await _localService.cancelRange(
      _notificationIdBase(id),
      LocalNotificationService.maxIntervalOccurrences,
    );
    _pendingFrontChangeReminders.removeWhere((r) => r.id == id);
  }

  /// Cancel stale reminder notifications and reschedule from the provided list.
  ///
  /// [reminders] must include inactive reminders too, so toggling a reminder
  /// off gives the scheduler the ID it needs to cancel old platform schedules.
  /// Deleted reminders may already be absent from the database stream, so this
  /// also scans pending platform notifications in Prism's reminder ID namespace
  /// and cancels any ID that no active scheduled reminder, or unchanged active
  /// front-change one-shot, still owns.
  Future<void> rescheduleAll(
    List<Reminder> reminders, {
    bool remindersEnabled = true,
  }) {
    final result = _rescheduling.then(
      (_) => _rescheduleAll(reminders, remindersEnabled),
    );
    _rescheduling = result.catchError((Object _) {});
    return result;
  }

  Future<void> _rescheduleAll(
    List<Reminder> reminders,
    bool remindersEnabled,
  ) async {
    _pendingFrontChangeReminders.clear();

    final activeReminders = remindersEnabled
        ? reminders.where((r) => r.isActive).toList()
        : const <Reminder>[];
    await _cancelStalePlatformNotifications(
      _expectedNotificationIds(activeReminders),
    );

    for (final reminder in reminders) {
      if (!remindersEnabled || !reminder.isActive) {
        await cancelReminder(reminder.id);
      } else {
        await scheduleReminder(reminder);
      }
    }
  }

  /// Fire pending front-change reminders for a change of the fronter set.
  ///
  /// A reminder with [Reminder.targetMemberId] = null fires on any change.
  /// A reminder with a target member fires only when that member (or the
  /// custom-front-tagged member representing an SP custom front) starts
  /// fronting: in [currentFronterIds] but not in [previousFronterIds]. Someone
  /// else joining or leaving while they stay in front is not a new front.
  ///
  /// Note: This is local-device-only. These reminders fire when THIS device
  /// observes the front change — either because it initiated the switch, or
  /// because it received the switch via sync while Prism was running (or
  /// during an iOS/Android background sync run). They will NOT fire promptly
  /// when the app is closed and a co-fronter switches on another device.
  /// The CreateReminderSheet discloses this to users.
  Future<void> fireFrontChangeReminders(
    Set<String> currentFronterIds, {
    required Set<String> previousFronterIds,
  }) async {
    for (final reminder in _pendingFrontChangeReminders) {
      final target = reminder.targetMemberId;
      if (target != null &&
          (!currentFronterIds.contains(target) ||
              previousFronterIds.contains(target))) {
        continue;
      }
      final delayHours = reminder.delayHours ?? 0;
      if (delayHours > 0) {
        await _scheduleDelayed(reminder, Duration(hours: delayHours));
      } else {
        await _showImmediate(reminder);
      }
    }
  }

  // ── Private helpers ─────────────────────────────────────────────

  Future<void> _scheduleRepeating(Reminder reminder, int generation) async {
    final time =
        _parseTime(reminder.timeOfDay) ?? const TimeOfDay(hour: 9, minute: 0);

    const androidDetails = AndroidNotificationDetails(
      _channelId,
      _channelName,
      channelDescription: _channelDesc,
      importance: Importance.defaultImportance,
      priority: Priority.defaultPriority,
    );
    const darwinDetails = DarwinNotificationDetails();
    const details = NotificationDetails(
      android: androidDetails,
      iOS: darwinDetails,
      macOS: darwinDetails,
    );

    // Cancel ALL slots first — covers the single-ID case (daily), the
    // multi-ID weekly case (base+0..base+6), and the interval case
    // (base+0..base+N) to prevent stale notifications.
    await _localService.cancelRange(
      _notificationIdBase(reminder.id),
      LocalNotificationService.maxIntervalOccurrences,
    );

    if (_generations[reminder.id] != generation) return;
    final baseId = _notificationIdBase(reminder.id);

    switch (reminder.frequency) {
      case ReminderFrequency.daily:
        await _localService.scheduleExactDaily(
          id: baseId,
          title: reminder.name,
          body: reminder.message,
          time: time,
          details: details,
          payload: _scheduledPayload(reminder.id),
        );

      case ReminderFrequency.weekly:
        // Defense-in-depth: even though the mapper guards corrupt rows,
        // direct callers via providers could bypass it. Drop out-of-range
        // weekdays and dedupe so each weekday schedules exactly once.
        final days =
            (reminder.weeklyDays ?? const <int>[])
                .where((d) => d >= 0 && d <= 6)
                .toSet()
                .toList()
              ..sort();
        if (days.isEmpty) return;
        for (var i = 0; i < days.length; i++) {
          if (_generations[reminder.id] != generation) return;
          await _localService.scheduleExactWeekly(
            id: baseId + i,
            title: reminder.name,
            body: reminder.message,
            time: time,
            weekday: days[i],
            details: details,
            payload: _scheduledPayload(reminder.id),
          );
        }

      case ReminderFrequency.interval:
        final intervalDays = reminder.intervalDays ?? 1;
        if (intervalDays <= 1) {
          await _localService.scheduleExactDaily(
            id: baseId,
            title: reminder.name,
            body: reminder.message,
            time: time,
            details: details,
            payload: _scheduledPayload(reminder.id),
          );
        } else {
          await _localService.scheduleExactInterval(
            idBase: baseId,
            title: reminder.name,
            body: reminder.message,
            time: time,
            intervalDays: intervalDays,
            details: details,
            payload: _scheduledPayload(reminder.id),
          );
        }
    }
  }

  Future<void> _showImmediate(Reminder reminder) async {
    final details = _notificationDetails(importance: Importance.high);
    await _localService.showImmediate(
      id: _notificationIdBase(reminder.id),
      title: reminder.name,
      body: reminder.message,
      details: details,
      payload: 'prism:reminder:immediate:${reminder.id}',
    );
  }

  Future<void> _scheduleDelayed(Reminder reminder, Duration delay) async {
    final details = _notificationDetails(importance: Importance.high);
    await _localService.scheduleOneShot(
      id: _notificationIdBase(reminder.id),
      title: reminder.name,
      body: reminder.message,
      scheduledFor: DateTime.now().add(delay),
      details: details,
      payload: _frontChangeDelayedPayload(reminder),
    );
  }

  NotificationDetails _notificationDetails({required Importance importance}) {
    final androidDetails = AndroidNotificationDetails(
      _channelId,
      _channelName,
      channelDescription: _channelDesc,
      importance: importance,
      priority: importance == Importance.high
          ? Priority.high
          : Priority.defaultPriority,
    );
    const darwinDetails = DarwinNotificationDetails();
    final details = NotificationDetails(
      android: androidDetails,
      iOS: darwinDetails,
      macOS: darwinDetails,
    );
    return details;
  }

  /// Generates a stable base notification ID from a reminder ID string.
  ///
  /// Weekly scheduling uses `base + i` for each selected weekday (i in 0..6);
  /// interval scheduling uses `base + i` for each occurrence. The collision
  /// space is bounded by [_idRangeMod] for [LocalNotificationService.cancelRange].
  int _notificationIdBase(String id) {
    return _idRangeStart + (_stableStringHash(id) % _idRangeMod);
  }

  Future<void> _cancelStalePlatformNotifications(
    _ExpectedReminderNotifications expected,
  ) async {
    final pending = await _localService.pendingNotificationRequests();
    for (final request in pending) {
      final id = request.id;
      if (!_isReminderNotificationId(id) || expected.contains(request)) {
        continue;
      }
      await _localService.cancel(id);
    }
  }

  _ExpectedReminderNotifications _expectedNotificationIds(
    Iterable<Reminder> activeReminders,
  ) {
    final scheduledIds = <int>{};
    final frontChangePayloads = <int, String>{};
    for (final reminder in activeReminders) {
      final base = _notificationIdBase(reminder.id);
      switch (reminder.trigger) {
        case ReminderTrigger.scheduled:
          for (
            var i = 0;
            i < LocalNotificationService.maxIntervalOccurrences;
            i++
          ) {
            scheduledIds.add(base + i);
          }
        case ReminderTrigger.onFrontChange:
          frontChangePayloads[base] = _frontChangeDelayedPayload(reminder);
      }
    }
    return _ExpectedReminderNotifications(
      scheduledIds: scheduledIds,
      frontChangePayloads: frontChangePayloads,
    );
  }

  bool _isReminderNotificationId(int id) =>
      id >= _idRangeStart && id < _idRangeEndExclusive;

  String _scheduledPayload(String reminderId) {
    return '$_scheduledPayloadPrefix$reminderId';
  }

  String _frontChangeDelayedPayload(Reminder reminder) {
    return '$_frontChangeDelayedPayloadPrefix${reminder.id}:'
        '${jsonEncode([reminder.name, reminder.message, reminder.delayHours, reminder.targetMemberId])}';
  }

  /// FNV-1a over UTF-16 code units. Do not use [String.hashCode] for platform
  /// notification IDs; its stability contract is process-local.
  int _stableStringHash(String value) {
    const fnvOffset = 0x811c9dc5;
    const fnvPrime = 0x01000193;
    var hash = fnvOffset;
    for (final codeUnit in value.codeUnits) {
      hash ^= codeUnit;
      hash = (hash * fnvPrime) & 0xffffffff;
    }
    return hash & 0x7fffffff;
  }

  /// Parses a time string in "HH:mm" format into a [TimeOfDay].
  /// Returns null if the string is null, malformed, or out of range.
  /// Out-of-range values like "25:70" would silently normalize to a wrong
  /// time when fed through DateTime, so reject them up front.
  TimeOfDay? _parseTime(String? time) {
    if (time == null) return null;
    final parts = time.split(':');
    if (parts.length != 2) return null;
    final hour = int.tryParse(parts[0]);
    final minute = int.tryParse(parts[1]);
    if (hour == null || minute == null) return null;
    if (hour < 0 || hour > 23 || minute < 0 || minute > 59) return null;
    return TimeOfDay(hour: hour, minute: minute);
  }
}

class _ExpectedReminderNotifications {
  const _ExpectedReminderNotifications({
    required this.scheduledIds,
    required this.frontChangePayloads,
  });

  final Set<int> scheduledIds;
  final Map<int, String> frontChangePayloads;

  bool contains(PendingNotificationRequest request) {
    if (scheduledIds.contains(request.id)) {
      return true;
    }
    final expectedPayload = frontChangePayloads[request.id];
    return expectedPayload != null && request.payload == expectedPayload;
  }
}

/// Provides the [ReminderSchedulerService] singleton instance.
final reminderSchedulerServiceProvider = Provider<ReminderSchedulerService>((
  ref,
) {
  return ReminderSchedulerService(ref.watch(localNotificationServiceProvider));
});

/// Provider that watches reminders and reschedules notifications
/// whenever the list changes (from local edits or remote sync).
///
/// Also watches active fronting sessions and fires front-change reminders
/// when sessions change.
///
/// This provider should be kept alive at the app level via `ref.listen`
/// in [PrismApp].
final reminderSchedulerListenerProvider = Provider<void>((ref) {
  final service = ref.watch(reminderSchedulerServiceProvider);

  // Debounce timer for rescheduleAll — prevents rapid-fire rescheduling
  // during sync bursts where many reminder entities arrive in quick
  // succession. Only the last emission within the 500ms window fires.
  Timer? debounceTimer;
  ref.onDispose(() => debounceTimer?.cancel());

  void scheduleReminderReschedule() {
    final reminders = ref.read(remindersProvider).value;
    if (reminders != null) {
      final remindersEnabled = ref.read(remindersEnabledProvider);
      debounceTimer?.cancel();
      debounceTimer = Timer(const Duration(milliseconds: 500), () {
        service
            .rescheduleAll(reminders, remindersEnabled: remindersEnabled)
            .catchError((e) {
              debugPrint('Reminder reschedule failed (non-fatal): $e');
            });
      });
    }
  }

  // Watch all non-deleted reminders, not just active reminders. Inactive rows
  // must still reach the scheduler so their platform notifications are
  // cancelled when a user toggles them off.
  ref.listen(
    remindersProvider,
    (_, _) => scheduleReminderReschedule(),
    fireImmediately: true,
  );
  ref.listen(remindersEnabledProvider, (_, _) => scheduleReminderReschedule());

  // Watch active fronting sessions and fire front-change reminders when
  // the active-fronter member set changes.
  //
  // Per-member model: each row is one member's session. The "active fronter
  // set" is the set of member_ids across all currently-active normal
  // sessions (activeSessionsProvider already filters to session_type=normal,
  // end_time IS NULL, is_deleted=0). A "front change" is any add/remove of
  // a member from this set — solo→co-front, co-front→solo, swap, or
  // anyone-fronting ⇄ no-one-fronting.
  ref.listen(activeSessionsProvider, (previous, next) {
    final previousSessions = previous?.value;
    final currentSessions = next.value;

    // Only fire on actual changes, not on initial load.
    if (previousSessions == null || currentSessions == null) return;

    final previousMemberIds = activeFronterMemberIds(previousSessions);
    final currentMemberIds = activeFronterMemberIds(currentSessions);
    if (_setsEqual(previousMemberIds, currentMemberIds)) return;

    service
        .fireFrontChangeReminders(
          currentMemberIds,
          previousFronterIds: previousMemberIds,
        )
        .catchError((e) {
          debugPrint('Front-change reminder fire failed (non-fatal): $e');
        });
  });
});

/// Collects member_ids from a list of active per-member sessions.
///
/// Defensive: skips rows with a null member_id (shouldn't happen for active
/// sessions under the per-member model, but the schema permits it).
@visibleForTesting
Set<String> activeFronterMemberIds(List<FrontingSession> sessions) {
  final ids = <String>{};
  for (final s in sessions) {
    final mid = s.memberId;
    if (mid != null) ids.add(mid);
  }
  return ids;
}

bool _setsEqual<T>(Set<T> a, Set<T> b) {
  if (a.length != b.length) return false;
  return a.containsAll(b);
}
