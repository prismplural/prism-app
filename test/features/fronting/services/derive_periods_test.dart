import 'package:flutter_test/flutter_test.dart';
import 'package:prism_plurality/domain/models/fronting_session.dart';
import 'package:prism_plurality/domain/models/member.dart';
import 'package:prism_plurality/features/fronting/services/derive_periods.dart';

FrontingSession _s({
  required String id,
  required String memberId,
  required DateTime start,
  DateTime? end,
}) =>
    FrontingSession(id: id, memberId: memberId, startTime: start, endTime: end);

FrontingSession _sleep({
  required String id,
  required DateTime start,
  DateTime? end,
}) => FrontingSession(
  id: id,
  startTime: start,
  endTime: end,
  sessionType: SessionType.sleep,
);

Member _m(String id, {bool isAlwaysFronting = false}) => Member(
  id: id,
  name: id,
  createdAt: DateTime(2026, 1, 1),
  isAlwaysFronting: isAlwaysFronting,
);

DerivePeriodsInput _input({
  required List<FrontingSession> sessions,
  Map<String, Member>? members,
  DateTime? rangeStart,
  // `rangeEnd` is preserved as a *test-only* convenience knob: when the
  // caller passes `rangeEnd` (legacy tests do), we treat it as `now`.
  // Production no longer carries a `rangeEnd` — the derivation uses
  // `now` for everything that previously used `rangeEnd`. Tests that
  // pass both `rangeEnd` and `now` must pass identical values; the
  // helper asserts this so a stale test that relied on `now > rangeEnd`
  // (open-end substitution growing past the range) fails loudly.
  DateTime? rangeEnd,
  DateTime? now,
  Duration ephemeralThreshold = kEphemeralThreshold,
}) {
  final effectiveNow = now ?? rangeEnd ?? DateTime(2026, 4, 2);
  if (now != null && rangeEnd != null) {
    assert(
      now == rangeEnd,
      'now and rangeEnd must match in tests — production has no '
      'separate rangeEnd, the visible window is [rangeStart, now]',
    );
  }
  return DerivePeriodsInput(
    sessions: sessions,
    members: members ?? const {},
    rangeStart: rangeStart ?? DateTime(2026, 4, 1),
    now: effectiveNow,
    ephemeralThreshold: ephemeralThreshold,
  );
}

