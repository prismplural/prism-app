import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_plurality/core/constants/fronting_namespaces.dart';
import 'package:prism_plurality/core/database/app_database.dart'
    hide FrontingSession;
import 'package:prism_plurality/core/mutations/mutation_runner.dart';
import 'package:prism_plurality/data/repositories/drift_fronting_session_repository.dart';
import 'package:prism_plurality/data/repositories/drift_member_repository.dart';
import 'package:prism_plurality/domain/models/front_session_comment.dart';
import 'package:prism_plurality/domain/models/fronting_session.dart';
import 'package:prism_plurality/features/fronting/editing/fronting_change_executor.dart';
import 'package:prism_plurality/features/fronting/editing/fronting_session_change.dart';
import '../../../helpers/fake_repositories.dart';

void main() {
  group('FrontingChangeExecutor', () {
    late AppDatabase db;
    late DriftFrontingSessionRepository repository;
    late FrontingChangeExecutor executor;

    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      repository = DriftFrontingSessionRepository(db.frontingSessionsDao, null);
      executor = FrontingChangeExecutor(
        repository: repository,
        mutationRunner: MutationRunner(transactionRunner: db.transaction),
      );
    });

    tearDown(() async {
      await db.close();
    });

    test('constructs without error', () {
      expect(executor, isA<FrontingChangeExecutor>());
    });

    test('execute with empty list succeeds', () async {
      final result = await executor.execute([]);
      expect(result.isSuccess, isTrue);
    });

    test('execute CreateSessionChange creates a session', () async {
      final draft = FrontingSessionDraft(
        memberId: 'member-1',
        start: DateTime(2026, 3, 15, 10),
        end: DateTime(2026, 3, 15, 11),
        notes: 'test note',
        confidenceIndex: 1,
      );

      final result = await executor.execute([CreateSessionChange(draft)]);
      expect(result.isSuccess, isTrue);

      final sessions = await repository.getAllSessions();
      expect(sessions, hasLength(1));
      expect(sessions.first.memberId, equals('member-1'));
      expect(sessions.first.notes, equals('test note'));
    });

    test('execute DeleteSessionChange removes a session', () async {
      // First create a session directly
      final draft = FrontingSessionDraft(
        memberId: 'member-2',
        start: DateTime(2026, 3, 15, 8),
      );
      expect((await executor.execute([CreateSessionChange(draft)])).isSuccess, isTrue);
      final sessions = await repository.getAllSessions();
      expect(sessions, hasLength(1));

      final sessionId = sessions.first.id;
      final result = await executor.execute([DeleteSessionChange(sessionId)]);
      expect(result.isSuccess, isTrue);

      final remaining = await repository.getAllSessions();
      expect(remaining, isEmpty);
    });

    test('split-between delete reparents comments by timestamp', () async {
      final commentsRepo = FakeFrontSessionCommentsRepository();
      final executor = FrontingChangeExecutor(
        repository: repository,
        mutationRunner: MutationRunner(transactionRunner: db.transaction),
        frontSessionCommentsRepository: commentsRepo,
      );
      final previous = FrontingSession(
        id: 'previous',
        startTime: DateTime(2026, 3, 15, 10),
        endTime: DateTime(2026, 3, 15, 12),
        memberId: 'alice',
      );
      final deleted = FrontingSession(
        id: 'deleted',
        startTime: DateTime(2026, 3, 15, 12),
        endTime: DateTime(2026, 3, 15, 14),
        memberId: 'bob',
      );
      final next = FrontingSession(
        id: 'next',
        startTime: DateTime(2026, 3, 15, 14),
        endTime: DateTime(2026, 3, 15, 16),
        memberId: 'carol',
      );
      await repository.createSession(previous);
      await repository.createSession(deleted);
      await repository.createSession(next);
      await commentsRepo.createComment(
        FrontSessionComment(
          id: 'early',
          sessionId: deleted.id,
          body: 'early',
          timestamp: DateTime(2026, 3, 15, 12, 30),
          createdAt: DateTime(2026, 3, 15, 12, 30),
        ),
      );
      await commentsRepo.createComment(
        FrontSessionComment(
          id: 'late',
          sessionId: deleted.id,
          body: 'late',
          timestamp: DateTime(2026, 3, 15, 13, 30),
          createdAt: DateTime(2026, 3, 15, 13, 30),
        ),
      );

      final result = await executor.execute([
        UpdateSessionChange(
          sessionId: previous.id,
          patch: FrontingSessionPatch(end: DateTime(2026, 3, 15, 13)),
        ),
        UpdateSessionChange(
          sessionId: next.id,
          patch: FrontingSessionPatch(start: DateTime(2026, 3, 15, 13)),
        ),
        DeleteSessionChange(deleted.id),
      ]);

      expect(result.isSuccess, isTrue);
      expect(
        commentsRepo.comments
            .firstWhere((comment) => comment.id == 'early')
            .sessionId,
        previous.id,
      );
      expect(
        commentsRepo.comments
            .firstWhere((comment) => comment.id == 'late')
            .sessionId,
        next.id,
      );
    });

    test('execute UpdateSessionChange updates a session', () async {
      final draft = FrontingSessionDraft(
        memberId: 'member-3',
        start: DateTime(2026, 3, 15, 9),
        notes: 'original note',
      );
      expect((await executor.execute([CreateSessionChange(draft)])).isSuccess, isTrue);
      final sessions = await repository.getAllSessions();
      final sessionId = sessions.first.id;

      const patch = FrontingSessionPatch(notes: 'updated note');
      final result = await executor.execute([
        UpdateSessionChange(sessionId: sessionId, patch: patch),
      ]);
      expect(result.isSuccess, isTrue);

      final updated = await repository.getSessionById(sessionId);
      expect(updated?.notes, equals('updated note'));
    });

    test('UpdateSessionChange with clearEnd sets endTime to null', () async {
      final draft = FrontingSessionDraft(
        memberId: 'member-4',
        start: DateTime(2026, 3, 15, 9),
        end: DateTime(2026, 3, 15, 10),
      );
      expect((await executor.execute([CreateSessionChange(draft)])).isSuccess, isTrue);
      final sessions = await repository.getAllSessions();
      final sessionId = sessions.first.id;

      const patch = FrontingSessionPatch(clearEnd: true);
      expect((await executor.execute([
        UpdateSessionChange(sessionId: sessionId, patch: patch),
      ])).isSuccess, isTrue);

      final updated = await repository.getSessionById(sessionId);
      expect(updated?.endTime, isNull);
      expect(updated?.isActive, isTrue);
    });

    test('UpdateSessionChange on missing session returns failure', () async {
      const patch = FrontingSessionPatch(notes: 'irrelevant');
      final result = await executor.execute([
        const UpdateSessionChange(sessionId: 'nonexistent-id', patch: patch),
      ]);
      expect(result.isFailure, isTrue);
    });

    test(
      'multiple changes in one execute call are applied atomically',
      () async {
        final draft1 = FrontingSessionDraft(
          memberId: 'member-5',
          start: DateTime(2026, 3, 15, 6),
        );
        final draft2 = FrontingSessionDraft(
          memberId: 'member-6',
          start: DateTime(2026, 3, 15, 7),
        );

        final result = await executor.execute([
          CreateSessionChange(draft1),
          CreateSessionChange(draft2),
        ]);
        expect(result.isSuccess, isTrue);

        final sessions = await repository.getAllSessions();
        expect(sessions, hasLength(2));
      },
    );
  });

  // ════════════════════════════════════════════════════════════════════════════
  // Unknown sentinel ensure-on-write integration
  //
  // These tests exercise the production write path end-to-end against a real
  // in-memory Drift DB.  The change-builder tests in
  // fronting_edit_resolution_service_test.dart only assert that the change
  // descriptors carry [unknownSentinelMemberId]; they do NOT prove the
  // executor actually creates the sentinel member row before applying the
  // session writes.  This group pins that contract — if a future refactor
  // breaks _ensureSentinelIfNeeded, these tests fail before users hit a
  // dangling-FK scenario.
  // ════════════════════════════════════════════════════════════════════════════
  group('FrontingChangeExecutor — Unknown sentinel ensure', () {
    late AppDatabase db;
    late DriftFrontingSessionRepository sessionRepo;
    late DriftMemberRepository memberRepo;
    late FrontingChangeExecutor executor;

    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      sessionRepo = DriftFrontingSessionRepository(
        db.frontingSessionsDao,
        null,
      );
      // Sync handle is null so syncRecord* calls are no-ops.
      memberRepo = DriftMemberRepository(db.membersDao, null);
      executor = FrontingChangeExecutor(
        repository: sessionRepo,
        mutationRunner: MutationRunner(transactionRunner: db.transaction),
        memberRepository: memberRepo,
      );
    });

    tearDown(() async {
      await db.close();
    });

    test('CreateSessionChange referencing the sentinel id auto-creates the '
        'sentinel member and the session in the same transaction', () async {
      // Pre-condition: no Unknown sentinel member exists yet.
      expect(await memberRepo.getMemberById(unknownSentinelMemberId), isNull);

      final draft = FrontingSessionDraft(
        memberId: unknownSentinelMemberId,
        start: DateTime(2026, 4, 27, 10),
        end: DateTime(2026, 4, 27, 11),
      );

      final result = await executor.execute([CreateSessionChange(draft)]);
      expect(result.isSuccess, isTrue);

      // Sentinel member is now present.
      final sentinel = await memberRepo.getMemberById(unknownSentinelMemberId);
      expect(sentinel, isNotNull);
      expect(sentinel!.id, unknownSentinelMemberId);

      // Session row is present and references the sentinel.
      final sessions = await sessionRepo.getAllSessions();
      expect(sessions, hasLength(1));
      expect(sessions.first.memberId, unknownSentinelMemberId);
    });

    test('UpdateSessionChange with patch.memberId = sentinel auto-creates the '
        'sentinel member', () async {
      // Seed a session whose member is some other id.
      final seed = FrontingSessionDraft(
        memberId: 'alice',
        start: DateTime(2026, 4, 27, 9),
        end: DateTime(2026, 4, 27, 10),
      );
      final seedResult = await executor.execute([CreateSessionChange(seed)]);
      expect(seedResult.isSuccess, isTrue);
      final sessionId = (await sessionRepo.getAllSessions()).first.id;

      // Pre-condition: sentinel still doesn't exist.
      expect(await memberRepo.getMemberById(unknownSentinelMemberId), isNull);

      // Convert to Unknown via the sentinel id.
      final patch = FrontingSessionPatch(memberId: unknownSentinelMemberId);
      final result = await executor.execute([
        UpdateSessionChange(sessionId: sessionId, patch: patch),
      ]);
      expect(result.isSuccess, isTrue);

      // Sentinel member exists now.
      expect(
        await memberRepo.getMemberById(unknownSentinelMemberId),
        isNotNull,
      );

      // Session now points at the sentinel.
      final updated = await sessionRepo.getSessionById(sessionId);
      expect(updated, isNotNull);
      expect(updated!.memberId, unknownSentinelMemberId);
    });

    test('sentinel ensure is idempotent: a second sentinel-referencing change '
        'does not duplicate the member', () async {
      // First create — sentinel must be created.
      expect((await executor.execute([
        CreateSessionChange(
          FrontingSessionDraft(
            memberId: unknownSentinelMemberId,
            start: DateTime(2026, 4, 27, 10),
            end: DateTime(2026, 4, 27, 11),
          ),
        ),
      ])).isSuccess, isTrue);
      // Second create — sentinel must still resolve to the same row.
      expect((await executor.execute([
        CreateSessionChange(
          FrontingSessionDraft(
            memberId: unknownSentinelMemberId,
            start: DateTime(2026, 4, 27, 12),
            end: DateTime(2026, 4, 27, 13),
          ),
        ),
      ])).isSuccess, isTrue);

      // Two sessions, one sentinel row.
      final sessions = await sessionRepo.getAllSessions();
      expect(sessions, hasLength(2));
      for (final s in sessions) {
        expect(s.memberId, unknownSentinelMemberId);
      }

      final all = await memberRepo.getAllMembers();
      final sentinels = all
          .where((m) => m.id == unknownSentinelMemberId)
          .toList();
      expect(sentinels, hasLength(1));
    });

    test('no sentinel-referencing change → ensure helper is a no-op '
        '(sentinel is NOT created)', () async {
      final draft = FrontingSessionDraft(
        memberId: 'alice',
        start: DateTime(2026, 4, 27, 10),
        end: DateTime(2026, 4, 27, 11),
      );
      final result = await executor.execute([CreateSessionChange(draft)]);
      expect(result.isSuccess, isTrue);

      // Sentinel must remain absent — we never referenced it.
      expect(await memberRepo.getMemberById(unknownSentinelMemberId), isNull);
    });
  });

  group('FrontingChangeExecutor – splitFromSessionId lineage', () {
    late AppDatabase db;
    late DriftFrontingSessionRepository sessionRepo;
    late FakeFrontSessionCommentsRepository commentsRepo;
    late FrontingChangeExecutor executor;

    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      sessionRepo = DriftFrontingSessionRepository(db.frontingSessionsDao, null);
      commentsRepo = FakeFrontSessionCommentsRepository();
      executor = FrontingChangeExecutor(
        repository: sessionRepo,
        mutationRunner: MutationRunner(transactionRunner: db.transaction),
        frontSessionCommentsRepository: commentsRepo,
      );
    });

    tearDown(() async {
      await db.close();
    });

    test('reparents comments timestamped inside the new range from '
        'splitFromSessionId',
        () async {
      // Original session [10:00, 16:00]. Delete the period [12:00, 14:00]
      // with leaveGap: the original is trimmed to [10:00, 12:00] and a new
      // session [14:00, 16:00] is created. Comments at 10:30 (pre-slice),
      // 12:30 (inside-slice), and 14:30 (post-slice) live on the original.
      // After the split, the 14:30 comment must move to the new right-half
      // — leaving it on the trimmed original would hide it from the
      // post-period section view.
      final original = FrontingSession(
        id: 'original-id',
        startTime: DateTime(2026, 4, 1, 10),
        endTime: DateTime(2026, 4, 1, 16),
        memberId: 'alice',
      );
      await sessionRepo.createSession(original);

      for (final entry in [
        ('pre', DateTime(2026, 4, 1, 10, 30)),
        ('inside', DateTime(2026, 4, 1, 12, 30)),
        ('post', DateTime(2026, 4, 1, 14, 30)),
      ]) {
        await commentsRepo.createComment(
          FrontSessionComment(
            id: entry.$1,
            sessionId: original.id,
            body: entry.$1,
            timestamp: entry.$2,
            createdAt: entry.$2,
          ),
        );
      }

      // Simulate the period-delete split: trim original end to 12:00,
      // create right-half [14:00, 16:00] tagged as splitFrom the original.
      final result = await executor.execute([
        UpdateSessionChange(
          sessionId: original.id,
          patch: FrontingSessionPatch(end: DateTime(2026, 4, 1, 12)),
        ),
        CreateSessionChange(
          FrontingSessionDraft(
            memberId: 'alice',
            start: DateTime(2026, 4, 1, 14),
            end: DateTime(2026, 4, 1, 16),
            splitFromSessionId: original.id,
          ),
        ),
      ]);
      expect(result.isSuccess, isTrue);

      // Find the new right-half session by start time.
      final sessions = await sessionRepo.getAllSessions();
      final rightHalf = sessions.firstWhere(
        (s) => s.startTime == DateTime(2026, 4, 1, 14),
      );

      // 'inside' was stuck on the trimmed original — timestamp outside
      // its new range. Expect it deleted, not left orphaned.
      final commentsBySession = <String, List<String>>{};
      for (final c in commentsRepo.comments) {
        commentsBySession.putIfAbsent(c.sessionId, () => []).add(c.id);
      }
      expect(commentsBySession[original.id], ['pre']);
      expect(commentsBySession[rightHalf.id], ['post']);
      expect(commentsRepo.comments.map((c) => c.id), isNot(contains('inside')));
    });

    test('dropOrphanedComments on a one-sided trim deletes comments '
        'whose timestamps fall outside the new range', () async {
      // Straddle-start-only shape: session [10:00, 16:00] trimmed to end
      // at 14:00 (the period delete cleared [14:00, 16:00]). A comment
      // at 15:00 was inside the original range, now outside — must be
      // deleted, not orphaned on the shortened session.
      final original = FrontingSession(
        id: 'straddler',
        startTime: DateTime(2026, 4, 1, 10),
        endTime: DateTime(2026, 4, 1, 16),
        memberId: 'alice',
      );
      await sessionRepo.createSession(original);
      await commentsRepo.createComment(
        FrontSessionComment(
          id: 'kept',
          sessionId: original.id,
          body: 'kept',
          timestamp: DateTime(2026, 4, 1, 11),
          createdAt: DateTime(2026, 4, 1, 11),
        ),
      );
      await commentsRepo.createComment(
        FrontSessionComment(
          id: 'orphan',
          sessionId: original.id,
          body: 'orphan',
          timestamp: DateTime(2026, 4, 1, 15),
          createdAt: DateTime(2026, 4, 1, 15),
        ),
      );

      final result = await executor.execute([
        UpdateSessionChange(
          sessionId: original.id,
          patch: FrontingSessionPatch(
            end: DateTime(2026, 4, 1, 14),
            dropOrphanedComments: true,
          ),
        ),
      ]);
      expect(result.isSuccess, isTrue);

      expect(commentsRepo.comments.map((c) => c.id), ['kept']);
    });

    test('dropOrphanedComments=false (default) leaves orphans alone — '
        'preserves existing executor semantics', () async {
      final original = FrontingSession(
        id: 's',
        startTime: DateTime(2026, 4, 1, 10),
        endTime: DateTime(2026, 4, 1, 16),
        memberId: 'alice',
      );
      await sessionRepo.createSession(original);
      await commentsRepo.createComment(
        FrontSessionComment(
          id: 'late',
          sessionId: original.id,
          body: 'late',
          timestamp: DateTime(2026, 4, 1, 15),
          createdAt: DateTime(2026, 4, 1, 15),
        ),
      );

      // Plain trim with no flag — orphan is not auto-deleted.
      final result = await executor.execute([
        UpdateSessionChange(
          sessionId: original.id,
          patch: FrontingSessionPatch(end: DateTime(2026, 4, 1, 14)),
        ),
      ]);
      expect(result.isSuccess, isTrue);
      expect(commentsRepo.comments.map((c) => c.id), ['late']);
    });

    test('reparentOrphansToSessionId moves orphans to the target session', () async {
      // Simulates convertToUnknown on a straddle-start: Alice
      // [10:00, 16:00] gets trimmed to [10:00, 14:00] and her after-slice
      // comment moves to the Unknown session that was created up front.
      final unknown = FrontingSession(
        id: 'unknown-target',
        startTime: DateTime(2026, 4, 1, 14),
        endTime: DateTime(2026, 4, 1, 16),
        memberId: 'unknown-member',
      );
      final alice = FrontingSession(
        id: 'alice-s',
        startTime: DateTime(2026, 4, 1, 10),
        endTime: DateTime(2026, 4, 1, 16),
        memberId: 'alice',
      );
      await sessionRepo.createSession(unknown);
      await sessionRepo.createSession(alice);
      await commentsRepo.createComment(
        FrontSessionComment(
          id: 'orphan',
          sessionId: alice.id,
          body: 'orphan',
          timestamp: DateTime(2026, 4, 1, 15),
          createdAt: DateTime(2026, 4, 1, 15),
        ),
      );

      final result = await executor.execute([
        UpdateSessionChange(
          sessionId: alice.id,
          patch: FrontingSessionPatch(
            end: DateTime(2026, 4, 1, 14),
            reparentOrphansToSessionId: unknown.id,
          ),
        ),
      ]);
      expect(result.isSuccess, isTrue);

      final orphan =
          commentsRepo.comments.firstWhere((c) => c.id == 'orphan');
      expect(orphan.sessionId, unknown.id);
    });

    test('sliceReparentToSessionId routes split-slice comments to the '
        'target instead of deleting them', () async {
      // Simulates convertToUnknown on a both-straddler: Alice
      // [10:00, 16:00] is split into [10:00, 12:00] + [14:00, 16:00],
      // the slice [12:00, 14:00] becomes Unknown. A 13:00 comment must
      // move to the Unknown session, not be deleted.
      final unknown = FrontingSession(
        id: 'unknown-target',
        startTime: DateTime(2026, 4, 1, 12),
        endTime: DateTime(2026, 4, 1, 14),
        memberId: 'unknown-member',
      );
      final alice = FrontingSession(
        id: 'alice-s',
        startTime: DateTime(2026, 4, 1, 10),
        endTime: DateTime(2026, 4, 1, 16),
        memberId: 'alice',
      );
      await sessionRepo.createSession(unknown);
      await sessionRepo.createSession(alice);
      await commentsRepo.createComment(
        FrontSessionComment(
          id: 'slice',
          sessionId: alice.id,
          body: 'slice',
          timestamp: DateTime(2026, 4, 1, 13),
          createdAt: DateTime(2026, 4, 1, 13),
        ),
      );
      await commentsRepo.createComment(
        FrontSessionComment(
          id: 'after',
          sessionId: alice.id,
          body: 'after',
          timestamp: DateTime(2026, 4, 1, 15),
          createdAt: DateTime(2026, 4, 1, 15),
        ),
      );

      final result = await executor.execute([
        UpdateSessionChange(
          sessionId: alice.id,
          patch: FrontingSessionPatch(end: DateTime(2026, 4, 1, 12)),
        ),
        CreateSessionChange(
          FrontingSessionDraft(
            memberId: 'alice',
            start: DateTime(2026, 4, 1, 14),
            end: DateTime(2026, 4, 1, 16),
            splitFromSessionId: alice.id,
            sliceReparentToSessionId: unknown.id,
          ),
        ),
      ]);
      expect(result.isSuccess, isTrue);

      final byId = {for (final c in commentsRepo.comments) c.id: c.sessionId};
      // The 'after' comment lands on the new right-half (split reparent).
      final rightHalf = (await sessionRepo.getAllSessions())
          .firstWhere((s) => s.startTime == DateTime(2026, 4, 1, 14));
      expect(byId['after'], rightHalf.id);
      // The 'slice' comment moves to the Unknown row — not deleted.
      expect(byId['slice'], unknown.id);
    });

    test('presetId on a Create uses the supplied UUID', () async {
      const id = 'preset-uuid';
      expect((await executor.execute([
        CreateSessionChange(
          FrontingSessionDraft(
            memberId: 'alice',
            start: DateTime(2026, 4, 1, 10),
            end: DateTime(2026, 4, 1, 11),
            presetId: id,
          ),
        ),
      ])).isSuccess, isTrue);
      final all = await sessionRepo.getAllSessions();
      expect(all.map((s) => s.id), contains(id));
    });
  });
}
