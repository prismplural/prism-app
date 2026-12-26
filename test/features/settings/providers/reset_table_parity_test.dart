import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:prism_plurality/core/database/app_database.dart';

/// Parity between the real Drift schema and the production reset code in
/// `lib/features/settings/providers/reset_data_provider.dart`.
///
/// `reset_data_provider_test.dart` already keeps a hand-written table list and
/// member-reference manifest in step with the schema, and checks behaviour for
/// the entries in those lists. What it cannot see is whether the production
/// file itself mentions a table or column: its lists live in the test. This
/// file scans the production source instead, so a new table or member
/// reference column fails here until the reset code handles it or someone
/// writes down why it does not have to.
///
/// Three kinds of entry, kept apart on purpose:
///  * exemptions  — a deliberate decision, with the reason;
///  * known gaps  — the reset code does not handle it and nobody has decided
///                  that is fine. Listed so the test passes today and the gap
///                  stays visible. Fix the code, then delete the entry;
///  * everything else must be found in the production source.
const _resetSourcePath =
    'lib/features/settings/providers/reset_data_provider.dart';

// ── Tables ─────────────────────────────────────────────────────────────────

/// Tables cleared by a call rather than a literal `DELETE FROM` in the reset
/// file. `marker` must still appear in the reset source.
const _clearedThroughCall = <String, ({String marker, String reason})>{
  'custom_fields': (
    marker: 'deleteAllFields()',
    reason: 'custom-fields reset goes through the repository so sync ops emit',
  ),
  'sync_quarantine': (
    marker: 'syncQuarantineServiceProvider).clearAll()',
    reason: 'sync disconnect clears quarantine diagnostics via the service',
  ),
  'sync_op_outbox': (
    marker: 'syncOutboxDao.clearAll()',
    reason: 'sync disconnect drops undrained outbox rows via the DAO',
  ),
};

/// Tables no category reset clears, on purpose. They are still removed by
/// "All Data", which deletes the database file (`FullResetService`).
const _keptByCategoryResets = <String, String>{
  'app_preference_values': 'app settings, not user content; no category',
  'system_settings':
      'singleton settings row; member reset only clears its member-keyed JSON',
  'plural_port_unsupported':
      'preserved import archive for lossless re-export; no category',
  'plural_kit_sync_state':
      'PluralKit link state; member reset only clears field_sync_config',
  'member_groups': 'groups outlive a member reset; only their entries go',
  'pk_group_sync_aliases': 'aliases of groups, which a member reset keeps',
  'reminders': 'no reminders category; member reset nulls target_member_id',
  'friends': 'no sharing category in the reset UI',
  'sharing_requests': 'no sharing category in the reset UI',
  'pk_mapping_state':
      'PluralKit mapping decisions; member reset nulls local_member_id',
  'sp_sync_state': 'Simply Plural import bookkeeping; no category',
  'sync_migration_repairs':
      'local repair queue drained at runtime by MigrationSyncRepairService',
};

/// KNOWN GAPS: tables the category resets leave alone although a reset that
/// does run removes the rows they describe. Not decisions; candidates to fix.
const _knownGapTables = <String, String>{
  'sp_id_map':
      'member reset deletes members but keeps Simply Plural id mappings that '
      'point at them (see also the prism_id column gap below)',
  'pk_group_entry_deferred_sync_ops':
      'member reset deletes member_group_entries, and sync disconnect clears '
      'the outbox, but deferred ops for those entries survive both',
  'upload_queue_entries':
      'chat reset deletes media_attachments but queued upload ciphertext for '
      'the same media stays; sync disconnect does not clear it either',
  'missing_media':
      'chat reset deletes media_attachments but pending re-fetch rows for the '
      'same media stay',
};

// ── Member reference columns ───────────────────────────────────────────────

