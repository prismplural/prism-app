import 'package:prism_lints/src/rules/sync_emission_in_transaction.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

import 'support.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(SyncEmissionInTransactionTest);
    defineReflectiveTests(MutationRunnerWithoutOnCommittedTest);
  });
}

@reflectiveTest
class SyncEmissionInTransactionTest extends MarkedRuleTest {
  // Any import prefixed `ffi` stands in for the prism_sync FFI bindings.
  @override
  String get header => "import 'dart:math' as ffi;\n";

  @override
  void setUp() {
    rule = SyncEmissionInTransaction();
    super.setUp();
  }

  // 57c72007: a data write and its emission in a raw transaction.
  Future<void> test_emissionsInTransaction() async {
    await assertMarked(r'''
class Service with SyncRecordMixin {
  Service(this.db);
  final Database db;
  Future<void> save(String id) async {
    await db.transaction(() async {
      await ⟦syncRecordCreate⟧('t', id, {});
      await ⟦syncRecordUpdate⟧('t', id, {'name': 'x'});
      for (final other in [id]) {
        await ⟦syncRecordDelete⟧('t', other);
      }
    });
    ffi.max(1, 2);
  }
}
''');
  }

  // 57c72007 after the fix.
  Future<void> test_runSyncedWrite_ok() async {
    await assertMarked(r'''
class Service with SyncRecordMixin {
  Future<void> save(String id) async {
    await runSyncedWrite(() async {
      await syncRecordCreate('t', id, {});
    });
    ffi.max(1, 2);
  }
}
''');
  }

  // 0e740d59: the drain was awaited inside the mutation transaction.
  Future<void> test_drainAndFfiInTransaction() async {
    await assertMarked(r'''
Future<void> f(Database db) async {
  await db.transaction(() async {
    await ⟦triggerOutboxDrain⟧(db, null);
    ffi.⟦max⟧(1, 2);
  });
}
''');
  }

  Future<void> test_afterTransaction_ok() async {
    await assertMarked(r'''
Future<void> f(Database db) async {
  await db.transaction(() async {});
  await triggerOutboxDrain(db, null);
  ffi.max(1, 2);
}
''');
  }

  Future<void> test_ffiTypeReferenceInTransaction_ok() async {
    await assertMarked(r'''
Future<void> f(Database db, ffi.Random? handle) async {
  await db.transaction(() async {
    final ffi.Random? random = handle;
    random?.nextInt(3);
  });
}
''');
  }
}

@reflectiveTest
class MutationRunnerWithoutOnCommittedTest extends MarkedRuleTest {
  @override
  void setUp() {
    rule = MutationRunnerWithoutOnCommitted();
    super.setUp();
  }

  // a44949fa: fronting_providers.dart before the fix.
  Future<void> test_missingOnCommitted() async {
    await assertMarked(r'''
MutationRunner f(Database db) => ⟦MutationRunner.forDatabase⟧(db);
''');
  }

  // a44949fa after the fix.
  Future<void> test_withOnCommitted_ok() async {
    await assertMarked(r'''
MutationRunner f(Database db) => MutationRunner.forDatabase(
  db,
  onCommitted: () => triggerOutboxDrain(db, null),
);
''');
  }

  Future<void> test_otherConstructor_ok() async {
    await assertMarked(r'''
MutationRunner f() => MutationRunner();
''');
  }
}