void main() {
  group('deriveMaximalPeriods', () {
    test('empty input → empty output', () {
      final result = deriveMaximalPeriods(_input(sessions: const []));
      expect(result, isEmpty);
    });

    test('single session 6:42–9:07 → 1 period', () {
      final start = DateTime(2026, 4, 1, 6, 42);
      final end = DateTime(2026, 4, 1, 9, 7);
      final result = deriveMaximalPeriods(
        _input(
          sessions: [_s(id: 's1', memberId: 'a', start: start, end: end)],
        ),
      );
      expect(result, hasLength(1));
      expect(result[0].start, start);
      expect(result[0].end, end);
      expect(result[0].activeMembers, ['a']);
      expect(result[0].sessionIds, ['s1']);
      expect(result[0].briefVisitors, isEmpty);
      expect(result[0].isOpenEnded, isFalse);
    });

    test('two members co-front entire range → 1 period with both', () {
      final start = DateTime(2026, 4, 1, 10);
      final end = DateTime(2026, 4, 1, 14);
      final result = deriveMaximalPeriods(
        _input(
          sessions: [
            _s(id: 's1', memberId: 'a', start: start, end: end),
            _s(id: 's2', memberId: 'b', start: start, end: end),
          ],
        ),
      );
      expect(result, hasLength(1));
      expect(result[0].activeMembers.toSet(), {'a', 'b'});
      expect(result[0].sessionIds.toSet(), {'s1', 's2'});
    });

    test('A → A+B → A pattern produces 3 periods', () {
      final t0 = DateTime(2026, 4, 1, 10);
      final t1 = DateTime(2026, 4, 1, 11);
      final t2 = DateTime(2026, 4, 1, 12);
      final t3 = DateTime(2026, 4, 1, 13);

      final result = deriveMaximalPeriods(
        _input(
          sessions: [
            _s(id: 'a', memberId: 'a', start: t0, end: t3),
            _s(id: 'b', memberId: 'b', start: t1, end: t2),
          ],
        ),
      );

      expect(result, hasLength(3));
      expect(result[0].activeMembers, ['a']);
      expect(result[0].start, t0);
      expect(result[0].end, t1);
      expect(result[1].activeMembers.toSet(), {'a', 'b'});
      expect(result[1].start, t1);
      expect(result[1].end, t2);
      expect(result[2].activeMembers, ['a']);
      expect(result[2].start, t2);
      expect(result[2].end, t3);
    });

    test('same-instant transition → 2 periods, no zero-length gap', () {
      final t0 = DateTime(2026, 4, 1, 10);
      final t1 = DateTime(2026, 4, 1, 12);
      final t2 = DateTime(2026, 4, 1, 14);

      final result = deriveMaximalPeriods(
        _input(
          sessions: [
            _s(id: 'a', memberId: 'a', start: t0, end: t1),
            _s(id: 'b', memberId: 'b', start: t1, end: t2),
          ],
        ),
      );

      expect(result, hasLength(2));
      expect(result[0].activeMembers, ['a']);
      expect(result[1].activeMembers, ['b']);
      // No zero-length "neither fronting" period in between.
      for (final p in result) {
        expect(
          p.duration > Duration.zero,
          isTrue,
          reason: 'period $p has zero duration',
        );
      }
    });

    test(
      'same member sessions separated by sleep gap stay separate periods',
      () {
        final firstStart = DateTime(2026, 4, 1, 1, 38);
        final sleepStart = DateTime(2026, 4, 1, 2, 50);
        final wakeTime = DateTime(2026, 4, 1, 7, 53);
        final secondEnd = DateTime(2026, 4, 1, 9);

        final result = deriveMaximalPeriods(
          _input(
            sessions: [
              _s(
                id: 'ethan-before-sleep',
                memberId: 'ethan',
                start: firstStart,
                end: sleepStart,
              ),
              _sleep(id: 'sleep', start: sleepStart, end: wakeTime),
              _s(
                id: 'ethan-after-wake',
                memberId: 'ethan',
                start: wakeTime,
                end: secondEnd,
              ),
            ],
            rangeStart: DateTime(2026, 4, 1),
            now: secondEnd,
          ),
        );

        expect(result, hasLength(2));
        expect(result[0].activeMembers, ['ethan']);
        expect(result[0].start, firstStart);
        expect(result[0].end, sleepStart);
        expect(result[0].sessionIds, ['ethan-before-sleep']);
        expect(result[1].activeMembers, ['ethan']);
        expect(result[1].start, wakeTime);
        expect(result[1].end, secondEnd);
        expect(result[1].sessionIds, ['ethan-after-wake']);
      },
    );

    test('ephemeral visitor in 2-hour period collapses to brief', () {
      // Default `ephemeralThreshold` is `Duration.zero` post-1B
      // smoke-test (every session gets its own row). This test
      // explicitly exercises the legacy collapse path with a 2-min
      // threshold so the brief-visitor code stays covered.
      final t0 = DateTime(2026, 4, 1, 10);
      final t3 = DateTime(2026, 4, 1, 12); // 2 hours
      final tBriefStart = DateTime(2026, 4, 1, 11);
      final tBriefEnd = DateTime(2026, 4, 1, 11, 0, 30); // 30s

      final result = deriveMaximalPeriods(
        _input(
          sessions: [
            _s(id: 'a', memberId: 'a', start: t0, end: t3),
            _s(id: 'b', memberId: 'b', start: tBriefStart, end: tBriefEnd),
          ],
          ephemeralThreshold: const Duration(minutes: 2),
        ),
      );

      // The 30s middle slice (active set {a,b}) is collapsed; only one
      // long period for {a} survives, with b as a brief visitor.
      expect(result, hasLength(1));
      expect(result[0].activeMembers, ['a']);
      expect(result[0].briefVisitors, hasLength(1));
      expect(result[0].briefVisitors.first.memberId, 'b');
      expect(
        result[0].briefVisitors.first.duration,
        tBriefEnd.difference(tBriefStart),
      );
    });

    test('default threshold (Duration.zero post-1B): every session gets its '
        'own row — no brief-visitor collapse', () {
      // Same shape as above but using the production default. Pins
      // the post-smoke-test behavior: a 30s pop-in by `b` during
      // `a`'s 2h front renders as three rows (a / a+b / a), not one
      // row with a "+b briefly" chip.
      final t0 = DateTime(2026, 4, 1, 10);
      final t3 = DateTime(2026, 4, 1, 12);
      final tBriefStart = DateTime(2026, 4, 1, 11);
      final tBriefEnd = DateTime(2026, 4, 1, 11, 0, 30);

      final result = deriveMaximalPeriods(
        _input(
          sessions: [
            _s(id: 'a', memberId: 'a', start: t0, end: t3),
            _s(id: 'b', memberId: 'b', start: tBriefStart, end: tBriefEnd),
          ],
        ),
      );

      expect(
        result,
        hasLength(3),
        reason:
            'no collapse: three periods — {a}, {a,b}, {a} — surface '
            'the short visit as its own row',
      );
      expect(result[0].activeMembers, ['a']);
      expect(result[1].activeMembers.toSet(), {'a', 'b'});
      expect(result[2].activeMembers, ['a']);
      for (final p in result) {
        expect(
          p.briefVisitors,
          isEmpty,
          reason: 'brief-visitor list stays empty under zero threshold',
        );
      }
    });

    test('open-ended session extends to now', () {
      final t0 = DateTime(2026, 4, 1, 10);
      final now = DateTime(2026, 4, 1, 15);

      final result = deriveMaximalPeriods(
        _input(
          sessions: [_s(id: 'a', memberId: 'a', start: t0, end: null)],
          rangeStart: DateTime(2026, 4, 1),
          now: now,
        ),
      );

      expect(result, hasLength(1));
      expect(result[0].start, t0);
      // Open-end substitution is `now` — there's no separate rangeEnd
      // in the contract anymore.
      expect(result[0].end, now);
      expect(result[0].isOpenEnded, isTrue);
    });

    test('400-day continuous host with shorter visitor in visible range', () {
      final hostStart = DateTime(2025, 1, 1);
      final visibleStart = DateTime(2026, 4, 1);
      final visibleEnd = DateTime(2026, 4, 2);
      final visitorStart = DateTime(2026, 4, 1, 14);
      final visitorEnd = DateTime(2026, 4, 1, 16);

      final result = deriveMaximalPeriods(
        _input(
          sessions: [
            _s(id: 'host', memberId: 'host', start: hostStart, end: null),
            _s(id: 'v', memberId: 'v', start: visitorStart, end: visitorEnd),
          ],
          rangeStart: visibleStart,
          rangeEnd: visibleEnd,
          now: visibleEnd,
        ),
      );

      // Three periods: host alone, host+v, host alone.
      expect(result, hasLength(3));
      expect(result[0].activeMembers, ['host']);
      expect(result[0].start, visibleStart); // clamped
      expect(result[1].activeMembers.toSet(), {'host', 'v'});
      expect(result[2].activeMembers, ['host']);
      // Host appears throughout.
      for (final p in result) {
        expect(p.activeMembers, contains('host'));
      }
    });

    test('is_always_fronting member is excluded from activeMembers', () {
      final hostStart = DateTime(2025, 1, 1);
      final visibleStart = DateTime(2026, 4, 1);
      final visibleEnd = DateTime(2026, 4, 2);
      final visitorStart = DateTime(2026, 4, 1, 14);
      final visitorEnd = DateTime(2026, 4, 1, 16);

      final result = deriveMaximalPeriods(
        _input(
          sessions: [
            _s(id: 'host', memberId: 'host', start: hostStart, end: null),
            _s(id: 'v', memberId: 'v', start: visitorStart, end: visitorEnd),
          ],
          members: {'host': _m('host', isAlwaysFronting: true), 'v': _m('v')},
          rangeStart: visibleStart,
          rangeEnd: visibleEnd,
          now: visibleEnd,
        ),
      );

      // Only the visitor's period (foreground) is rendered. Always-present
      // host is surfaced via alwaysPresentMembers, not activeMembers.
      expect(result, hasLength(1));
      expect(result[0].activeMembers, ['v']);
      expect(result[0].alwaysPresentMembers, ['host']);
    });

    test('avatar stack ordering: longest-active-at-period-start first', () {
      // C starts earliest, then A joins, then B joins. At the period
      // {A,B,C}, expected order is C, A, B (by firstStart ascending).
      final t0 = DateTime(2026, 4, 1, 10); // C starts
      final t1 = DateTime(2026, 4, 1, 11); // A joins
      final t2 = DateTime(2026, 4, 1, 12); // B joins
      final t3 = DateTime(2026, 4, 1, 13); // all end

      final result = deriveMaximalPeriods(
        _input(
          sessions: [
            _s(id: 'c', memberId: 'c', start: t0, end: t3),
            _s(id: 'a', memberId: 'a', start: t1, end: t3),
            _s(id: 'b', memberId: 'b', start: t2, end: t3),
          ],
        ),
      );

      // Find the period where all three are active.
      final triple = result.firstWhere(
        (p) => p.activeMembers.toSet().length == 3,
      );
      expect(triple.activeMembers, ['c', 'a', 'b']);
    });

    test('avatar stack ordering: tiebreak by selection (input) order', () {
      // A and B start at the same instant. Spec §2.3 says tiebreak is
      // the user's selection order from the add-front sheet — at the
      // storage layer this is the input stream order. The sort must
      // NOT alphabetize by memberId.
      final t0 = DateTime(2026, 4, 1, 10);
      final t1 = DateTime(2026, 4, 1, 11);
      final result = deriveMaximalPeriods(
        _input(
          sessions: [
            // Input order: b first, then a — that's the "selection order".
            _s(id: 's1', memberId: 'b', start: t0, end: t1),
            _s(id: 's2', memberId: 'a', start: t0, end: t1),
          ],
        ),
      );
      expect(result, hasLength(1));
      // Both share firstStart = t0; tiebreak is input order, so 'b'
      // (selected first) leads.
      expect(result[0].activeMembers, ['b', 'a']);
    });

    test('avatar stack ordering: input-order tiebreak survives reverse', () {
      final t0 = DateTime(2026, 4, 1, 10);
      final t1 = DateTime(2026, 4, 1, 11);
      // Same data, reversed input → 'a' is the selected-first one now.
      final result = deriveMaximalPeriods(
        _input(
          sessions: [
            _s(id: 's2', memberId: 'a', start: t0, end: t1),
            _s(id: 's1', memberId: 'b', start: t0, end: t1),
          ],
        ),
      );
      expect(result, hasLength(1));
      expect(result[0].activeMembers, ['a', 'b']);
    });

    test('sleep sessions are skipped', () {
      final t0 = DateTime(2026, 4, 1, 10);
      final t1 = DateTime(2026, 4, 1, 12);
      final result = deriveMaximalPeriods(
        _input(
          sessions: [
            FrontingSession(
              id: 'sleep',
              memberId: 'a',
              startTime: t0,
              endTime: t1,
              sessionType: SessionType.sleep,
            ),
          ],
        ),
      );
      expect(result, isEmpty);
    });

    test('deleted sessions are skipped', () {
      final t0 = DateTime(2026, 4, 1, 10);
      final t1 = DateTime(2026, 4, 1, 12);
      final result = deriveMaximalPeriods(
        _input(
          sessions: [
            FrontingSession(
              id: 'd',
              memberId: 'a',
              startTime: t0,
              endTime: t1,
              isDeleted: true,
            ),
          ],
        ),
      );
      expect(result, isEmpty);
    });

    test('Unknown-fronter row (memberId == null) is treated as no-op', () {
      final t0 = DateTime(2026, 4, 1, 10);
      final t1 = DateTime(2026, 4, 1, 12);
      final result = deriveMaximalPeriods(
        _input(
          sessions: [
            FrontingSession(
              id: 'u',
              memberId: null,
              startTime: t0,
              endTime: t1,
            ),
          ],
        ),
      );
      expect(result, isEmpty);
    });

    test('A → A+B → A: each period\'s sessionIds covers contributors', () {
      // Regression: sessionIds must reflect the active sessions
      // throughout the period, not just the boundary events. The
      // middle co-front period was previously missing 'a' (only the
      // boundary +b/-b events recorded), and the trailing {a} period
      // could spuriously inherit b's session id from the boundary
      // event.
      final t0 = DateTime(2026, 4, 1, 10);
      final t1 = DateTime(2026, 4, 1, 11);
      final t2 = DateTime(2026, 4, 1, 12);
      final t3 = DateTime(2026, 4, 1, 13);

      final result = deriveMaximalPeriods(
        _input(
          sessions: [
            _s(id: 'session-a', memberId: 'a', start: t0, end: t3),
            _s(id: 'session-b', memberId: 'b', start: t1, end: t2),
          ],
        ),
      );

      expect(result, hasLength(3));

      // Leading {a} period: only a's session.
      expect(result[0].activeMembers, ['a']);
      expect(result[0].sessionIds.toSet(), {'session-a'});

      // Middle {a, b} period: BOTH sessions are active throughout.
      expect(result[1].activeMembers.toSet(), {'a', 'b'});
      expect(result[1].sessionIds.toSet(), {'session-a', 'session-b'});

      // Trailing {a} period: only a's session, NOT b's.
      expect(result[2].activeMembers, ['a']);
      expect(result[2].sessionIds.toSet(), {'session-a'});
      expect(
        result[2].sessionIds,
        isNot(contains('session-b')),
        reason: 'b\'s session must not bleed into the trailing {a} period',
      );
    });

    test('isOpenEnded is scoped to the trailing-edge period only', () {
      // Regression: an active session must NOT mark earlier
      // closed periods as open-ended.
      final t0 = DateTime(2026, 4, 1, 8);
      final t1 = DateTime(2026, 4, 1, 9);
      final t2 = DateTime(2026, 4, 1, 12); // a's open session starts here
      final now = DateTime(2026, 4, 1, 15);

      final result = deriveMaximalPeriods(
        _input(
          sessions: [
            // Earlier closed period: just B.
            _s(id: 'closed-b', memberId: 'b', start: t0, end: t1),
            // Current/open: A.
            _s(id: 'open-a', memberId: 'a', start: t2, end: null),
          ],
          rangeStart: DateTime(2026, 4, 1),
          rangeEnd: now,
          now: now,
        ),
      );

      // Two periods: closed {b} and open {a}.
      expect(result, hasLength(2));
      // Earlier closed period must not be marked open-ended even
      // though a later session is currently open.
      final closed = result.firstWhere((p) => p.activeMembers.contains('b'));
      expect(
        closed.isOpenEnded,
        isFalse,
        reason: 'closed earlier periods must not render the live timer',
      );
      final open = result.firstWhere((p) => p.activeMembers.contains('a'));
      expect(open.isOpenEnded, isTrue);
    });

    test('closed session entirely within rangeStart..now clamps to its '
        'own endTime, not to now', () {
      // Post-rangeEnd-removal contract: the visible upper bound is
      // `now`. A closed session whose endTime is BEFORE `now` clamps
      // to its own endTime — it does NOT get extended forward. The
      // pre-bb469ee8 behavior used effectiveRangeEnd = max(now,
      // rangeEnd); the bb469ee8 fix used rangeEnd directly; the
      // current (rangeEnd-removed) contract uses `now` as the upper
      // clamp uniformly.
      final visibleStart = DateTime(2026, 4, 1);
      final closedStart = DateTime(2026, 4, 1, 10);
      final closedEnd = DateTime(2026, 4, 1, 11); // strictly before now
      final now = DateTime(2026, 4, 1, 15);

      final result = deriveMaximalPeriods(
        _input(
          sessions: [
            _s(id: 's', memberId: 'a', start: closedStart, end: closedEnd),
          ],
          rangeStart: visibleStart,
          now: now,
        ),
      );

      expect(result, hasLength(1));
      // End must be the session's own endTime, NOT now.
      expect(
        result[0].end,
        closedEnd,
        reason:
            'closed session within the window clamps to its own '
            'endTime, not now',
      );
      expect(result[0].isOpenEnded, isFalse);
    });

    test('closed session whose endTime is past now clamps to now (clock-skew '
        'or future-edited row)', () {
      // Edge case: a closed session was edited with an endTime in the
      // future relative to wall clock (or written under clock skew).
      // Per the new contract, that endTime clamps at `now`.
      final visibleStart = DateTime(2026, 4, 1);
      final closedStart = DateTime(2026, 4, 1, 10);
      final now = DateTime(2026, 4, 1, 12);
      final closedEnd = now.add(const Duration(hours: 5)); // past now

      final result = deriveMaximalPeriods(
        _input(
          sessions: [
            _s(id: 's', memberId: 'a', start: closedStart, end: closedEnd),
          ],
          rangeStart: visibleStart,
          now: now,
        ),
      );

      expect(result, hasLength(1));
      expect(
        result[0].end,
        now,
        reason: 'closed session whose endTime is past now clamps to now',
      );
      expect(
        result[0].isOpenEnded,
        isFalse,
        reason: 'closed sessions never render the live timer',
      );
    });

    test('cascading shorts: all-short input still emits one row', () {
      // Regression: fix: the previous collapse skipped every short
      // period when there were multiple in a row, producing empty
      // output for an all-short history. With a non-zero threshold,
      // we must emit at least one row covering the span with everyone
      // as briefs. Default threshold is zero post-1B; this test pins
      // the legacy code path with an explicit 2-min override.
      final t0 = DateTime(2026, 4, 1, 10);
      final result = deriveMaximalPeriods(
        _input(
          sessions: [
            _s(
              id: 's1',
              memberId: 'a',
              start: t0,
              end: t0.add(const Duration(seconds: 10)),
            ),
            _s(
              id: 's2',
              memberId: 'b',
              start: t0.add(const Duration(seconds: 15)),
              end: t0.add(const Duration(seconds: 25)),
            ),
            _s(
              id: 's3',
              memberId: 'c',
              start: t0.add(const Duration(seconds: 30)),
              end: t0.add(const Duration(seconds: 40)),
            ),
          ],
          ephemeralThreshold: const Duration(minutes: 2),
        ),
      );

      // All three are below the 2-minute threshold; expect a single
      // emitted row with all three as briefs.
      expect(result, hasLength(1));
      expect(result[0].briefVisitors.map((v) => v.memberId).toSet(), {
        'a',
        'b',
        'c',
      });
    });

    test('same-member tied handoff: A1 ends at T, A2 starts at T '
        '(different session ids) → merged period covers both, '
        'isOpenEnded reflects A2', () {
      // Regression: the snapshot-refresh predicate previously
      // checked only the active MEMBER set. A same-member tied
      // transition (A1 ends, A2 starts at the same instant for the
      // same member) kept stale activeSessionIds and hasOpenSession
      // because the active member set didn't change.
      //
      // Post-fix: the snapshot refreshes at the tied batch, so the
      // sweep emits two raw periods. The same-member merge step in
      // _collapseAndAnnotate folds them into a single visible period
      // whose sessionIds union both contributors and whose
      // isOpenEnded reflects the LATER session (A2, open).
      final t0 = DateTime(2026, 4, 1, 10);
      final t1 = DateTime(2026, 4, 1, 11);
      final t2 = DateTime(2026, 4, 1, 13);

      final result = deriveMaximalPeriods(
        _input(
          sessions: [
            // First session for member 'a': closes at t1.
            _s(id: 'a1', memberId: 'a', start: t0, end: t1),
            // Second session for member 'a': starts at the same instant
            // t1 (tied batch) and is OPEN (still ongoing).
            _s(id: 'a2', memberId: 'a', start: t1, end: null),
          ],
          rangeStart: DateTime(2026, 4, 1),
          rangeEnd: t2,
          now: t2,
        ),
      );

      // One merged period covering both halves. Without the snapshot
      // refresh fix, the merged period would still appear but its
      // sessionIds would only contain a1 (because the second raw
      // period's sessionIds snapshot was never updated).
      expect(result, hasLength(1));
      final merged = result.single;
      expect(merged.activeMembers, ['a']);
      expect(
        merged.sessionIds.toSet(),
        {'a1', 'a2'},
        reason:
            'merged same-member period must include BOTH contributing '
            'session ids — a2 was missing pre-fix because the snapshot '
            'never refreshed at the tied batch',
      );
      expect(
        merged.isOpenEnded,
        isTrue,
        reason:
            'merged period inherits a2\'s open-ended state — pre-fix, '
            'hasOpenSession was stale and the live timer was missing',
      );
    });

    test('same-member tied handoff: both closed → merged period unions '
        'sessionIds and stays closed', () {
      // Variant: both sides closed, ensuring the snapshot still
      // refreshes when only sessionIds change (the symmetric case)
      // and the merged period correctly stays closed.
      final t0 = DateTime(2026, 4, 1, 10);
      final t1 = DateTime(2026, 4, 1, 11);
      final t2 = DateTime(2026, 4, 1, 12);

      final result = deriveMaximalPeriods(
        _input(
          sessions: [
            _s(id: 'a1', memberId: 'a', start: t0, end: t1),
            _s(id: 'a2', memberId: 'a', start: t1, end: t2),
          ],
        ),
      );

      // Same-member merge folds the two raw periods into one.
      expect(result, hasLength(1));
      final merged = result.single;
      expect(merged.activeMembers, ['a']);
      expect(
        merged.sessionIds.toSet(),
        {'a1', 'a2'},
        reason: 'merged period must include both contributing session ids',
      );
      expect(merged.start, t0);
      expect(merged.end, t2);
      expect(
        merged.isOpenEnded,
        isFalse,
        reason: 'both sessions closed → merged period stays closed',
      );
    });

    test('all-short input with an OPEN current period does not collapse '
        'into a Unknown row', () {
      // Regression: fix: a just-started current front (under 2 minutes,
      // the ephemeral threshold) used to land in the all-short
      // shortcut, which zeroed out activeMembers and rendered as
      // "Unknown". The fix skips the all-short collapse when any raw
      // period has an open session.
      final now = DateTime(2026, 4, 1, 12);
      // Five short historical periods (each well under 2 min).
      final sessions = <FrontingSession>[];
      for (var i = 0; i < 5; i++) {
        final start = now.subtract(Duration(minutes: 30 - i * 5));
        sessions.add(
          _s(
            id: 'h$i',
            memberId: 'h$i',
            start: start,
            end: start.add(const Duration(seconds: 30)),
          ),
        );
      }
      // One open current period under 2 min: started 30s ago, no end.
      sessions.add(
        _s(
          id: 'current',
          memberId: 'now',
          start: now.subtract(const Duration(seconds: 30)),
          end: null,
        ),
      );

      final result = deriveMaximalPeriods(
        _input(
          sessions: sessions,
          rangeStart: now.subtract(const Duration(hours: 1)),
          rangeEnd: now,
          now: now,
        ),
      );

      // The open current period should be present as its own row
      // with activeMembers = ['now'], NOT collapsed into a brief-only
      // combined row.
      expect(result, isNotEmpty);
      final current = result
          .where((p) => p.activeMembers.contains('now'))
          .toList();
      expect(
        current,
        isNotEmpty,
        reason: 'open current period must not collapse to all-briefs',
      );
      expect(
        current.first.isOpenEnded,
        isTrue,
        reason: 'the open current period must render the live timer',
      );
    });

    test('all-short input with all closed sessions still emits one '
        'combined row (existing behavior preserved)', () {
      // Regression-pin: the all-short shortcut still fires when no
      // session is open and the threshold is non-zero. Same as the
      // "cascading shorts" test but expressed as a property of the
      // open-guard fix.
      final t0 = DateTime(2026, 4, 1, 10);
      final result = deriveMaximalPeriods(
        _input(
          sessions: [
            _s(
              id: 's1',
              memberId: 'a',
              start: t0,
              end: t0.add(const Duration(seconds: 10)),
            ),
            _s(
              id: 's2',
              memberId: 'b',
              start: t0.add(const Duration(seconds: 15)),
              end: t0.add(const Duration(seconds: 25)),
            ),
          ],
          ephemeralThreshold: const Duration(minutes: 2),
        ),
      );
      expect(result, hasLength(1));
      expect(
        result[0].activeMembers,
        isEmpty,
        reason: 'all-closed-short still collapses to brief-visitors-only row',
      );
      expect(result[0].briefVisitors.map((v) => v.memberId).toSet(), {
        'a',
        'b',
      });
      expect(result[0].isOpenEnded, isFalse);
    });

    test('future-dated session (start_time > now) is rejected by the '
        'derivation pre-pass', () {
      // The SQL overlap query uses a +30d lookahead so newly-inserted
      // rows reach the watch. A typo'd session with start_time =
      // tomorrow would slip through that SQL bound; the derivation
      // must filter it out so it doesn't produce visible periods.
      //
      // Cutoff is `input.now` (NOT `input.rangeEnd`) so a row inserted
      // a few ms after the bundle was captured — start ≈ now but >
      // captured-rangeEnd — round-trips cleanly.
      final now = DateTime(2026, 4, 1, 12);
      final visibleStart = now.subtract(const Duration(hours: 5));

      final result = deriveMaximalPeriods(
        _input(
          sessions: [
            // Real, in-range session.
            _s(
              id: 'real',
              memberId: 'a',
              start: now.subtract(const Duration(hours: 2)),
              end: now.subtract(const Duration(hours: 1)),
            ),
            // Future-dated typo: start_time is one day past now.
            _s(
              id: 'future',
              memberId: 'b',
              start: now.add(const Duration(days: 1)),
              end: now.add(const Duration(days: 1, hours: 1)),
            ),
          ],
          rangeStart: visibleStart,
          rangeEnd: now,
          now: now,
        ),
      );

      // Only the real session contributes to a period.
      expect(result, hasLength(1));
      expect(result.single.activeMembers, ['a']);
      // Sanity: 'b' must not appear anywhere — not as active, not as
      // brief, not in any period.
      for (final p in result) {
        expect(p.activeMembers, isNot(contains('b')));
        expect(p.briefVisitors.map((v) => v.memberId), isNot(contains('b')));
      }
    });

    test('open session started after subscription IS included '
        '(regression guard: rangeEnd no longer exists in the contract)', () {
      // Pre-fix bug: the future-dated cutoff was `input.rangeEnd`,
      // which the provider froze at subscription time. A row created
      // 1ms after subscribe had `startTime > capturedRangeEnd` and was
      // silently dropped forever. Post-fix `rangeEnd` doesn't exist —
      // the cutoff is `input.now` and the visible window upper bound
      // is also `input.now`, so a row whose start is shortly before
      // the live `now` round-trips cleanly.
      final liveNow = DateTime(2026, 4, 1, 12, 0, 5);
      // Row started 1ms ago — well before `now`, well after any
      // hypothetical earlier subscription.
      final mutationStart = liveNow.subtract(const Duration(milliseconds: 1));

      final result = deriveMaximalPeriods(
        _input(
          sessions: [
            _s(id: 'fresh', memberId: 'a', start: mutationStart, end: null),
          ],
          rangeStart: liveNow.subtract(const Duration(hours: 1)),
          now: liveNow,
        ),
      );

      expect(
        result,
        hasLength(1),
        reason:
            'a row whose start is before live now MUST appear in '
            'derived periods regardless of when the bundle was built',
      );
      expect(result.single.activeMembers, ['a']);
      expect(result.single.isOpenEnded, isTrue);
    });

    test('P1 regression: start-then-end after subscription — closed-session '
        'end clamping must NOT use a captured rangeEnd', () {
      // Concrete scenario from the field:
      //   T0 = subscribe time
      //   T1 = user starts a front (T1 > T0)
      //   T2 = user ends the front (T2 > T1)
      // Pre-fix, the bundle captured `rangeEnd = T0`. The closed-
      // session clamp was `min(endTime, rangeEnd) = min(T2, T0) = T0`.
      // That clamped end was BEFORE the session's own startTime, so
      // the row was dropped by `!clampedEnd.isAfter(clampedStart)`.
      // User taps add → taps end → row vanishes.
      //
      // Post-fix, the derivation uses `now` for the upper clamp
      // (`now` ≥ T2 since T2 just happened), so the session ends at
      // T2 and the row appears.
      final t0 = DateTime(2026, 4, 1, 12, 0, 0); // subscribe time
      final t1 = t0.add(const Duration(seconds: 30)); // start front
      // End at >2 min so the period stays out of ephemeral collapse —
      // this test is about the clamping bug, not collapse behavior.
      final t2 = t1.add(const Duration(minutes: 5)); // end front
      // Live `now` after the end. (Tests the entire chain at the
      // moment a fresh derivation runs after the end-front mutation.)
      final liveNow = t2.add(const Duration(seconds: 1));

      final result = deriveMaximalPeriods(
        _input(
          sessions: [_s(id: 'fresh', memberId: 'a', start: t1, end: t2)],
          rangeStart: t0.subtract(const Duration(hours: 1)),
          now: liveNow,
        ),
      );

      expect(
        result,
        hasLength(1),
        reason:
            'session that started AND ended after subscription must '
            'survive — the closed-session clamp is `now`, not a '
            'captured rangeEnd',
      );
      expect(result.single.activeMembers, ['a']);
      expect(result.single.start, t1);
      expect(result.single.end, t2);
      expect(result.single.isOpenEnded, isFalse);
    });

    test('session 1ms before now is included (boundary case)', () {
      // The future-dated cutoff is `!startTime.isAfter(now)`, so a
      // session whose startTime equals now passes the cutoff. The
      // session must also have a non-zero clamped span — a row with
      // start == now and no end clamps to a zero-duration interval
      // and is dropped by the normalize pass (correct: nothing to
      // render). We test the realistic boundary: a row inserted ~1ms
      // before the live wall clock.
      final now = DateTime(2026, 4, 1, 12);
      final result = deriveMaximalPeriods(
        _input(
          sessions: [
            _s(
              id: 'edge',
              memberId: 'a',
              start: now.subtract(const Duration(milliseconds: 1)),
              end: null,
            ),
          ],
          rangeStart: now.subtract(const Duration(hours: 1)),
          rangeEnd: now,
          now: now,
        ),
      );
      expect(
        result,
        hasLength(1),
        reason: 'a row inserted ~1ms before live now must be included',
      );
      expect(result.single.activeMembers, ['a']);
    });

    test('session in the future relative to now (now + 1 day) IS dropped', () {
      final now = DateTime(2026, 4, 1, 12);
      final result = deriveMaximalPeriods(
        _input(
          sessions: [
            _s(
              id: 'future',
              memberId: 'a',
              start: now.add(const Duration(days: 1)),
              end: now.add(const Duration(days: 1, hours: 1)),
            ),
          ],
          rangeStart: now.subtract(const Duration(hours: 1)),
          rangeEnd: now,
          now: now,
        ),
      );
      expect(
        result,
        isEmpty,
        reason: 'genuinely future-dated session must be filtered',
      );
    });

    test('open current front bounded at now does not extend past rangeEnd', () {
      // Regression: the provider used to thread `now + 30d`
      // through to derivation as `rangeEnd`. An open current session
      // would extend to `now + 30d`, producing future-dated periods
      // and (post-day-grouping) future midnight slices. With
      // `rangeEnd = now`, the open session extends exactly to `now`.
      final now = DateTime(2026, 4, 1, 12);
      final start = now.subtract(const Duration(hours: 2));

      final result = deriveMaximalPeriods(
        _input(
          sessions: [_s(id: 'open', memberId: 'a', start: start, end: null)],
          rangeStart: now.subtract(const Duration(days: 1)),
          // rangeEnd is `now`, NOT `now + 30d`. This mirrors the
          // production provider's bundle.
          rangeEnd: now,
          now: now,
        ),
      );

      expect(result, hasLength(1));
      expect(result.single.start, start);
      // openEndSub = max(now, rangeEnd) = now → period ends at `now`,
      // not 30 days later.
      expect(result.single.end, now);
      expect(result.single.isOpenEnded, isTrue);
      // Period duration is bounded by (now - start), nothing about
      // 30 future days.
      expect(result.single.duration, now.difference(start));
    });

    test('closed-short → open-short same-member handoff: A is active, '
        'NOT a brief visitor of A\'s own period', () {
      // Regression: a closed short period for member A
      // immediately before an open short period for the same member A
      // used to flush A as a brief visitor into A's own active
      // period (because the closed short went into pendingBrief and
      // the open short kept A as activeMembers). With the dedup, a
      // brief whose memberId is already in the target period's
      // activeMembers is dropped.
      final now = DateTime(2026, 4, 1, 12);
      // Closed short for A (under 2 minute threshold).
      final t0 = now.subtract(const Duration(seconds: 90));
      final t1 = now.subtract(const Duration(seconds: 60));
      // Open short for A starts at t1 and is currently active (under
      // threshold but open — must not collapse).
      final result = deriveMaximalPeriods(
        _input(
          sessions: [
            _s(id: 'closed-a', memberId: 'a', start: t0, end: t1),
            _s(id: 'open-a', memberId: 'a', start: t1, end: null),
          ],
          rangeStart: now.subtract(const Duration(hours: 1)),
          rangeEnd: now,
          now: now,
        ),
      );

      // Whatever the period structure, A must be in activeMembers of
      // every emitted period (it's their handoff to themselves) and
      // NEVER appear as a brief visitor.
      expect(result, isNotEmpty);
      for (final p in result) {
        expect(
          p.briefVisitors.map((v) => v.memberId),
          isNot(contains('a')),
          reason:
              'A is the active member of this period — must not also be '
              'rendered as their own brief visitor',
        );
      }
      // The trailing/open period must list A as active and be live.
      final open = result.lastWhere((p) => p.isOpenEnded);
      expect(open.activeMembers, contains('a'));
    });

    test('input permutation invariance', () {
      // Property: shuffling the input shouldn't change the output stream.
      final t0 = DateTime(2026, 4, 1, 10);
      final t1 = DateTime(2026, 4, 1, 11);
      final t2 = DateTime(2026, 4, 1, 12);
      final t3 = DateTime(2026, 4, 1, 13);
      final sessions = [
        _s(id: 'a', memberId: 'a', start: t0, end: t3),
        _s(id: 'b', memberId: 'b', start: t1, end: t2),
        _s(id: 'c', memberId: 'c', start: t1, end: t3),
      ];
      final r1 = deriveMaximalPeriods(_input(sessions: sessions));
      final r2 = deriveMaximalPeriods(
        _input(sessions: sessions.reversed.toList()),
      );
      expect(r1.length, r2.length);
      for (var i = 0; i < r1.length; i++) {
        expect(r1[i].start, r2[i].start);
        expect(r1[i].end, r2[i].end);
        expect(r1[i].activeMembers.toSet(), r2[i].activeMembers.toSet());
      }
    });
  });

  group('same-member handoffs', () {
    DateTime at(int hour) => DateTime(2026, 4, 1, hour);

    test('a handoff during an unchanged co-front stays one period', () {
      final result = deriveMaximalPeriods(
        _input(
          sessions: [
            _s(id: 'a1', memberId: 'a', start: at(8), end: at(9)),
            _s(id: 'b1', memberId: 'b', start: at(8), end: at(12)),
            _s(id: 'a2', memberId: 'a', start: at(9), end: at(12)),
          ],
        ),
      );

      expect(result, hasLength(1));
      expect(result.single.start, at(8));
      expect(result.single.end, at(12));
      expect(result.single.activeMembers, unorderedEquals(['a', 'b']));
      expect(result.single.sessionIds, unorderedEquals(['a1', 'b1', 'a2']));
    });

    test('a merged period keeps an always-present member who left early', () {
      final result = deriveMaximalPeriods(
        _input(
          sessions: [
            _s(id: 'b1', memberId: 'b', start: at(8), end: at(9)),
            _s(id: 'h1', memberId: 'host', start: at(8), end: at(9)),
            _s(id: 'b2', memberId: 'b', start: at(9), end: at(12)),
          ],
          members: {'host': _m('host', isAlwaysFronting: true)},
        ),
      );

      expect(result, hasLength(1));
      expect(result.single.alwaysPresentMembers, ['host']);
    });
  });
}
