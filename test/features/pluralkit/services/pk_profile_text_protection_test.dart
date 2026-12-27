/// Text people write in Prism must survive a PluralKit import and the routine
/// syncs that follow it, while untouched fields keep following PluralKit.
library;

import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:prism_plurality/core/database/app_database.dart';
import 'package:prism_plurality/data/repositories/drift_fronting_session_repository.dart';
import 'package:prism_plurality/data/repositories/drift_member_repository.dart';
import 'package:prism_plurality/features/pluralkit/models/pk_sync_config.dart';
import 'package:prism_plurality/features/pluralkit/services/pk_request_queue.dart';
import 'package:prism_plurality/features/pluralkit/services/pk_sync_event_bus.dart';
import 'package:prism_plurality/features/pluralkit/services/pluralkit_client.dart';
import 'package:prism_plurality/features/pluralkit/services/pluralkit_sync_service.dart';

http.Response _json(Object body) => http.Response(
  jsonEncode(body),
  200,
  headers: {'content-type': 'application/json'},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late DriftMemberRepository members;
  late PluralKitSyncService service;
  late Map<String, dynamic> pk;
  late List<Map<String, dynamic>> patches;
  late List<Map<String, dynamic>> posts;

  Future<void> connect(PkSyncDirection direction) async {
    await db.pluralKitSyncDao.upsertSyncState(
      PluralKitSyncStateCompanion(
        id: const Value('pk_config'),
        systemId: const Value('sys1'),
        isConnected: const Value(true),
        directionConfirmed: const Value(true),
        mappingAcknowledged: const Value(true),
        lastSyncDate: Value(DateTime(2026)),
        linkedAt: Value(DateTime(2026)),
        fieldSyncConfig: Value(
          serializeFieldSyncConfigWithGlobalDirection(
            (await db.pluralKitSyncDao.getSyncState()).fieldSyncConfig,
            direction,
          ),
        ),
      ),
    );
    await service.loadState();
  }

  Future<void> sync(PkSyncDirection direction) async {
    await connect(direction);
    await service.syncRecentData(direction: direction);
    expect(service.state.syncError, isNull);
  }

  Future<Member> row() async => (await db.membersDao.getAllMembers()).single;

  Future<void> seedLocal({
    String? bio,
    String? pronouns,
    String? birthday,
    String? color,
  }) => db.membersDao.insertMember(
    MembersCompanion.insert(
      id: 'local-alice',
      name: 'Alice',
      createdAt: DateTime(2026),
      pluralkitId: const Value('aaaaa'),
      pluralkitUuid: const Value('u-alice'),
      bio: Value(bio),
      pronouns: Value(pronouns),
      birthday: Value(birthday),
      customColorHex: Value(color),
      customColorEnabled: Value(color != null),
    ),
  );

  Future<void> editLocal({String? bio, String? name}) async {
    final member = (await members.getMemberById('local-alice'))!;
    await members.updateMember(
      member.copyWith(bio: bio ?? member.bio, name: name ?? member.name),
    );
  }

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    members = DriftMemberRepository(db.membersDao, null);
    patches = [];
    posts = [];
    pk = {'id': 'aaaaa', 'uuid': 'u-alice', 'name': 'Alice'};
    service = PluralKitSyncService(
      memberRepository: members,
      frontingSessionRepository: DriftFrontingSessionRepository(
        db.frontingSessionsDao,
        null,
      ),
      syncDao: db.pluralKitSyncDao,
      bus: PkSyncEventBus(),
      tokenOverride: 't',
      clientFactory: (_) => PluralKitClient(
        token: 't',
        queue: PkRequestQueue(minInterval: Duration.zero, maxRetries: 1),
        httpClient: MockClient((req) async {
          final path = req.url.path;
          if (req.method == 'PATCH' && path.contains('/members/')) {
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            patches.add(body);
            pk = {...pk, ...body};
            return _json(pk);
          }
          if (req.method == 'POST' && path.endsWith('/members')) {
            posts.add(jsonDecode(req.body) as Map<String, dynamic>);
            return _json({'id': 'bbbbb', 'uuid': 'u-new', ...posts.last});
          }
          if (path.endsWith('/systems/@me')) {
            return _json({'id': 'sys1', 'name': 'Test'});
          }
          if (path.endsWith('/systems/@me/members')) return _json([pk]);
          if (path.endsWith('/members/aaaaa')) return _json(pk);
          if (path.endsWith('/systems/@me/fronters')) {
            return http.Response('', 204);
          }
          return _json(const <Object>[]);
        }),
      ),
    );
  });
  tearDown(() => db.close());

  test('import keeps text written in Prism when PluralKit differs', () async {
    await seedLocal(
      bio: 'My Prism bio',
      pronouns: 'fae/faer',
      birthday: '1999-01-01',
      color: '112233',
    );
    pk = {
      ...pk,
      'description': 'PK bio',
      'pronouns': 'she/her',
      'birthday': '2001-02-03',
      'color': 'ff00aa',
      'display_name': 'Alice!',
    };

    await service.importMembersOnly();

    final m = await row();
    expect(m.bio, 'My Prism bio');
    expect(m.pronouns, 'fae/faer');
    expect(m.birthday, '1999-01-01');
    expect(m.customColorHex, '112233');
    expect(m.pluralkitDisplayName, 'Alice!');
  });

  test('import keeps text written in Prism when PluralKit is blank', () async {
    await seedLocal(bio: 'My Prism bio', pronouns: 'fae/faer');
    await service.importMembersOnly();
    expect((await row()).bio, 'My Prism bio');
    expect((await row()).pronouns, 'fae/faer');
  });

  test('import fills in fields that are blank in Prism', () async {
    await seedLocal(bio: ' ', pronouns: null);
    pk = {...pk, 'description': 'PK bio', 'pronouns': 'she/her'};
    await service.importMembersOnly();
    expect((await row()).bio, 'PK bio');
    expect((await row()).pronouns, 'she/her');
  });

  test('pull-only syncs after an import keep the Prism text', () async {
    await seedLocal(bio: 'My Prism bio');
    pk = {...pk, 'description': 'PK bio'};
    await service.importMembersOnly();
    await sync(PkSyncDirection.pullOnly);
    pk = {...pk, 'description': 'PK bio, edited'};
    await sync(PkSyncDirection.pullOnly);
    expect((await row()).bio, 'My Prism bio');
  });

  test('pull-only sync keeps a bio edited in Prism after import', () async {
    pk = {...pk, 'description': 'PK bio'};
    await seedLocal();
    await service.importMembersOnly();
    await editLocal(bio: 'Rewritten in Prism');
    await sync(PkSyncDirection.pullOnly);
    expect((await row()).bio, 'Rewritten in Prism');
  });

  test('untouched fields keep following PluralKit, including clears', () async {
    pk = {...pk, 'description': 'PK bio', 'pronouns': 'she/her'};
    await seedLocal();
    await service.importMembersOnly();

    pk = {...pk, 'description': 'PK bio v2'};
    await sync(PkSyncDirection.pullOnly);
    expect((await row()).bio, 'PK bio v2');

    pk = {...pk, 'description': null};
    await sync(PkSyncDirection.pullOnly);
    expect((await row()).bio, isNull);
    expect((await row()).pronouns, 'she/her');
  });

  test('two-way sync never publishes a bio kept by an import', () async {
    await seedLocal(bio: 'Private Prism bio');
    pk = {...pk, 'description': 'Public PK bio'};
    await service.importMembersOnly();
    await sync(PkSyncDirection.bidirectional);

    // An unrelated edit uses the automatic single-member push.
    await editLocal(name: 'Alicia');
    await service.pushMemberUpdate(
      (await members.getMemberById('local-alice'))!,
    );

    expect(patches, isNotEmpty);
    expect(patches.any((p) => p.containsKey('description')), isFalse);
    expect(pk['description'], 'Public PK bio');
    expect((await row()).bio, 'Private Prism bio');
  });

  test('two-way sync still pushes Prism edits and pulls PK edits', () async {
    pk = {...pk, 'description': 'Shared bio'};
    await seedLocal();
    await service.importMembersOnly();

    await editLocal(bio: 'Edited in Prism');
    await sync(PkSyncDirection.bidirectional);
    expect(pk['description'], 'Edited in Prism');

    pk = {...pk, 'description': 'Edited on PK'};
    await sync(PkSyncDirection.bidirectional);
    expect(pk['description'], 'Edited on PK');
    expect((await row()).bio, 'Edited on PK');
  });

  test(
    'undoing an auto-pushed edit is not reverted by the next sync',
    () async {
      pk = {...pk, 'description': 'A'};
      await seedLocal();
      await service.importMembersOnly();
      await connect(PkSyncDirection.bidirectional);
      await editLocal(bio: 'B');
      await service.pushMemberUpdate(
        (await members.getMemberById('local-alice'))!,
      );
      expect(pk['description'], 'B');

      // The undo never reaches PK by auto-push (e.g. offline).
      await editLocal(bio: 'A');
      await sync(PkSyncDirection.bidirectional);
      expect((await row()).bio, 'A');
      expect(pk['description'], 'A');
    },
  );

  test(
    'text too long for PluralKit is never replaced by its old text',
    () async {
      for (final autoPush in [false, true]) {
        pk = {...pk, 'description': 'Short', 'pronouns': 'she/her'};
        if (!autoPush) await seedLocal();
        if (autoPush) await editLocal(bio: 'Short');
        await service.importMembersOnly();
        final long = 'x' * 1500;
        await editLocal(bio: long);
        if (autoPush) {
          await connect(PkSyncDirection.bidirectional);
          await editLocal(name: 'Alicia');
          await service.pushMemberUpdate(
            (await members.getMemberById('local-alice'))!,
          );
        }
        await connect(PkSyncDirection.bidirectional);
        for (var i = 0; i < 2; i++) {
          await service.syncRecentData(
            direction: PkSyncDirection.bidirectional,
          );
        }
        expect((await row()).bio, long, reason: 'autoPush=$autoPush');
        expect(pk['description'], 'Short');
      }
    },
  );

  test('a failed local write does not count as agreement', () async {
    pk = {...pk, 'description': 'Old'};
    await seedLocal();
    await service.importMembersOnly();

    pk = {...pk, 'description': 'New on PK'};
    await db.customStatement(
      'CREATE TRIGGER block BEFORE UPDATE ON members '
      "BEGIN SELECT RAISE(ABORT, 'disk full'); END",
    );
    await connect(PkSyncDirection.bidirectional);
    await service.syncRecentData(direction: PkSyncDirection.bidirectional);
    await service.importMembersOnly();
    expect((await row()).bio, 'Old');

    await db.customStatement('DROP TRIGGER block');
    await sync(PkSyncDirection.bidirectional);
    expect(pk['description'], 'New on PK');
    expect((await row()).bio, 'New on PK');
  });

  test('a colour cleared on PluralKit is not pushed back', () async {
    pk = {...pk, 'color': 'ff00aa'};
    await seedLocal();
    await service.importMembersOnly();
    pk = {...pk, 'color': null};
    await sync(PkSyncDirection.bidirectional);
    await sync(PkSyncDirection.bidirectional);
    expect(pk['color'], isNull);
  });

  test('an unrelated edit does not undo a change made on PluralKit', () async {
    pk = {...pk, 'description': 'Shared bio'};
    await seedLocal();
    await service.importMembersOnly();
    await connect(PkSyncDirection.bidirectional);
    pk = {...pk, 'description': 'Edited on PK'};
    await editLocal(name: 'Alicia');
    await service.pushMemberUpdate(
      (await members.getMemberById('local-alice'))!,
    );
    expect(pk['name'], 'Alicia');
    expect(pk['description'], 'Edited on PK');
  });

  test('a two-way sync does not duplicate a member it just matched', () async {
    await db.membersDao.insertMember(
      MembersCompanion.insert(
        id: 'local-alice',
        name: 'Alice',
        createdAt: DateTime(2026),
      ),
    );
    await sync(PkSyncDirection.bidirectional);
    expect((await row()).pluralkitUuid, 'u-alice');
    expect(posts, isEmpty);
  });

  test('push-only still sends the Prism text', () async {
    await seedLocal(bio: 'Prism bio');
    pk = {...pk, 'description': 'PK bio'};
    await service.importMembersOnly();
    await sync(PkSyncDirection.pushOnly);
    expect(pk['description'], 'Prism bio');
  });

  Future<void> clearLocal({bool text = true, bool color = false}) async {
    final member = (await members.getMemberById('local-alice'))!;
    await members.updateMember(
      member.copyWith(
        bio: text ? null : member.bio,
        pronouns: text ? null : member.pronouns,
        birthday: text ? null : member.birthday,
        customColorEnabled: !color && member.customColorEnabled,
      ),
    );
  }

  const agreed = {
    'description': 'Shared bio',
    'pronouns': 'she/her',
    'birthday': '2001-02-03',
    'color': 'ff00aa',
  };
  const emptied = {'description': null, 'pronouns': null, 'birthday': null};

  for (final direction in [
    PkSyncDirection.bidirectional,
    PkSyncDirection.pushOnly,
  ]) {
    test('fields cleared in Prism are cleared on PluralKit '
        '(${direction.name})', () async {
      pk = {...pk, ...agreed};
      await seedLocal();
      await service.importMembersOnly();
      await clearLocal();

      await sync(direction);
      expect(patches, [emptied]);
      expect(pk['color'], 'ff00aa');

      await sync(direction);
      expect(patches, hasLength(1), reason: 'the clear is sent once');
      expect((await row()).bio, isNull);
      expect((await row()).pronouns, isNull);
      expect((await row()).birthday, isNull);
    });
  }

  test('clearing a field reaches PluralKit straight after the edit', () async {
    pk = {...pk, ...agreed};
    await seedLocal();
    await service.importMembersOnly();
    await connect(PkSyncDirection.bidirectional);
    await clearLocal();
    await service.pushMemberUpdate(
      (await members.getMemberById('local-alice'))!,
    );
    expect(patches.single, containsPair('pronouns', null));
    expect(pk['description'], isNull);

    // Filling it in on PluralKit afterwards is a new value, so it comes over.
    pk = {...pk, 'pronouns': 'they/them'};
    await sync(PkSyncDirection.bidirectional);
    expect((await row()).pronouns, 'they/them');
    expect((await row()).bio, isNull);
  });

  test('a clear never erases a value PluralKit changed meanwhile', () async {
    for (final autoPush in [false, true]) {
      pk = {...pk, ...agreed};
      if (!autoPush) await seedLocal();
      await service.importMembersOnly();
      await connect(PkSyncDirection.bidirectional);
      await clearLocal();
      pk = {...pk, 'pronouns': 'they/them'};
      if (autoPush) {
        await service.pushMemberUpdate(
          (await members.getMemberById('local-alice'))!,
        );
        expect(pk['pronouns'], 'they/them');
      }
      await sync(PkSyncDirection.bidirectional);
      await sync(PkSyncDirection.bidirectional);
      expect(pk['pronouns'], 'they/them', reason: 'autoPush=$autoPush');
      expect((await row()).pronouns, 'they/them');
      expect(pk['description'], isNull);
      await clearLocal();
      await sync(PkSyncDirection.bidirectional);
    }
  });

  test('a field Prism never had a value for is filled, not cleared', () async {
    await seedLocal();
    pk = {...pk, ...agreed};
    await sync(PkSyncDirection.bidirectional);
    expect(patches.where((p) => p.containsValue(null)), isEmpty);
    expect((await row()).bio, 'Shared bio');
  });

  test(
    'pull-only sync leaves a cleared field empty until PK changes',
    () async {
      pk = {...pk, ...agreed};
      await seedLocal();
      await service.importMembersOnly();
      await clearLocal();
      await sync(PkSyncDirection.pullOnly);
      expect((await row()).bio, isNull);
      expect(patches, isEmpty);

      pk = {...pk, 'description': 'New on PK'};
      await sync(PkSyncDirection.pullOnly);
      expect((await row()).bio, 'New on PK');
    },
  );

  test('a colour turned off in Prism stays off and stays on PK', () async {
    pk = {...pk, ...agreed};
    await seedLocal();
    await service.importMembersOnly();
    await clearLocal(text: false, color: true);
    await sync(PkSyncDirection.bidirectional);
    await sync(PkSyncDirection.bidirectional);
    expect((await row()).customColorEnabled, isFalse);
    expect(pk['color'], 'ff00aa');
  });
}