/// A column is treated as a member reference when its name carries one of
/// these tokens and ends like an id (`_id`, `_ids`, `_uuid`, `_ids_json`).
final _memberRefName = RegExp(
  r'^(?:[a-z_]*_)?(?:member|author|creator|participant|fronter|headmate|voter)'
  r'(?:_[a-z_]*)?_?(?:ids?|uuid|ids_json)$',
);

/// Member references whose names do not say so (JSON keyed by member id, or a
/// generic id column). The member-reset path must handle these too. The test
/// also fails if `_resetMembers` updates a column that is neither matched by
/// name nor listed here, so this list follows the code.
const _memberRefsNotDetectableByName = <(String, String), String>{
  ('conversations', 'last_read_timestamps'): 'JSON map keyed by member id',
  ('system_settings', 'chat_badge_preferences'): 'JSON map keyed by member id',
  ('plural_kit_sync_state', 'field_sync_config'): 'JSON map keyed by member id',
  ('sp_id_map', 'prism_id'):
      'Prism id of the imported entity, members included',
};

/// Columns that match the name pattern but do not hold local member ids.
const _notLocalMemberRefs = <(String, String), String>{
  ('pk_mapping_state', 'pk_member_id'): 'PluralKit short id, not a local id',
  ('pk_mapping_state', 'pk_member_uuid'): 'PluralKit uuid, not a local id',
  ('fronting_sessions', 'pk_member_ids_json'):
      'legacy list of PluralKit member ids, not local ids',
};

/// KNOWN GAPS: member references `_resetMembers` leaves pointing at deleted
/// members. Not decisions; candidates to fix.
const _knownGapMemberRefs = <(String, String), String>{
  ('fronting_sessions', 'co_fronter_ids'):
      'legacy JSON list of local member ids; member reset rewrites member_id '
      'but leaves this column',
  ('sp_id_map', 'prism_id'):
      'Simply Plural member mappings keep the deleted member ids',
};

void main() {
  late AppDatabase db;
  late String source;
  late String memberReset;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    source = File(_resetSourcePath).readAsStringSync();
    memberReset = _joinAdjacentLiterals(
      _between(source, '_resetMembers() async {', '_resetFronting() async {'),
    );
  });
  tearDown(() => db.close());

  test('every Drift table is cleared, kept on purpose, or a known gap', () {
    final schema = db.allTables.map((t) => t.actualTableName).toSet();
    final deleted = RegExp(
      r'DELETE FROM (\w+)',
    ).allMatches(_joinAdjacentLiterals(source)).map((m) => m.group(1)!).toSet();

    for (final entry in _clearedThroughCall.entries) {
      expect(
        source.contains(entry.value.marker),
        isTrue,
        reason:
            '${entry.key} is listed as cleared through '
            '"${entry.value.marker}", which is no longer in $_resetSourcePath.',
      );
    }

    final accounted = <String, List<String>>{};
    void claim(String table, String by) =>
        accounted.putIfAbsent(table, () => []).add(by);
    for (final t in deleted.intersection(schema)) {
      claim(t, 'DELETE FROM');
    }
    for (final t in _clearedThroughCall.keys) {
      claim(t, '_clearedThroughCall');
    }
    for (final t in _keptByCategoryResets.keys) {
      claim(t, '_keptByCategoryResets');
    }
    for (final t in _knownGapTables.keys) {
      claim(t, '_knownGapTables');
    }

    expect(
      schema.difference(accounted.keys.toSet()),
      isEmpty,
      reason:
          'Tables in the Drift schema that $_resetSourcePath never deletes '
          'from. Clear them in the right reset category, or add them to '
          '_keptByCategoryResets with the reason they are kept.',
    );
    expect(
      accounted.keys.toSet().difference(schema),
      isEmpty,
      reason: 'Entries for tables that are no longer in the Drift schema.',
    );
    expect(
      {
        for (final e in accounted.entries)
          if (e.value.length > 1 &&
              !(e.value.length == 2 &&
                  e.value.contains('DELETE FROM') &&
                  e.value.contains('_clearedThroughCall')))
            e.key: e.value,
      },
      isEmpty,
      reason:
          'A table is both cleared by the reset code and listed as kept or as '
          'a known gap. Remove the stale list entry.',
    );
  });

  test('"All Data" still removes every table by deleting the database', () {
    // Everything in _keptByCategoryResets relies on this.
    expect(source, contains('.wipeLocalData(openDatabase: db'));
    final service = File(
      'lib/core/reset/full_reset_service.dart',
    ).readAsStringSync();
    expect(service, contains('_isDatabaseFilePath(path)'));
  });

  test('every member reference column is handled by the member reset', () {
    final deletedTables = RegExp(
      r'DELETE FROM (\w+)',
    ).allMatches(memberReset).map((m) => m.group(1)!).toSet();
    final updated = _updatedColumns(memberReset);

    final references = <(String, String)>{
      for (final table in db.allTables)
        for (final column in table.$columns)
          if (_memberRefName.hasMatch(column.$name))
            (table.actualTableName, column.$name),
      ..._memberRefsNotDetectableByName.keys,
    };

    final unhandled = <String>[];
    final staleGaps = <String>[];
    for (final ref in references) {
      final handled = deletedTables.contains(ref.$1) || updated.contains(ref);
      if (_knownGapMemberRefs.containsKey(ref)) {
        if (handled) staleGaps.add('${ref.$1}.${ref.$2}');
        continue;
      }
      if (_notLocalMemberRefs.containsKey(ref)) continue;
      if (!handled) unhandled.add('${ref.$1}.${ref.$2}');
    }

    expect(
      unhandled,
      isEmpty,
      reason:
          'Member reference columns that _resetMembers neither deletes with '
          'their row nor rewrites. Handle them there, or add them to '
          '_notLocalMemberRefs with the reason they are not local member ids.',
    );
    expect(
      staleGaps,
      isEmpty,
      reason: 'Now handled by _resetMembers: remove from _knownGapMemberRefs.',
    );

    final schemaColumns = <(String, String)>{
      for (final table in db.allTables)
        for (final column in table.$columns)
          (table.actualTableName, column.$name),
    };
    expect(
      {
        ..._memberRefsNotDetectableByName.keys,
        ..._notLocalMemberRefs.keys,
        ..._knownGapMemberRefs.keys,
      }.difference(schemaColumns),
      isEmpty,
      reason: 'List entries for columns that are no longer in the schema.',
    );
    expect(
      updated.difference(references),
      isEmpty,
      reason:
          '_resetMembers rewrites a column this test does not know is a '
          'member reference. Add it to _memberRefsNotDetectableByName so the '
          'check keeps covering it.',
    );
  });
}

String _between(String source, String start, String end) {
  final from = source.indexOf(start);
  final to = source.indexOf(end, from + 1);
  if (from < 0 || to < 0) {
    fail('Could not find "$start" … "$end" in $_resetSourcePath.');
  }
  return source.substring(from, to);
}

/// `'UPDATE t SET a = 1, ' "b = 2"` → one run of SQL text.
String _joinAdjacentLiterals(String source) =>
    source.replaceAll(RegExp(r'''["']\s*\n\s*["']'''), '');

/// (table, column) for every `UPDATE table SET column = …` in [body].
Set<(String, String)> _updatedColumns(String body) {
  final result = <(String, String)>{};
  for (final m in RegExp(r'UPDATE (\w+) SET ').allMatches(body)) {
    final rest = body.substring(m.end);
    // The statement is a customStatement(...) argument; no SQL here has `);`.
    final stop = rest.indexOf(');');
    final statement = stop < 0 ? rest : rest.substring(0, stop);
    final setClause = statement.split(RegExp(r'\bWHERE\b')).first;
    for (final c in RegExp(r'\b([a-z_]+)\s*=').allMatches(setClause)) {
      result.add((m.group(1)!, c.group(1)!));
    }
  }
  return result;
}
