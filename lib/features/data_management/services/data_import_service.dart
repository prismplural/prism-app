import 'dart:convert';
import 'dart:io';

import 'package:prism_plurality/features/pluralport/services/pluralport_preservation.dart';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:prism_plurality/core/constants/fronting_namespaces.dart';
import 'package:prism_plurality/core/database/app_database.dart'
    show
        AppDatabase,
        AppPreferenceValuesCompanion,
        MediaAttachmentsCompanion,
        MemberBoardPostsCompanion,
        MemberProfilePreferenceValuesCompanion,
        MembersCompanion,
        PluralKitSyncStateCompanion;
import 'package:prism_plurality/core/database/daos/pluralkit_sync_dao.dart';
import 'package:prism_plurality/core/database/sqlite_constraint.dart';
import 'package:prism_plurality/core/sync/prism_sync_providers.dart'
    show triggerOutboxDrain;
import 'package:prism_plurality/core/sync/sync_runtime_state.dart';
import 'package:prism_plurality/data/repositories/drift_fronting_session_repository.dart';
import 'package:prism_plurality/data/repositories/drift_media_attachment_repository.dart';
import 'package:prism_plurality/data/repositories/drift_member_board_posts_repository.dart';
import 'package:prism_plurality/data/repositories/preference_value_decoding.dart';
import 'package:prism_plurality/data/repositories/sync_record_mixin.dart';
import 'package:prism_plurality/domain/models/group_sort_mode.dart';
import 'package:prism_plurality/domain/models/group_sort_state.dart';
import 'package:prism_plurality/domain/models/member_board_post.dart';
import 'package:prism_plurality/domain/models/models.dart';
import 'package:prism_plurality/domain/preferences/preference_definition.dart';
import 'package:prism_plurality/domain/preferences/preference_entity_id.dart';
import 'package:prism_plurality/domain/preferences/preference_registry.dart';
import 'package:prism_plurality/domain/repositories/app_preference_repository.dart';
import 'package:prism_plurality/domain/repositories/chat_message_repository.dart';
import 'package:prism_plurality/domain/repositories/conversation_repository.dart';
import 'package:prism_plurality/domain/repositories/fronting_session_repository.dart';
import 'package:prism_plurality/domain/repositories/habit_repository.dart';
import 'package:prism_plurality/domain/repositories/member_profile_preference_repository.dart';
import 'package:prism_plurality/domain/repositories/member_repository.dart';
import 'package:prism_plurality/domain/repositories/poll_repository.dart';
import 'package:prism_plurality/domain/repositories/system_settings_repository.dart';
import 'package:prism_plurality/domain/repositories/member_groups_repository.dart';
import 'package:prism_plurality/domain/repositories/custom_fields_repository.dart';
import 'package:prism_plurality/domain/repositories/notes_repository.dart';
import 'package:prism_plurality/domain/repositories/front_session_comments_repository.dart';
import 'package:prism_plurality/domain/repositories/conversation_categories_repository.dart';
import 'package:prism_plurality/domain/repositories/reminders_repository.dart';
import 'package:prism_plurality/domain/repositories/friends_repository.dart';
import 'package:prism_plurality/features/data_management/models/export_models.dart';
import 'package:prism_plurality/features/data_management/services/export_crypto.dart';
import 'package:prism_plurality/features/fronting/services/collapse_open_duplicate_sessions.dart';
import 'package:prism_plurality/features/fronting/services/merge_adjacent_same_member_rows.dart';

/// Preview of what an import file contains, without actually importing.
class ImportPreview {
  const ImportPreview({
    this.headmates = 0,
    this.frontSessions = 0,
    this.sleepSessions = 0,
    this.conversations = 0,
    this.messages = 0,
    this.polls = 0,
    this.pollOptions = 0,
    this.systemSettings = 0,
    this.habits = 0,
    this.habitCompletions = 0,
    this.memberGroups = 0,
    this.memberGroupEntries = 0,
    this.customFields = 0,
    this.customFieldValues = 0,
    this.notes = 0,
    this.frontSessionComments = 0,
    this.conversationCategories = 0,
    this.reminders = 0,
    this.friends = 0,
    this.mediaAttachments = 0,
    this.memberBoardPosts = 0,
    this.appPreferences = 0,
    this.memberProfilePreferences = 0,
    this.formatVersion = '',
    this.exportDate = '',
  });

  final int headmates;
  final int frontSessions;
  final int sleepSessions;
  final int conversations;
  final int messages;
  final int polls;
  final int pollOptions;
  final int systemSettings;
  final int habits;
  final int habitCompletions;
  final int memberGroups;
  final int memberGroupEntries;
  final int customFields;
  final int customFieldValues;
  final int notes;
  final int frontSessionComments;
  final int conversationCategories;
  final int reminders;
  final int friends;
  final int mediaAttachments;
  final int memberBoardPosts;
  final int appPreferences;
  final int memberProfilePreferences;
  final String formatVersion;
  final String exportDate;

  int get totalRecords =>
      headmates +
      frontSessions +
      sleepSessions +
      conversations +
      messages +
      polls +
      pollOptions +
      systemSettings +
      habits +
      habitCompletions +
      memberGroups +
      memberGroupEntries +
      customFields +
      customFieldValues +
      notes +
      frontSessionComments +
      conversationCategories +
      reminders +
      friends +
      mediaAttachments +
      memberBoardPosts +
      appPreferences +
      memberProfilePreferences;
}

/// Result of a completed import operation.
class ImportResult {
  ImportResult({
    this.membersCreated = 0,
    this.frontSessionsCreated = 0,
    this.sleepSessionsCreated = 0,
    this.conversationsCreated = 0,
    this.messagesCreated = 0,
    this.pollsCreated = 0,
    this.pollOptionsCreated = 0,
    this.settingsUpdated = false,
    this.habitsCreated = 0,
    this.habitCompletionsCreated = 0,
    this.memberGroupsCreated = 0,
    this.memberGroupEntriesCreated = 0,
    this.customFieldsCreated = 0,
    this.customFieldValuesCreated = 0,
    this.notesCreated = 0,
    this.frontSessionCommentsCreated = 0,
    this.conversationCategoriesCreated = 0,
    this.remindersCreated = 0,
    this.friendsCreated = 0,
    this.mediaAttachmentsCreated = 0,
    this.memberBoardPostsCreated = 0,
    this.appPreferencesCreated = 0,
    this.memberProfilePreferencesCreated = 0,
    this.legacyPkShortIdsSkipped = 0,
    this.legacyCorruptCoFronterRows = const [],
    this.unknownSentinelCreated = false,
    this.legacyClampedCommentsCount = 0,
    this.legacySpIdPreservedCount = 0,
    this.timestampOnlyFrontSessionCommentsDropped = 0,
  });

  final int membersCreated;
  final int frontSessionsCreated;
  final int sleepSessionsCreated;
  final int conversationsCreated;
  final int messagesCreated;
  final int pollsCreated;
  final int pollOptionsCreated;
  final bool settingsUpdated;
  final int habitsCreated;
  final int habitCompletionsCreated;
  final int memberGroupsCreated;
  final int memberGroupEntriesCreated;
  final int customFieldsCreated;
  final int customFieldValuesCreated;
  final int notesCreated;
  final int frontSessionCommentsCreated;
  final int conversationCategoriesCreated;
  final int remindersCreated;
  final int friendsCreated;
  final int mediaAttachmentsCreated;
  final int memberBoardPostsCreated;
  final int appPreferencesCreated;
  final int memberProfilePreferencesCreated;

  // -- PRISM1 rescue-importer diagnostics (Phase 5D, spec §4.7) ---------
  //
  // Number of (PK switch, PK short id) rescue-row fan-outs that couldn't
  // resolve to a local member. Surfaced in the import-result UI so users
  // can spot under-imported PK histories (typically because the matching
  // local member was deleted or never imported).
  final int legacyPkShortIdsSkipped;
  // Legacy native session ids whose `co_fronter_ids` JSON failed to
  // parse. Per §6 edge cases the importer falls back to single-member
  // migration (primary only) and surfaces these for user review.
  final List<String> legacyCorruptCoFronterRows;
  // Whether the rescue importer created the Unknown sentinel member to
  // hold orphan native rows (`member_id IS NULL`, `session_type = 0`).
  // Surfaced so the upgrade flow can remind the user the sentinel is
  // non-deletable and can be renamed.
  final bool unknownSentinelCreated;
  // Retired timestamp-anchor diagnostic kept for compatibility with old
  // callers. Restored imports keep comment timestamps unchanged.
  final int legacyClampedCommentsCount;
  // Number of SP rescue rows whose id we preserved verbatim (legacy v4)
  // because no `sp_id_map` reverse entry existed and no SP entityId was
  // available on the row — tier 3 of the SP id-derivation policy
  // (review finding #43). Surfaced so duplicates produced by a future
  // SP re-import doing tier-1 deterministic derivation can be diagnosed.
  final int legacySpIdPreservedCount;
  // Number of comments from abandoned timestamp-only beta exports that carried
  // targetTime/authorMemberId but no usable sessionId. These cannot be safely
  // restored to the session-attached model.
  final int timestampOnlyFrontSessionCommentsDropped;

  int get totalRecordsCreated =>
      membersCreated +
      frontSessionsCreated +
      sleepSessionsCreated +
      conversationsCreated +
      messagesCreated +
      pollsCreated +
      pollOptionsCreated +
      (settingsUpdated ? 1 : 0) +
      habitsCreated +
      habitCompletionsCreated +
      memberGroupsCreated +
      memberGroupEntriesCreated +
      customFieldsCreated +
      customFieldValuesCreated +
      notesCreated +
      frontSessionCommentsCreated +
      conversationCategoriesCreated +
      remindersCreated +
      friendsCreated +
      mediaAttachmentsCreated +
      memberBoardPostsCreated +
      appPreferencesCreated +
      memberProfilePreferencesCreated;
}

class DataImportService {
  DataImportService({
    required this.db,
    required this.memberRepository,
    required this.frontingSessionRepository,
    required this.conversationRepository,
    required this.chatMessageRepository,
    required this.pollRepository,
    required this.systemSettingsRepository,
    required this.habitRepository,
    required this.pluralKitSyncDao,
    required this.memberGroupsRepository,
    required this.customFieldsRepository,
    required this.notesRepository,
    required this.frontSessionCommentsRepository,
    required this.conversationCategoriesRepository,
    required this.remindersRepository,
    required this.friendsRepository,
    this.appPreferenceRepository,
    this.memberProfilePreferenceRepository,
    Future<Directory> Function()? appSupportDirectoryProvider,
  }) : _appSupportDirectoryProvider =
           appSupportDirectoryProvider ?? getApplicationSupportDirectory;

  final AppDatabase db;
  final MemberRepository memberRepository;
  final FrontingSessionRepository frontingSessionRepository;
  final ConversationRepository conversationRepository;
  final ChatMessageRepository chatMessageRepository;
  final PollRepository pollRepository;
  final SystemSettingsRepository systemSettingsRepository;
  final HabitRepository habitRepository;
  final PluralKitSyncDao pluralKitSyncDao;
  final MemberGroupsRepository memberGroupsRepository;
  final CustomFieldsRepository customFieldsRepository;
  final NotesRepository notesRepository;
  final FrontSessionCommentsRepository frontSessionCommentsRepository;
  final ConversationCategoriesRepository conversationCategoriesRepository;
  final RemindersRepository remindersRepository;
  final FriendsRepository friendsRepository;

  /// Optional — when supplied, imported registry-backed app preferences are
  /// written through the repository so the restore emits sync ops (matching
  /// every other imported entity). When null, rows are upserted raw and stay
  /// local until the next full sync snapshot.
  final AppPreferenceRepository? appPreferenceRepository;

  /// Optional — when supplied, imported per-member profile preferences are
  /// written through the repository so the restore emits sync ops. When null,
  /// rows are upserted raw and stay local until the next full sync snapshot.
  final MemberProfilePreferenceRepository? memberProfilePreferenceRepository;
  final Future<Directory> Function() _appSupportDirectoryProvider;

  static final _uuidRegex = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );

  /// Finds the synced app-preference definition whose stored row key matches an
  /// exported `app_preference_values` row, or null for keys this build doesn't
  /// know (forward-compat). Row keys are namespaced via [PreferenceEntityId.app].
  static PreferenceDefinition<dynamic>? _syncedAppPreferenceForRowKey(
    String rowKey,
  ) {
    for (final definition in appPreferenceRegistry.definitions) {
      if (PreferenceEntityId.app(definition.key) == rowKey) return definition;
    }
    return null;
  }

  static MemberProfileHeaderSource _profileHeaderSourceFromExport(
    V1Headmate headmate,
  ) {
    final raw = headmate.profileHeaderSource;
    const values = MemberProfileHeaderSource.values;
    if (raw != null && raw >= 0 && raw < values.length) {
      return values[raw];
    }
    final pkBannerUrl = headmate.pkBannerUrl;
    if (pkBannerUrl != null && pkBannerUrl.trim().isNotEmpty) {
      return MemberProfileHeaderSource.pluralKit;
    }
    return MemberProfileHeaderSource.prism;
  }

  static MemberProfileHeaderLayout _profileHeaderLayoutFromExport(
    V1Headmate headmate,
  ) {
    final raw = headmate.profileHeaderLayout;
    const values = MemberProfileHeaderLayout.values;
    if (raw != null && raw >= 0 && raw < values.length) {
      return values[raw];
    }
    return MemberProfileHeaderLayout.compactBackground;
  }

  static MemberNameFont _nameStyleFontFromExport(V1Headmate headmate) {
    final raw = headmate.nameStyleFont;
    const values = MemberNameFont.values;
    if (raw != null && raw >= 0 && raw < values.length) {
      return values[raw];
    }
    return MemberNameFont.standard;
  }

  static MemberNameColorMode _nameStyleColorModeFromExport(
    V1Headmate headmate,
  ) {
    final raw = headmate.nameStyleColorMode;
    const values = MemberNameColorMode.values;
    if (raw != null && raw >= 0 && raw < values.length) {
      return values[raw];
    }
    return MemberNameColorMode.standard;
  }

  static ReminderFrequency _reminderFrequencyFromExport(V1Reminder reminder) {
    final raw = reminder.frequency;
    if (raw != null) {
      for (final value in ReminderFrequency.values) {
        if (value.name == raw) return value;
      }
    }
    if (reminder.intervalDays != null && reminder.intervalDays != 1) {
      return ReminderFrequency.interval;
    }
    return ReminderFrequency.daily;
  }

  static List<int>? _weeklyDaysFromExport(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return null;
      final values = decoded.whereType<int>().toList();
      return values.isEmpty ? null : values;
    } catch (_) {
      return null;
    }
  }

  /// Resolve raw file bytes to a JSON string and optional media blobs.
  ///
  /// PRISM3 encrypted files return both the JSON and any embedded media blobs.
  /// Third-party JSON files (e.g. Simply Plural exports) return empty mediaBlobs.
  /// Unencrypted Prism backups are rejected — all Prism backups must be encrypted.
  /// Wrapper for use with Flutter's [compute()] function.
  ///
  /// [compute()] requires a top-level or static function so the callback has
  /// no implicit [this] capture. Passing [resolveBytes] directly would work
  /// but its optional named parameter doesn't fit the [M Function(M)] shape,
  /// so this wrapper packs the args into a sendable record.
  static ({String json, List<({String mediaId, Uint8List blob})> mediaBlobs})
  resolveForCompute(({Uint8List bytes, String? password}) args) =>
      resolveBytes(args.bytes, password: args.password);

  static ({String json, List<({String mediaId, Uint8List blob})> mediaBlobs})
  resolveBytes(Uint8List bytes, {String? password}) {
    if (ExportCrypto.isEncrypted(bytes)) {
      if (password == null || password.isEmpty) {
        throw const FormatException(
          'This file is encrypted. Please provide a password.',
        );
      }
      final result = ExportCrypto.decrypt(bytes, password);
      _validateMediaManifest(result.json, result.mediaBlobs);
      return (json: result.json, mediaBlobs: result.mediaBlobs);
    }
    final String raw;
    try {
      raw = utf8.decode(bytes);
    } catch (_) {
      throw const FormatException('File is not a valid export');
    }
    // Unencrypted Prism backups are not accepted — re-export from the app.
    if (raw.contains('"formatVersion"')) {
      throw const FormatException('unencrypted-prism-backup');
    }
    return (json: raw, mediaBlobs: const []);
  }

  /// Validate that every outer media blob has an ID present in the authenticated
  /// JSON manifest (mediaAttachments array). Checks both mediaId and thumbnailMediaId.
  static void _validateMediaManifest(
    String json,
    List<({String mediaId, Uint8List blob})> blobs,
  ) {
    if (blobs.isEmpty) return;
    final decoded = jsonDecode(json) as Map<String, dynamic>;
    final attachments = (decoded['mediaAttachments'] as List<dynamic>? ?? [])
        .cast<Map<String, dynamic>>();
    final allowed = <String>{};
    for (final a in attachments) {
      final id = a['mediaId'] as String? ?? '';
      final tid = a['thumbnailMediaId'] as String? ?? '';
      if (id.isNotEmpty) allowed.add(id);
      if (tid.isNotEmpty) allowed.add(tid);
    }
    for (final entry in blobs) {
      if (!allowed.contains(entry.mediaId)) {
        throw const FormatException(
          'Backup file is corrupted or cannot be verified',
        );
      }
    }
  }

  /// Recognized format versions that this service can import.
  ///
  /// `'2025.1'` is the pre-beta envelope version kept for back-compat with
  /// PRISM3-era export files (now convertible via `tools/prism3-to-prism1`);
  /// the envelope itself is encrypted, so the converter cannot rewrite it.
  static const supportedVersions = ['1.0', '2025.1'];

  /// Parse a JSON string and return a preview without importing.
  ///
  /// Throws [FormatException] if the format version is unrecognized.
  static ImportPreview parsePreviewForCompute(String json) {
    final map = jsonDecode(json) as Map<String, dynamic>;
    final export = V1Export.fromJson(map);

    if (!supportedVersions.contains(export.formatVersion)) {
      throw FormatException(
        'Unsupported export format version: ${export.formatVersion}. '
        'Supported versions: ${supportedVersions.join(', ')}',
      );
    }

    return ImportPreview(
      headmates: export.headmates.length,
      frontSessions: export.frontSessions.length,
      sleepSessions: export.sleepSessions.length,
      conversations: export.conversations.length,
      messages: export.messages.length,
      polls: export.polls.length,
      pollOptions: export.pollOptions.length,
      systemSettings: export.systemSettings.length,
      habits: export.habits.length,
      habitCompletions: export.habitCompletions.length,
      memberGroups: export.memberGroups.length,
      memberGroupEntries: export.memberGroupEntries.length,
      customFields: export.customFields.length,
      customFieldValues: export.customFieldValues.length,
      notes: export.notes.length,
      frontSessionComments: export.frontSessionComments.length,
      conversationCategories: export.conversationCategories.length,
      reminders: export.reminders.length,
      friends: export.friends.length,
      mediaAttachments: export.mediaAttachments.length,
      memberBoardPosts: export.memberBoardPosts.length,
      appPreferences: export.appPreferences.length,
      memberProfilePreferences: export.memberProfilePreferences.length,
      formatVersion: export.formatVersion,
      exportDate: export.exportDate,
    );
  }

  ImportPreview parsePreview(String json) => parsePreviewForCompute(json);

  /// Import data from a JSON string.
  ///
  /// The entire import runs inside a single database transaction. If any
  /// entity fails to insert the transaction is rolled back automatically and
  /// the exception propagates to the caller — the database is left unchanged.
  Future<ImportResult> importData(
    String json, {
    List<({String mediaId, Uint8List blob})> mediaBlobs = const [],
    bool preserveImportedOnboardingState = true,
    bool preserveCurrentDeviceSettings = false,
    Future<void> Function(Map<String, dynamic> data)? beforeRows,
    Future<void> Function()? beforeCommit,
  }) async {
    final map = jsonDecode(json) as Map<String, dynamic>;
    final initialExport = V1Export.fromJson(map);

    if (!supportedVersions.contains(initialExport.formatVersion)) {
      throw FormatException(
        'Unsupported export format version: ${initialExport.formatVersion}. '
        'Supported versions: ${supportedVersions.join(', ')}',
      );
    }

    // Write media blobs to temp files BEFORE the DB transaction so a failed
    // transaction doesn't leave metadata rows pointing at missing .enc files.
    Directory? mediaDir;
    if (mediaBlobs.isNotEmpty) {
      mediaDir = await _mediaDirectory();
      await _writeMediaToTemp(mediaBlobs, mediaDir);
    }

    // Hoisted out of the transaction so the post-commit pass can iterate
    // it after the closure returns. Populated by `writeSession` inside
    // the rescue/import loop (review finding #9 + remediation plan WS4
    // step 1).
    final rescueTouchedSessionIds = <String>{};

    // Capture every CRDT emission the restore makes and persist it as a
    // durable outbox row INSIDE the same transaction, then dispatch strictly
    // AFTER commit (the drain below). A failed import rolls back the data rows
    // AND the outbox rows together — no FFI call ever fires while the
    // transaction is open, so a rollback can no longer leak a phantom op to
    // peers. The nested fronting-session pass keeps its own `suppress` (the
    // inner context shadows this outer capture by zone semantics), and its
    // post-commit `emitFinalStateCreateIfSurviving` pass still emits live below
    // — both unchanged.
    final captured = <CapturedSyncOp>[];
    final ImportResult result;
    try {
      result = await SyncRecordMixin.runFencedEmissionTransaction(db, () async {
        // Callers with a format-specific import policy can make the prepared
        // row map agree with the current database state before this importer
        // takes its active-only snapshots. Keeping it inside this existing
        // fence makes the policy read and every row write atomic, while the
        // media finalization and outbox drain below still run after commit.
        await beforeRows?.call(map);
        final export = V1Export.fromJson(map);
        // 1. Import members (first pass: create)
        //
        // Dedup against ALL local members, including soft-deleted tombstones.
        // idx_members_pluralkit_uuid covers tombstones (no `is_deleted = 0`
        // clause \u2014 a tombstone keeps its `pluralkit_uuid` until the delete-push
        // completes), so an import row whose uuid matches a tombstoned local row
        // would otherwise hit the unique index and roll back the entire import
        // transaction. idx_members_pluralkit_id narrowed to active-only at v40
        // (recycled short ids), so a short-id-only collision no longer rolls
        // back \u2014 the pluralkit_id skip below is now a deliberate delete-intent
        // guard, not an index requirement. See
        // docs/plans/data-import-tombstone-collision.md.
        var membersCreated = 0;
        final allMemberRows = await db.membersDao
            .getAllMembersIncludingDeleted();
        final existingMemberIds = {for (final m in allMemberRows) m.id};
        final existingMemberPkUuids = {
          for (final m in allMemberRows)
            if (m.pluralkitUuid != null && m.pluralkitUuid!.isNotEmpty)
              m.pluralkitUuid!,
        };
        final existingMemberPkIds = {
          for (final m in allMemberRows)
            if (m.pluralkitId != null && m.pluralkitId!.isNotEmpty)
              m.pluralkitId!,
        };
        // F12: when an exported member is SKIPPED below because its PK identity
        // already exists locally (under a DIFFERENT local id), any session that
        // referenced the exported id would dangle — the import-path analogue of
        // F1. Record export-id → existing-local-id and remap session member
        // refs through it. The members uuid index covers tombstones, so each PK
        // identity has exactly one holder — the map is unambiguous.
        final localIdByPkUuid = <String, String>{
          for (final m in allMemberRows)
            if (m.pluralkitUuid != null && m.pluralkitUuid!.isNotEmpty)
              m.pluralkitUuid!: m.id,
        };
        final localIdByPkId = <String, String>{
          for (final m in allMemberRows)
            if (m.pluralkitId != null && m.pluralkitId!.isNotEmpty)
              m.pluralkitId!: m.id,
        };
        final exportMemberIdToLocal = <String, String>{};
        // Members eligible for the second-pass parentSystemId update \u2014 only
        // active rows we either already had or just created. Tombstones are
        // excluded so the second pass can't accidentally revive a deletion.
        final activeMemberIdsAfterImport = <String>{
          for (final m in allMemberRows)
            if (!m.isDeleted) m.id,
        };

        for (final h in export.headmates) {
          if (existingMemberIds.contains(h.id)) continue;
          // Tombstone PK-link collision: skip rather than throw on the unique
          // index. The user's local intent is "deleted"; we preserve that.
          if (h.pluralkitUuid != null &&
              h.pluralkitUuid!.isNotEmpty &&
              existingMemberPkUuids.contains(h.pluralkitUuid)) {
            final localId = localIdByPkUuid[h.pluralkitUuid!];
            if (localId != null) exportMemberIdToLocal[h.id] = localId;
            debugPrint(
              '[Import] Skipped member ${h.id}: pluralkitUuid='
              '${h.pluralkitUuid} collides with an existing local member.',
            );
            continue;
          }
          if (h.pluralkitId != null &&
              h.pluralkitId!.isNotEmpty &&
              existingMemberPkIds.contains(h.pluralkitId)) {
            final localId = localIdByPkId[h.pluralkitId!];
            if (localId != null) exportMemberIdToLocal[h.id] = localId;
            debugPrint(
              '[Import] Skipped member ${h.id}: pluralkitId=${h.pluralkitId} '
              'collides with an existing local member.',
            );
            continue;
          }
          final boardLastReadAt = h.boardLastReadAt != null
              ? DateTime.tryParse(h.boardLastReadAt!)
              : null;
          try {
            await memberRepository.createMember(
              Member(
                id: h.id,
                name: h.name,
                pronouns: h.pronouns,
                emoji: h.emoji ?? '\u2754',
                age: h.age,
                bio: h.notes,
                avatarImageData: h.avatarImageData,
                pkAvatarCachedUrl: h.pkAvatarCachedUrl,
                isActive: h.isActive,
                createdAt: DateTime.parse(h.createdAt),
                displayOrder: h.displayOrder,
                isAdmin: h.isAdmin,
                customColorEnabled: h.customColorEnabled,
                customColorHex: h.customColorHex,
                pluralkitUuid: h.pluralkitUuid,
                pluralkitId: h.pluralkitId,
                pluralkitDisplayName: h.pluralkitDisplayName,
                markdownEnabled: h.markdownEnabled,
                displayName: h.displayName,
                birthday: h.birthday,
                proxyTagsJson: h.proxyTagsJson,
                pkBannerUrl: h.pkBannerUrl,
                profileHeaderSource: _profileHeaderSourceFromExport(h),
                profileHeaderLayout: _profileHeaderLayoutFromExport(h),
                profileHeaderVisible: h.profileHeaderVisible ?? true,
                nameStyleFont: _nameStyleFontFromExport(h),
                nameStyleBold: h.nameStyleBold ?? true,
                nameStyleItalic: h.nameStyleItalic ?? false,
                nameStyleColorMode: _nameStyleColorModeFromExport(h),
                nameStyleColorHex: h.nameStyleColorHex,
                profileHeaderImageData: h.profileHeaderImageBytes,
                pkBannerImageData: h.pkBannerImageBytes,
                pkBannerCachedUrl: h.pkBannerCachedUrl,
                pluralkitSyncIgnored: h.pluralkitSyncIgnored,
                isAlwaysFronting: h.isAlwaysFronting,
              ),
            );
            if (boardLastReadAt != null) {
              await (db.update(
                db.members,
              )..where((m) => m.id.equals(h.id))).write(
                MembersCompanion(boardLastReadAt: Value(boardLastReadAt)),
              );
            }
          } catch (e) {
            // Belt-and-braces: if a future code path introduces a hole the
            // dedup above missed, swallow the unique-constraint and skip
            // rather than abort the entire import transaction. The dedup
            // is the primary defense; this is the safety net.
            if (isUniqueOrPrimaryKeyConstraintViolation(e)) {
              debugPrint(
                '[Import] Member ${h.id} insert hit a unique-constraint '
                'collision past dedup; skipping.',
              );
              continue;
            }
            rethrow;
          }
          membersCreated++;
          existingMemberIds.add(h.id);
          activeMemberIdsAfterImport.add(h.id);
          if (h.pluralkitUuid != null && h.pluralkitUuid!.isNotEmpty) {
            existingMemberPkUuids.add(h.pluralkitUuid!);
          }
          if (h.pluralkitId != null && h.pluralkitId!.isNotEmpty) {
            existingMemberPkIds.add(h.pluralkitId!);
          }
        }

        // Second pass: set parentSystemId for members.
        //
        // Gate by the active-id set so we never call updateMember on a
        // tombstone \u2014 `getMemberById` does NOT filter `is_deleted`, and
        // `updateMember` would emit a sync op with `is_deleted: false`,
        // effectively reviving the row and undoing the user's local delete.
        for (final h in export.headmates) {
          if (h.parentSystemId == null) continue;
          if (!activeMemberIdsAfterImport.contains(h.id)) continue;
          final member = await memberRepository.getMemberById(h.id);
          if (member != null &&
              !member.isDeleted &&
              member.parentSystemId != h.parentSystemId) {
            await memberRepository.updateMember(
              member.copyWith(parentSystemId: h.parentSystemId),
            );
          }
        }

        // 2. Import fronting sessions
        //
        // Same shape as members: dedup against all sessions including
        // tombstones, because idx_fronting_sessions_pluralkit_uuid covers
        // tombstones too. existingSessionIds is also reused for the sleep
        // loop below since both session types share the same primary key
        // namespace in `fronting_sessions`.
        //
        // Rows tagged `isLegacyShape == true` (any pre-0.7.0 export marker:
        // `coFronterIds`, `pkMemberIdsJson`, `headmateId` without `memberId`
        // / `sessionType`) are routed through the PRISM1 rescue importer
        // (§4.7) to fan out PK + native multi-member rows into the new
        // per-member shape with deterministic v5 ids. New-shape rows go
        // straight through the standard write.
        //
        // Per-row sniff is intentional: a single file can mix shapes if a
        // user partially re-exports between versions, and the rescue path
        // must never run on already-migrated rows (would double-fan-out).
        var frontSessionsCreated = 0;
        var legacyPkShortIdsSkipped = 0;
        final legacyCorruptCoFronterRows = <String>[];
        var unknownSentinelCreated = false;
        // Retired diagnostic kept for API compatibility with older callers.
        // Restored comments attach to a physical session id and keep their
        // timestamp unchanged.
        const legacyClampedCommentsCount = 0;
        var timestampOnlyFrontSessionCommentsDropped = 0;
        // Counter for SP rescue rows whose id we couldn't derive
        // deterministically (no `sp_id_map` entry, no SP entityId on the
        // row) — fell back to preserving the legacy v4 id (tier 3 of
        // the three-tier policy, review finding #43). Surfaced so a
        // future SP re-import doing tier-1 derivation can be diagnosed
        // when duplicates appear.
        var legacySpIdPreservedCount = 0;
        // Map from legacy session id → final physical session row used by
        // the comments branch to attach restored comments to a real parent.
        final legacySessionParents = <String, _LegacyParentInfo>{};
        // Member ids touched by the legacy-shape rescue branches (PK
        // fan-out, SP 1:1, native primary, native co-fronter, orphan
        // sentinel). Fed to the post-fan-out adjacent-merge pass so the
        // rescue file produces the same shape as a fresh migration —
        // continuously-fronting members don't end up fragmented across
        // the old-shape session boundaries.
        final legacyTouchedMemberIds = <String>{};
        // Every member id `writeSession` wrote a row for (new-shape and
        // legacy-rescue paths both). Fed to the post-import open-collapse pass.
        final importTouchedMemberIds = <String>{};
        // Cached lookup: PK short id → local member full UUID, populated
        // lazily so we only scan the members table when a legacy PK rescue
        // row actually arrives.
        Map<String, String>? pkShortIdToLocalUuid;
        Future<Map<String, String>> resolvePkShortIdMap() async {
          if (pkShortIdToLocalUuid != null) return pkShortIdToLocalUuid!;
          final allMembers = await memberRepository.getAllMembers();
          pkShortIdToLocalUuid = {
            for (final m in allMembers)
              if (m.pluralkitId != null &&
                  m.pluralkitId!.isNotEmpty &&
                  m.pluralkitUuid != null &&
                  m.pluralkitUuid!.isNotEmpty)
                m.pluralkitId!: m.pluralkitUuid!,
          };
          return pkShortIdToLocalUuid!;
        }

        // Cached: SP id-map session-entity rows. The rescue importer
        // treats SP-imported rows as already-1:1 (§2.2); any legacy
        // session whose id appears here is migrated 1:1 with the
        // existing `headmateId` as `member_id`.
        //
        // Two views are exposed:
        //   - `spSessionPrismIds` — set of Prism ids known to be SP
        //     imports; used to detect whether a row is the SP branch.
        //   - `spPrismToEntityId` — reverse map (prism id → SP entity
        //     id) used by the three-tier id derivation in the SP
        //     rescue branch (review finding #43). Tier 1 derives the
        //     row id via `deriveSpSessionId(entityId)` so a future SP
        //     re-import collides on the deterministic id; tier 3
        //     (legacy v4 with no map entry) preserves `s.id` and
        //     increments `legacySpIdPreservedCount` so the import
        //     result UI can surface the count.
        Set<String>? spSessionPrismIds;
        Map<String, String>? spPrismToEntityId;
        Future<void> ensureSpMappingsLoaded() async {
          if (spSessionPrismIds != null && spPrismToEntityId != null) return;
          final all = await db.spImportDao.getAllMappings();
          spSessionPrismIds = {
            for (final r in all)
              if (r.entityType == 'session') r.prismId,
          };
          spPrismToEntityId = {
            for (final r in all)
              if (r.entityType == 'session') r.prismId: r.spId,
          };
        }

        Future<Set<String>> resolveSpSessionPrismIds() async {
          await ensureSpMappingsLoaded();
          return spSessionPrismIds!;
        }

        Future<Map<String, String>> resolveSpPrismToEntityId() async {
          await ensureSpMappingsLoaded();
          return spPrismToEntityId!;
        }

        // Lazy creation of the Unknown sentinel for orphan native rows
        // (member_id IS NULL, session_type = 0). Delegates to the shared
        // helper on MemberRepository so the id matches what 5B migration
        // and the SP importer use; concurrent migrations on paired devices
        // converge on the same sentinel row.
        String? unknownSentinelId;
        Future<String> ensureUnknownSentinel() async {
          if (unknownSentinelId != null) return unknownSentinelId!;
          final ensured = await memberRepository.ensureUnknownSentinelMember();
          if (ensured.wasCreated) {
            unknownSentinelCreated = true;
          }
          unknownSentinelId = ensured.member.id;
          return unknownSentinelId!;
        }

        // Returns a non-null member id for a normal-type session: pass
        // through if [raw] is a real id, route to Unknown sentinel
        // otherwise. Empty string is treated as blank — it satisfies the
        // CHECK constraint but represents a dangling reference, so we
        // normalize it the same as null. [contextTag] shows up in the
        // debug log so a user-visible "[Import][rescue] X routed to
        // sentinel" trail makes triage straightforward.
        String? normalizeMemberId(String? id) {
          final normalized = id?.trim();
          if (normalized == null || normalized.isEmpty) return null;
          return normalized;
        }

        bool isBlankMemberId(String? id) => normalizeMemberId(id) == null;

        List<String> distinctMemberIds(Iterable<String> ids) {
          final seen = <String>{};
          return [
            for (final id in ids)
              if (normalizeMemberId(id) case final normalized?)
                if (seen.add(normalized)) normalized,
          ];
        }

        Future<String> resolveNormalMemberId(
          String? raw,
          String contextTag,
        ) async {
          final normalized = normalizeMemberId(raw);
          // F12: remap a skipped export member id onto its local holder (above).
          if (normalized != null) {
            return exportMemberIdToLocal[normalized] ?? normalized;
          }
          final sentinelId = await ensureUnknownSentinel();
          debugPrint(
            '[Import][rescue] $contextTag routed to Unknown sentinel '
            '(headmateId was ${raw == null ? 'null' : 'empty'}).',
          );
          return sentinelId;
        }

        final allSessionRows = await db.frontingSessionsDao
            .getAllSessionsIncludingDeleted();
        final existingSessionIds = {for (final s in allSessionRows) s.id};
        // Composite (pluralkit_uuid, member_id) tracking per §3.7. The
        // post-Phase-5 unique index is composite, not single-column on
        // pluralkit_uuid alone — fanned-out PK rescue rows MUST be allowed
        // to share a switch UUID across different members.
        //
        // Uses [PkSessionMemberKey] rather than `'$uuid|$memberId'` to
        // avoid delimiter-collision in member ids that contain `'|'`
        // (review finding #44) and to keep the null-`memberId` case
        // unambiguously distinct from a literal-empty-string `memberId`.
        final existingPkPairs = <PkSessionMemberKey>{
          for (final s in allSessionRows)
            if (s.pluralkitUuid != null && s.pluralkitUuid!.isNotEmpty)
              PkSessionMemberKey(
                pluralkitUuid: s.pluralkitUuid!,
                localMemberId: s.memberId,
              ),
        };

        // `rescueTouchedSessionIds` (declared outside the transaction)
        // captures every session id that `writeSession` actually wrote
        // during the suppressed fronting-session import + merge pass.
        // The post-commit pass walks these ids, looks up whatever row
        // survived (after any merge-driven soft-deletes), and emits a
        // single `syncRecordCreate` per survivor — matching the
        // deterministic ids the original device's emissions would
        // produce. Convergence relies on the ids in
        // `fronting_namespaces.dart` being stable across paired
        // devices (review finding #9 + remediation plan WS4 step 1).
        Future<bool> writeSession({
          required String id,
          required DateTime startTime,
          DateTime? endTime,
          String? memberId,
          String? notes,
          FrontConfidence? confidence,
          String? pluralkitUuid,
          String? pkImportSource,
          String? pkFileSwitchId,
          SessionType sessionType = SessionType.normal,
          SleepQuality? quality,
          bool isHealthKitImport = false,
        }) async {
          if (existingSessionIds.contains(id)) return false;
          if (pluralkitUuid != null && pluralkitUuid.isNotEmpty) {
            final key = PkSessionMemberKey(
              pluralkitUuid: pluralkitUuid,
              localMemberId: memberId,
            );
            if (existingPkPairs.contains(key)) {
              // Pre-existing local row already covers this (switch_uuid,
              // member_id) pair (e.g., a prior API import wrote a row with
              // the same composite key). Skip rather than collide. CRDT
              // field-LWW handles the boundary correction on later API
              // sync.
              debugPrint(
                '[Import][rescue] Skipped fronting session $id: '
                '(pluralkitUuid=$pluralkitUuid, memberId=$memberId) already '
                'present locally.',
              );
              return false;
            }
          }
          try {
            await frontingSessionRepository.createSession(
              FrontingSession(
                id: id,
                startTime: startTime,
                endTime: endTime,
                memberId: memberId,
                notes: notes,
                sessionType: sessionType,
                confidence: confidence,
                pluralkitUuid: pluralkitUuid,
                pkImportSource: pkImportSource,
                pkFileSwitchId: pkFileSwitchId,
                quality: quality,
                isHealthKitImport: isHealthKitImport,
              ),
            );
          } catch (e) {
            if (isUniqueOrPrimaryKeyConstraintViolation(e)) {
              debugPrint(
                '[Import] Fronting session $id insert hit a unique-'
                'constraint collision past dedup; skipping.',
              );
              return false;
            }
            rethrow;
          }
          existingSessionIds.add(id);
          rescueTouchedSessionIds.add(id);
          if (sessionType == SessionType.normal &&
              memberId != null &&
              memberId.isNotEmpty) {
            importTouchedMemberIds.add(memberId);
          }
          if (pluralkitUuid != null && pluralkitUuid.isNotEmpty) {
            existingPkPairs.add(
              PkSessionMemberKey(
                pluralkitUuid: pluralkitUuid,
                localMemberId: memberId,
              ),
            );
          }
          return true;
        }

        // Suppress sync emission across the entire fronting-session
        // import + adjacent-merge pass (review finding #9, remediation
        // plan WS4 step 1). The migration's destructive transaction
        // already runs under the same `SyncRecordMixin.suppress`, but
        // the rescue importer didn't — so legacy-rescue rows that the
        // merge then deleted as duplicates emitted phantom create ops
        // (no compensating delete because the merge was the source of
        // intermediate writes). After the transaction commits, the
        // post-commit sweep below walks `rescueTouchedSessionIds` and
        // emits exactly one `syncRecordCreate` per surviving row,
        // producing the same final-state ops a fresh write would have
        // produced — minus the transient mid-merge churn. Deterministic
        // ids (`derivePkSessionId`, `deriveMigrationFanoutSessionId`,
        // `deriveSpSessionId`) make these emissions convergent with the
        // original device's emissions: a paired peer that already has
        // these ids merges via field-LWW rather than duplicating.
        await SyncRecordMixin.suppress(() async {
          for (final s in export.frontSessions) {
            final start = DateTime.parse(s.startTime);
            final end = s.endTime != null ? DateTime.parse(s.endTime!) : null;
            final conf =
                s.confidence != null &&
                    s.confidence! >= 0 &&
                    s.confidence! < FrontConfidence.values.length
                ? FrontConfidence.values[s.confidence!]
                : null;

            if (!s.isLegacyShape) {
              // -------- New-shape import path --------
              //
              // Post-0.7.0 exports already carry per-member rows with
              // `memberId` + `sessionType`. The new-shape path doesn't fan
              // out, doesn't derive ids, and doesn't touch `coFronterIds` /
              // `pkMemberIdsJson` (those columns are dropped in v8 and
              // unread in v7). HealthKit + sleep rows arrive in this same
              // array with `sessionType = 1`.
              final st = (s.sessionType ?? 0) == 1
                  ? SessionType.sleep
                  : SessionType.normal;
              final q =
                  s.quality != null &&
                      s.quality! >= 0 &&
                      s.quality! < SleepQuality.values.length
                  ? SleepQuality.values[s.quality!]
                  : (st == SessionType.sleep ? SleepQuality.unknown : null);
              // Normal-type rows MUST satisfy the v14 CHECK
              // (session_type != 0 OR member_id IS NOT NULL). A new-shape
              // export from a build that allowed orphan rows on disk, or
              // a manually-edited backup, could land here with a blank
              // headmateId — route to sentinel. Sleep rows legitimately
              // allow null member_id and pass through unchanged.
              final memberIdForRow = st == SessionType.normal
                  ? await resolveNormalMemberId(
                      s.headmateId,
                      'new-shape ${s.id}',
                    )
                  : s.headmateId;
              final created = await writeSession(
                id: s.id,
                startTime: start,
                endTime: end,
                memberId: memberIdForRow,
                notes: s.notes,
                confidence: conf,
                pluralkitUuid: s.pluralkitUuid,
                pkImportSource: s.pkImportSource,
                pkFileSwitchId: s.pkFileSwitchId,
                sessionType: st,
                quality: q,
                isHealthKitImport: s.isHealthKitImport ?? false,
              );
              if (created) frontSessionsCreated++;
              // Track for the legacy-comment join even if a parallel new-shape
              // write happens — the join only fires for legacy comments.
              legacySessionParents[s.id] = _LegacyParentInfo(
                sessionId: s.id,
                memberId: memberIdForRow,
                startTime: start,
                endTime: end,
              );
              continue;
            }

            // -------- PRISM1 rescue path (§4.7) --------
            //
            // Legacy-shape rows split four ways:
            //   1. PK-imported (pluralkitUuid != null) — fan out per
            //      pkMemberIdsJson short id, derive deterministic v5 ids,
            //      preserve lossy boundaries (one row per old switch).
            //   2. SP-imported (sp_id_map carries an entry for this id) —
            //      migrate 1:1, preserve id, headmateId already 1:1.
            //   3. Native multi-member (coFronterIds non-empty) — primary
            //      keeps the legacy id, additional co-fronters get
            //      derived ids from `migrationFrontingNamespace`.
            //   4. Native single-member / orphan / HealthKit — keep id,
            //      assign Unknown sentinel for the orphan case.
            //
            // The four branches DO NOT preserve `coFronterIds` /
            // `pkMemberIdsJson` on the new row — those columns are
            // intentionally dropped in v8 and unread from 0.7.0 onward.
            // Re-importing from the PK API later collides on the
            // deterministic id and CRDT field-LWW takes the API's
            // correctly-bounded row.

            final isPk = s.pluralkitUuid != null && s.pluralkitUuid!.isNotEmpty;
            if (isPk) {
              // PK fan-out. The `pk_member_ids_json` column on each old row
              // carries the short ids (e.g., "abcde") of the members that
              // were fronting at the entry switch. Resolve each to the
              // local Prism member's full UUID via the pluralkit_id ->
              // pluralkit_uuid lookup, then derive the deterministic id
              // per §2.6: `v5(_pkFrontingNamespace, "${switch}:${uuid}")`.
              //
              // Boundaries are intentionally lossy here (one row per old
              // switch with the same start/end). A later API re-import
              // produces correctly-bounded rows; the rescue row's id
              // collides on (switch, member) and the API row's fresher
              // HLC wins via field-LWW. We MUST go through `createSession`
              // (which calls `syncRecordCreate` → fresh HLCs at write
              // time) rather than `insertOnConflictUpdate` so the rescue
              // row's HLCs don't accidentally outlive the API import's.
              final pkShortIdsRaw = s.pkMemberIdsJson;
              final shortIds = <String>[];
              if (pkShortIdsRaw != null && pkShortIdsRaw.isNotEmpty) {
                try {
                  final parsed = jsonDecode(pkShortIdsRaw);
                  if (parsed is List) {
                    for (final e in parsed) {
                      if (e is String) shortIds.add(e);
                    }
                  }
                } catch (_) {
                  // Treat as no fan-out targets; loop below produces zero
                  // rows and counts as skipped via the empty-list path.
                }
              }
              if (shortIds.isEmpty) {
                // Pre-v7 PK exports may carry `pluralkit_uuid` without the
                // `pk_member_ids_json` column (the column was added in
                // Phase 2). Fall back to the legacy `headmateId` as the
                // single fronter so the row still imports — same lossy
                // boundary deal as the fan-out path. A later API
                // re-import collides on the (switch, member) deterministic
                // id and field-LWW takes the API's correct rows.
                //
                // If even `headmateId` is absent (truly empty PK row),
                // log and skip; the API re-import is the recovery path.
                if (s.headmateId == null) {
                  debugPrint(
                    '[Import][rescue] PK row ${s.id} has neither '
                    'pkMemberIdsJson nor headmateId; skipping.',
                  );
                  legacySessionParents[s.id] = _LegacyParentInfo(
                    sessionId: null,
                    memberId: null,
                    startTime: start,
                    endTime: end,
                  );
                  continue;
                }
                // Derive the SAME deterministic id the live PK API importer
                // would derive — `derivePkSessionId(switch_uuid,
                // member_pk_uuid)`. Reusing the legacy v4 `s.id` here would
                // create two distinct rows for the same (switch, member)
                // pair on a future API re-import, hitting the composite
                // unique index and the diff-sweep's collision-handler path.
                // Skip rows whose local member has no `pluralkit_uuid` —
                // we can't derive a stable id without it; counted as
                // skipped per the existing PK short-id-without-mapping
                // pattern.
                // F12: remap a skipped export member id onto its local holder
                // before deriving — otherwise _pkUuidForLocalMemberId can't find
                // the (skipped) export id and the entire session is dropped.
                final headmateLocalId =
                    exportMemberIdToLocal[s.headmateId!] ?? s.headmateId!;
                final memberPkUuid = await _pkUuidForLocalMemberId(
                  headmateLocalId,
                );
                if (memberPkUuid == null) {
                  debugPrint(
                    '[Import][rescue] PK row ${s.id} headmateId '
                    '"${s.headmateId}" has no pluralkit_uuid (member may '
                    'be soft-deleted with no pluralkit link, or PK link '
                    'never set); skipping.',
                  );
                  legacyPkShortIdsSkipped++;
                  legacySessionParents[s.id] = _LegacyParentInfo(
                    sessionId: null,
                    memberId: headmateLocalId,
                    startTime: start,
                    endTime: end,
                  );
                  continue;
                }
                final derivedId = derivePkSessionId(
                  s.pluralkitUuid!,
                  memberPkUuid,
                );
                final created = await writeSession(
                  id: derivedId,
                  startTime: start,
                  endTime: end,
                  memberId: headmateLocalId,
                  notes: s.notes,
                  confidence: conf,
                  pluralkitUuid: s.pluralkitUuid,
                  sessionType: SessionType.normal,
                );
                if (created) frontSessionsCreated++;
                legacyTouchedMemberIds.add(headmateLocalId);
                legacySessionParents[s.id] = _LegacyParentInfo(
                  sessionId: derivedId,
                  memberId: headmateLocalId,
                  startTime: start,
                  endTime: end,
                );
                continue;
              }
              final shortToUuid = await resolvePkShortIdMap();
              final resolvedMemberUuids = <String>[];
              for (final shortId in shortIds) {
                final localUuid = shortToUuid[shortId];
                if (localUuid == null) {
                  legacyPkShortIdsSkipped++;
                  continue;
                }
                resolvedMemberUuids.add(localUuid);
              }
              // Use the first resolved member UUID for the comment author
              // fallback if a comment joins to this PK switch (per spec).
              final firstResolvedLocalId = await _localMemberIdForPkUuid(
                resolvedMemberUuids.isNotEmpty
                    ? resolvedMemberUuids.first
                    : null,
              );
              final firstResolvedSessionId = resolvedMemberUuids.isNotEmpty
                  ? derivePkSessionId(
                      s.pluralkitUuid!,
                      resolvedMemberUuids.first,
                    )
                  : null;
              legacySessionParents[s.id] = _LegacyParentInfo(
                sessionId: firstResolvedSessionId,
                memberId: firstResolvedLocalId,
                startTime: start,
                endTime: end,
              );
              for (final memberPkUuid in resolvedMemberUuids) {
                final derivedId = derivePkSessionId(
                  s.pluralkitUuid!,
                  memberPkUuid,
                );
                final localMemberId = await _localMemberIdForPkUuid(
                  memberPkUuid,
                );
                if (localMemberId == null) {
                  // Defensive: shouldn't happen since we just resolved
                  // memberPkUuid from a local member, but fall through
                  // safely.
                  legacyPkShortIdsSkipped++;
                  continue;
                }
                final created = await writeSession(
                  id: derivedId,
                  startTime: start,
                  endTime: end,
                  memberId: localMemberId,
                  notes: s.notes,
                  confidence: conf,
                  pluralkitUuid: s.pluralkitUuid,
                  sessionType: SessionType.normal,
                );
                if (created) frontSessionsCreated++;
                legacyTouchedMemberIds.add(localMemberId);
              }
              continue;
            }

            final spIds = await resolveSpSessionPrismIds();
            final isSp = spIds.contains(s.id);
            if (isSp) {
              // SP rescue — already 1:1 per-member by SP source semantics
              // (§2.2). The id derivation follows the three-tier policy
              // (review finding #43, remediation plan WS4 step 6):
              //
              //   Tier 1: `sp_id_map` has a reverse entry for this Prism
              //           id. Derive the row id via
              //           `deriveSpSessionId(entityId)` so a future SP
              //           re-import (which now uses the same deterministic
              //           derivation) collides on the id and field-LWW
              //           reconciles boundaries instead of duplicating.
              //   Tier 2: No map entry, but the rescue row carries the SP
              //           `entityId` directly. Derive deterministically
              //           from that. (Today no V1FrontSession field carries
              //           a raw SP entityId so this tier is unreachable;
              //           it's listed here so a future export-format
              //           extension that adds the field can opt in without
              //           a code change to the rescue branch.)
              //   Tier 3: No map entry and no entityId — legacy v4 random
              //           id from a pre-deterministic-derivation rescue
              //           file. Preserve `s.id` and increment
              //           `legacySpIdPreservedCount` so duplicates produced
              //           by a future SP re-import (which would derive a
              //           different id) can be diagnosed.
              final spPrismToEntity = await resolveSpPrismToEntityId();
              final entityId = spPrismToEntity[s.id];
              final String spRowId;
              if (entityId != null && entityId.isNotEmpty) {
                spRowId = deriveSpSessionId(entityId);
              } else {
                spRowId = s.id;
                legacySpIdPreservedCount++;
              }
              // SP rows are 1:1 per-member by source semantics, but
              // `_IdKind.missing` / `cfNote` paths in older SP imports
              // wrote rows with null headmateId; if such a row appears
              // in a backup, route to sentinel rather than failing the
              // CHECK on insert.
              final spMemberId = await resolveNormalMemberId(
                s.headmateId,
                'SP rescue $spRowId',
              );
              final created = await writeSession(
                id: spRowId,
                startTime: start,
                endTime: end,
                memberId: spMemberId,
                notes: s.notes,
                confidence: conf,
                sessionType: SessionType.normal,
              );
              if (created) frontSessionsCreated++;
              legacyTouchedMemberIds.add(spMemberId);
              // Use the original legacy session id as the parent-info key
              // so legacy comments anchored to `s.id` still resolve, even
              // when the new row was written under the deterministic
              // derived id.
              legacySessionParents[s.id] = _LegacyParentInfo(
                sessionId: spRowId,
                memberId: spMemberId,
                startTime: start,
                endTime: end,
              );
              continue;
            }

            // Native rescue.
            //
            // HealthKit/sleep rows aren't represented in V1FrontSession in
            // legacy exports (they live in V1SleepSession), so anything
            // landing here is a `session_type = 0` native row. The corrupt
            // co_fronter_ids fallback per §6 collapses to single-member.
            final hasCorrupt =
                s.coFronterIds.isEmpty &&
                s.coFronterIdsRawJson != null &&
                s.coFronterIdsRawJson!.isNotEmpty &&
                s.coFronterIdsRawJson != '[]';
            if (hasCorrupt) {
              legacyCorruptCoFronterRows.add(s.id);
            }
            final coFronters = hasCorrupt
                ? const <String>[]
                : distinctMemberIds(s.coFronterIds);

            if (isBlankMemberId(s.headmateId)) {
              // Orphan: assign Unknown sentinel. Catches both the
              // single-member null case and the multi-member case where
              // primary headmateId is null/blank but co-fronters are
              // present — matches the migration service's behavior at
              // fronting_migration_service.dart:933 (orphan → sentinel,
              // no fan-out). Co-fronter info on these rows is lost
              // deliberately: without a resolved primary, partial
              // fan-out would attribute time to co-fronters who may
              // have been deleted/renamed since the row was written.
              final sentinelId = await ensureUnknownSentinel();
              final created = await writeSession(
                id: s.id,
                startTime: start,
                endTime: end,
                memberId: sentinelId,
                notes: s.notes,
                confidence: conf,
                sessionType: SessionType.normal,
              );
              if (created) frontSessionsCreated++;
              legacyTouchedMemberIds.add(sentinelId);
              legacySessionParents[s.id] = _LegacyParentInfo(
                sessionId: s.id,
                memberId: sentinelId,
                startTime: start,
                endTime: end,
              );
              continue;
            }

            final primaryMemberId = normalizeMemberId(s.headmateId)!;

            // Native single-member or multi-member. Primary keeps the legacy
            // id; additional co-fronters get deterministic v5 ids derived
            // from `(legacy_session_id, member_id)` so paired devices
            // migrating concurrently converge on the same per-member rows.
            final primaryCreated = await writeSession(
              id: s.id,
              startTime: start,
              endTime: end,
              memberId: primaryMemberId,
              notes: s.notes,
              confidence: conf,
              sessionType: SessionType.normal,
            );
            if (primaryCreated) frontSessionsCreated++;
            legacyTouchedMemberIds.add(primaryMemberId);
            legacySessionParents[s.id] = _LegacyParentInfo(
              sessionId: s.id,
              memberId: primaryMemberId,
              startTime: start,
              endTime: end,
            );
            for (final coId in coFronters) {
              if (coId == primaryMemberId) continue; // sanity guard
              final derivedId = deriveMigrationFanoutSessionId(s.id, coId);
              final created = await writeSession(
                id: derivedId,
                startTime: start,
                endTime: end,
                memberId: coId,
                notes: s.notes,
                confidence: conf,
                sessionType: SessionType.normal,
              );
              if (created) frontSessionsCreated++;
              legacyTouchedMemberIds.add(coId);
            }
          }

          // Adjacent-merge pass for legacy-shape rescue rows (spec §2.1).
          // Mirrors the migration's post-fan-out merge: under the
          // per-member abstraction, old-shape session boundaries that
          // existed only because a co-fronter joined or left are
          // arbitrary cosmetic artifacts — collapse adjacent same-member
          // rows whose end_time exactly matches the next row's start_time
          // so the rescue file produces the same shape as a fresh
          // migration. Skipped for new-shape rows (already correctly
          // bounded). Sleep rows are excluded by the helper's query.
          //
          // The Unknown sentinel is excluded from the merge (review
          // finding #42): orphan rescue rows assigned to the sentinel
          // are distinct source events that happened to lose their
          // member binding before export — collapsing them into one
          // giant sentinel session would erase per-row identity (notes,
          // confidence, individual time windows). Native rows still
          // merge normally; only the sentinel is special-cased.
          if (legacyTouchedMemberIds.isNotEmpty) {
            await mergeAdjacentSameMemberRows(
              frontingSessionRepository,
              memberIds: legacyTouchedMemberIds,
              excludeMemberIds: {unknownSentinelMemberId},
            );
            for (final entry in legacySessionParents.entries.toList()) {
              final resolved = await _resolveFinalLegacyCommentSession(
                entry.value,
              );
              if (resolved != null) {
                legacySessionParents[entry.key] = entry.value.copyWith(
                  sessionId: resolved,
                );
              }
            }
          }

          // Restore the one-open-per-member invariant: the writes above carry
          // none, so a backup full of zombie opens would restore every one as a
          // currently-fronting row. Fold the closed ids into the sweep — the
          // collapse may also close pre-existing opens this import didn't write.
          final collapsedOpenIds = await collapseOpenDuplicateSessions(
            frontingSessionRepository,
            memberIds: importTouchedMemberIds,
          );
          rescueTouchedSessionIds.addAll(collapsedOpenIds);
        }); // end SyncRecordMixin.suppress for fronting-session import

        // 3. Import sleep sessions
        //
        // Sleep and normal sessions share the same `fronting_sessions` table
        // and primary-key namespace, so dedup against the table-wide
        // existingSessionIds (already populated above and including
        // tombstones). Sleep rows don't carry a `pluralkit_uuid` so the
        // PK-link sets aren't relevant here.
        var sleepSessionsCreated = 0;

        for (final s in export.sleepSessions) {
          if (existingSessionIds.contains(s.id)) continue;
          try {
            await frontingSessionRepository.createSession(
              FrontingSession(
                id: s.id,
                startTime: DateTime.parse(s.startTime),
                endTime: s.endTime != null ? DateTime.parse(s.endTime!) : null,
                sessionType: SessionType.sleep,
                quality:
                    s.quality >= 0 && s.quality < SleepQuality.values.length
                    ? SleepQuality.values[s.quality]
                    : SleepQuality.unknown,
                notes: s.notes,
                isHealthKitImport: s.isHealthKitImport,
              ),
            );
          } catch (e) {
            if (isUniqueOrPrimaryKeyConstraintViolation(e)) {
              debugPrint(
                '[Import] Sleep session ${s.id} insert hit a unique-'
                'constraint collision past dedup; skipping.',
              );
              continue;
            }
            rethrow;
          }
          sleepSessionsCreated++;
          existingSessionIds.add(s.id);
        }

        // 4. Import conversations
        var conversationsCreated = 0;
        final existingConvs = await conversationRepository
            .getAllConversations();
        final existingConvIds = existingConvs.map((c) => c.id).toSet();

        for (final c in export.conversations) {
          if (existingConvIds.contains(c.id)) continue;
          // Rebuild lastReadTimestamps from String:String map
          final timestamps = c.lastReadTimestamps.map(
            (k, v) => MapEntry(k, DateTime.parse(v)),
          );

          await conversationRepository.createConversation(
            Conversation(
              id: c.id,
              createdAt: DateTime.parse(c.createdAt),
              lastActivityAt: DateTime.parse(c.lastActivityAt),
              title: c.title,
              emoji: c.emoji,
              isDirectMessage: c.isDirectMessage,
              creatorId: c.creatorId,
              participantIds: c.participantIds,
              includesAllMembers: c.includesAllMembers,
              archivedForEveryone: c.archivedForEveryone,
              archivedByMemberIds: c.archivedByMemberIds != null
                  ? (jsonDecode(c.archivedByMemberIds!) as List).cast<String>()
                  : [],
              mutedByMemberIds: c.mutedByMemberIds != null
                  ? (jsonDecode(c.mutedByMemberIds!) as List).cast<String>()
                  : [],
              lastReadTimestamps: timestamps,
              description: c.description,
              categoryId: c.categoryId,
              displayOrder: c.displayOrder,
            ),
          );
          conversationsCreated++;
        }

        // 5. Import messages
        var messagesCreated = 0;
        // Preload existing message IDs to avoid per-record queries
        final allExistingMsgs = await chatMessageRepository.getAllMessages();
        final existingMessageIds = allExistingMsgs.map((m) => m.id).toSet();
        for (final m in export.messages) {
          if (existingMessageIds.contains(m.id)) continue;

          await chatMessageRepository.createMessage(
            ChatMessage(
              id: m.id,
              content: m.content,
              timestamp: DateTime.parse(m.timestamp),
              isSystemMessage: m.isSystemMessage,
              editedAt: m.editedAt != null ? DateTime.parse(m.editedAt!) : null,
              authorId: m.authorId,
              conversationId: m.conversationId,
              reactions: m.reactions
                  .map(
                    (r) => MessageReaction(
                      id: r.id,
                      emoji: r.emoji,
                      memberId: r.memberId,
                      timestamp: DateTime.parse(r.timestamp),
                    ),
                  )
                  .toList(),
              replyToId: m.replyToId,
              replyToAuthorId: m.replyToAuthorId,
              replyToContent: m.replyToContent,
            ),
          );
          messagesCreated++;
        }

        // 6. Import polls + options + votes
        //
        // Dedup includes tombstones: sync upserts into these tables and
        // soft-delete keeps the PK id in place, so a filtered query would
        // miss it and the INSERT would roll back the import transaction.
        var pollsCreated = 0;
        var pollOptionsCreated = 0;
        final allPollRows = await db.pollsDao.getAllPollsIncludingDeleted();
        final existingPollIds = <String>{for (final p in allPollRows) p.id};

        for (final p in export.polls) {
          if (existingPollIds.contains(p.id)) continue;
          await pollRepository.createPoll(
            Poll(
              id: p.id,
              question: p.question,
              description: p.description,
              isAnonymous: p.isAnonymous,
              allowsMultipleVotes: p.allowsMultipleVotes,
              isClosed: p.isClosed,
              expiresAt: p.expiresAt != null
                  ? DateTime.parse(p.expiresAt!)
                  : null,
              createdAt: DateTime.parse(p.createdAt),
            ),
          );
          pollsCreated++;
        }

        final allOptionRows = await db.pollOptionsDao
            .getAllOptionsIncludingDeleted();
        final existingOptionIds = <String>{for (final o in allOptionRows) o.id};
        final allVoteRows = await db.pollVotesDao.getAllVotesIncludingDeleted();
        final existingVoteIds = <String>{for (final v in allVoteRows) v.id};
        for (final o in export.pollOptions) {
          if (existingOptionIds.contains(o.id)) continue;

          await pollRepository.createOption(
            PollOption(
              id: o.id,
              text: o.text,
              sortOrder: o.sortOrder,
              isOtherOption: o.isOtherOption,
              colorHex: o.colorHex,
            ),
            o.pollId,
          );
          pollOptionsCreated++;

          // Import votes for this option
          for (final v in o.votes) {
            if (existingVoteIds.contains(v.id)) continue;
            await pollRepository.castVote(
              PollVote(
                id: v.id,
                memberId: v.memberId,
                votedAt: DateTime.parse(v.votedAt),
                responseText: v.responseText,
              ),
              o.id,
            );
            existingVoteIds.add(v.id);
          }
        }

        // 7. Import system settings
        var settingsUpdated = false;
        if (export.systemSettings.isNotEmpty) {
          final s = export.systemSettings.first;
          final currentSettings = await systemSettingsRepository.getSettings();
          await systemSettingsRepository.updateSettings(
            SystemSettings(
              systemName: s.systemName,
              sharingId: s.sharingId,
              showQuickFront: s.showQuickFront,
              accentColorHex: s.accentColorHex,
              perMemberAccentColors: s.perMemberAccentColors,
              terminology:
                  s.terminology >= 0 &&
                      s.terminology < SystemTerminology.values.length
                  ? SystemTerminology.values[s.terminology]
                  : SystemTerminology.headmates,
              memberNameDisplay:
                  s.memberNameDisplay >= 0 &&
                      s.memberNameDisplay < MemberNameDisplay.values.length
                  ? MemberNameDisplay.values[s.memberNameDisplay]
                  : MemberNameDisplay.display,
              customTerminology: s.customTerminology,
              customPluralTerminology: s.customPluralTerminology,
              terminologyUseEnglish: s.terminologyUseEnglish,
              frontingRemindersEnabled: s.frontingRemindersEnabled,
              frontingReminderIntervalMinutes:
                  s.frontingReminderIntervalMinutes,
              themeMode:
                  s.themeMode >= 0 && s.themeMode < AppThemeMode.values.length
                  ? AppThemeMode.values[s.themeMode]
                  : AppThemeMode.system,
              themeBrightness:
                  s.themeBrightness >= 0 &&
                      s.themeBrightness < ThemeBrightness.values.length
                  ? ThemeBrightness.values[s.themeBrightness]
                  : ThemeBrightness.system,
              themeStyle:
                  s.themeStyle >= 0 && s.themeStyle < ThemeStyle.values.length
                  ? ThemeStyle.values[s.themeStyle]
                  : ThemeStyle.standard,
              cornerStyle:
                  s.themeCornerStyle >= 0 &&
                      s.themeCornerStyle < CornerStyle.values.length
                  ? CornerStyle.values[s.themeCornerStyle]
                  : CornerStyle.rounded,
              paletteSource: s.hasPaletteSource
                  ? (s.paletteSource >= 0 &&
                            s.paletteSource < PaletteSource.values.length
                        ? PaletteSource.values[s.paletteSource]
                        : PaletteSource.custom)
                  : currentSettings.paletteSource,
              paletteSeedColorHex: s.hasPaletteSeedColorHex
                  ? s.paletteSeedColorHex
                  : currentSettings.paletteSeedColorHex,
              paletteMood: s.hasPaletteMood
                  ? (s.paletteMood >= 0 &&
                            s.paletteMood < PaletteMood.values.length
                        ? PaletteMood.values[s.paletteMood]
                        : PaletteMood.tonal)
                  : currentSettings.paletteMood,
              paletteContrast: s.hasPaletteContrast
                  ? (s.paletteContrast >= 0 &&
                            s.paletteContrast < PaletteContrast.values.length
                        ? PaletteContrast.values[s.paletteContrast]
                        : PaletteContrast.standard)
                  : currentSettings.paletteContrast,
              chatEnabled: s.chatEnabled,
              pollsEnabled: s.pollsEnabled,
              habitsEnabled: s.habitsEnabled,
              sleepTrackingEnabled: s.sleepTrackingEnabled,
              gifSearchEnabled: s.gifSearchEnabled,
              voiceNotesEnabled: s.voiceNotesEnabled,
              sleepSuggestionEnabled: s.sleepSuggestionEnabled,
              sleepSuggestionHour: s.sleepSuggestionHour,
              sleepSuggestionMinute: s.sleepSuggestionMinute,
              wakeSuggestionEnabled: s.wakeSuggestionEnabled,
              wakeSuggestionAfterHours: s.wakeSuggestionAfterHours,
              quickSwitchThresholdSeconds: s.quickSwitchThresholdSeconds,
              identityGeneration: s.identityGeneration,
              chatLogsFront: s.chatLogsFront,
              hasCompletedOnboarding: preserveCurrentDeviceSettings
                  ? currentSettings.hasCompletedOnboarding
                  : preserveImportedOnboardingState
                  ? s.hasCompletedOnboarding
                  : false,
              syncThemeEnabled: s.syncThemeEnabled,
              timingMode:
                  (s.timingMode ?? 0) >= 0 &&
                      (s.timingMode ?? 0) < FrontingTimingMode.values.length
                  ? FrontingTimingMode.values[s.timingMode ?? 0]
                  : FrontingTimingMode.flexible,
              habitsBadgeEnabled: s.habitsBadgeEnabled,
              notesEnabled: s.notesEnabled,
              previousAccentColorHex: s.previousAccentColorHex,
              systemDescription: s.systemDescription,
              systemColor: s.systemColor,
              pkGroupSyncV2Enabled: s.pkGroupSyncV2Enabled,
              systemTag: s.systemTag,
              systemAvatarData: s.systemAvatarData != null
                  ? base64Decode(s.systemAvatarData!)
                  : null,
              remindersEnabled: s.remindersEnabled,
              localeOverride: s.localeOverride,
              gifConsentState:
                  s.gifConsentState >= 0 &&
                      s.gifConsentState < GifConsentState.values.length
                  ? GifConsentState.values[s.gifConsentState]
                  : GifConsentState.unknown,
              fontScale: s.fontScale,
              fontFamily:
                  s.fontFamily >= 0 && s.fontFamily < FontFamily.values.length
                  ? FontFamily.values[s.fontFamily]
                  : FontFamily.system,
              // Force device-local security settings to false on import —
              // PIN/biometric lock must be configured through the settings UI
              // where the user actually sets a PIN on this device.
              pinLockEnabled: preserveCurrentDeviceSettings
                  ? currentSettings.pinLockEnabled
                  : false,
              biometricLockEnabled: preserveCurrentDeviceSettings
                  ? currentSettings.biometricLockEnabled
                  : false,
              autoLockDelaySeconds: s.autoLockDelaySeconds,
              displayFontInAppBar: s.displayFontInAppBar,
              navBarItems: s.navBarItems,
              navBarOverflowItems: s.navBarOverflowItems,
              navBarLabelDisplayMode:
                  s.navBarLabelDisplayMode >= 0 &&
                      s.navBarLabelDisplayMode <
                          NavBarLabelDisplayMode.values.length
                  ? NavBarLabelDisplayMode.values[s.navBarLabelDisplayMode]
                  : NavBarLabelDisplayMode.fullLabels,
              navBarRevealLabelsWhenExpanded: s.navBarRevealLabelsWhenExpanded,
              syncNavigationEnabled: s.syncNavigationEnabled,
              chatBadgePreferences: s.chatBadgePreferences,
              defaultSleepQuality:
                  s.defaultSleepQuality != null &&
                      s.defaultSleepQuality! >= 0 &&
                      s.defaultSleepQuality! < SleepQuality.values.length
                  ? SleepQuality.values[s.defaultSleepQuality!]
                  : null,
              frontingListViewMode:
                  s.frontingListViewMode >= 0 &&
                      s.frontingListViewMode <
                          FrontingListViewMode.values.length
                  ? FrontingListViewMode.values[s.frontingListViewMode]
                  : FrontingListViewMode.combinedPeriods,
              addFrontDefaultBehavior:
                  s.addFrontDefaultBehavior >= 0 &&
                      s.addFrontDefaultBehavior <
                          FrontStartBehavior.values.length
                  ? FrontStartBehavior.values[s.addFrontDefaultBehavior]
                  : FrontStartBehavior.additive,
              quickFrontDefaultBehavior:
                  s.quickFrontDefaultBehavior >= 0 &&
                      s.quickFrontDefaultBehavior <
                          FrontStartBehavior.values.length
                  ? FrontStartBehavior.values[s.quickFrontDefaultBehavior]
                  : FrontStartBehavior.additive,
              autoPromoteLongFrontingSessions:
                  s.autoPromoteLongFrontingSessions,
              boardsEnabled: s.boardsEnabled,
              spBoardsBackfilledAt: s.spBoardsBackfilledAt != null
                  ? DateTime.parse(s.spBoardsBackfilledAt!)
                  : null,
              membersListViewMode:
                  s.membersListViewMode >= 0 &&
                      s.membersListViewMode < MembersListViewMode.values.length
                  ? MembersListViewMode.values[s.membersListViewMode]
                  : MembersListViewMode.groupedSections,
              membersGroupedDefaultState:
                  s.membersGroupedDefaultState >= 0 &&
                      s.membersGroupedDefaultState <
                          MembersGroupedDefaultState.values.length
                  ? MembersGroupedDefaultState.values[s
                        .membersGroupedDefaultState]
                  : MembersGroupedDefaultState.open,
              membersFolderMemberVisibility:
                  s.membersFolderMemberVisibility >= 0 &&
                      s.membersFolderMemberVisibility <
                          MembersFolderMemberVisibility.values.length
                  ? MembersFolderMemberVisibility.values[s
                        .membersFolderMemberVisibility]
                  : MembersFolderMemberVisibility.allMembers,
              membersShowPronouns: s.membersShowPronouns,
              membersShowFrontButtons: s.membersShowFrontButtons,
              membersShowGroups: s.membersShowGroups,
              membersFrontButtonBehavior:
                  s.membersFrontButtonBehavior >= 0 &&
                      s.membersFrontButtonBehavior <
                          FrontStartBehavior.values.length
                  ? FrontStartBehavior.values[s.membersFrontButtonBehavior]
                  : FrontStartBehavior.additive,
              bioMarkdownEnabled: s.hasBioMarkdownEnabled
                  ? s.bioMarkdownEnabled
                  : currentSettings.bioMarkdownEnabled,
            ),
          );
          settingsUpdated = true;
        }

        // 7b. App preferences (key-value rows). Route known prefs through the
        // repository so the restore emits sync ops like every other entity;
        // unknown keys fall back to a raw, non-syncing upsert.
        var appPreferencesCreated = 0;
        for (final pref in export.appPreferences) {
          if (pref.key.isEmpty) continue;
          final definition = _syncedAppPreferenceForRowKey(pref.key);
          final repo = appPreferenceRepository;
          var routed = false;
          if (definition != null && repo != null) {
            try {
              await repo.set(
                definition,
                decodePreferenceValue(
                  definition: definition,
                  valueType: pref.valueType,
                  valueJson: pref.valueJson,
                  isDeleted: false,
                ),
              );
              routed = true;
            } catch (_) {
              // Capability-gated or otherwise unwritable here — restore the row
              // raw below rather than dropping it.
              routed = false;
            }
          }
          if (!routed) {
            await db.preferenceValuesDao.upsertAppValue(
              AppPreferenceValuesCompanion.insert(
                key: pref.key,
                valueType: pref.valueType,
                valueJson: Value(pref.valueJson),
                isDeleted: const Value(false),
              ),
            );
          }
          appPreferencesCreated++;
        }

        // 8. Import habits
        var habitsCreated = 0;
        final existingHabits = await habitRepository.getAllHabits();
        final existingHabitIds = existingHabits.map((h) => h.id).toSet();

        for (final h in export.habits) {
          // `getAllHabits()` excludes tombstones, so a since-deleted habit's
          // id is absent from existingHabitIds and slips past dedup. Its row
          // still exists as a tombstone, so the insert hits a primary-key
          // collision — and without this guard that aborts the ENTIRE import
          // transaction (the reported "habits error" blocking old-export
          // restores). Mirror the sleep/session sections: skip on collision.
          if (existingHabitIds.contains(h.id)) continue;
          try {
            await habitRepository.createHabit(
              Habit(
                id: h.id,
                name: h.name,
                description: h.description,
                icon: h.icon,
                colorHex: h.colorHex,
                isActive: h.isActive,
                createdAt: DateTime.parse(h.createdAt),
                modifiedAt: DateTime.parse(h.modifiedAt),
                frequency: HabitFrequency.values.firstWhere(
                  (f) => f.name == h.frequency,
                  orElse: () => HabitFrequency.daily,
                ),
                weeklyDays: h.weeklyDays != null
                    ? (jsonDecode(h.weeklyDays!) as List).cast<int>()
                    : null,
                intervalDays: h.intervalDays,
                reminderTime: h.reminderTime,
                notificationsEnabled: h.notificationsEnabled,
                notificationMessage: h.notificationMessage,
                assignedMemberId: h.assignedMemberId,
                onlyNotifyWhenFronting: h.onlyNotifyWhenFronting,
                isPrivate: h.isPrivate,
                currentStreak: h.currentStreak,
                bestStreak: h.bestStreak,
                totalCompletions: h.totalCompletions,
              ),
            );
          } catch (e) {
            if (isUniqueOrPrimaryKeyConstraintViolation(e)) {
              debugPrint(
                '[Import] Habit ${h.id} insert hit a unique-constraint '
                'collision past dedup (likely a tombstone); skipping.',
              );
              continue;
            }
            rethrow;
          }
          existingHabitIds.add(h.id);
          habitsCreated++;
        }

        // 9. Import habit completions
        var habitCompletionsCreated = 0;
        // Batch-load all existing completion IDs in one query.
        final allCompletions = await habitRepository.getAllCompletions();
        final existingCompletionIds = <String>{
          for (final c in allCompletions) c.id,
        };
        for (final c in export.habitCompletions) {
          if (existingCompletionIds.contains(c.id)) continue;

          try {
            await habitRepository.createCompletion(
              HabitCompletion(
                id: c.id,
                habitId: c.habitId,
                completedAt: DateTime.parse(c.completedAt),
                completedByMemberId: c.completedByMemberId,
                notes: c.notes,
                wasFronting: c.wasFronting,
                rating: c.rating,
                createdAt: DateTime.parse(c.createdAt),
                modifiedAt: DateTime.parse(c.modifiedAt),
              ),
            );
          } catch (e) {
            // Same tombstone-collision guard as the habit insert above: a
            // since-deleted completion id slips past the active-only dedup
            // and would otherwise abort the whole import.
            if (isUniqueOrPrimaryKeyConstraintViolation(e)) {
              debugPrint(
                '[Import] Habit completion ${c.id} insert hit a unique-'
                'constraint collision past dedup; skipping.',
              );
              continue;
            }
            rethrow;
          }
          existingCompletionIds.add(c.id);
          habitCompletionsCreated++;
        }

        // 10. Import PluralKit sync state
        if (export.pluralKitSyncState != null) {
          final pk = export.pluralKitSyncState!;
          final current = await pluralKitSyncDao.getSyncState();
          final existingId = current.systemId;
          if (existingId != null &&
              pk.systemId != null &&
              existingId != pk.systemId) {
            // Backup is from a different PluralKit system — skip to avoid overwriting
            // the current system's connection state with a foreign system ID.
            debugPrint(
              '[Import] Skipped PluralKit sync state: '
              'backup systemId (${pk.systemId}) != current ($existingId)',
            );
          } else {
            await pluralKitSyncDao.upsertSyncState(
              PluralKitSyncStateCompanion(
                id: const Value('pk_config'),
                systemId: Value(pk.systemId),
                isConnected: Value(pk.isConnected),
                lastSyncDate: Value(
                  pk.lastSyncDate != null
                      ? DateTime.parse(pk.lastSyncDate!)
                      : null,
                ),
                lastManualSyncDate: Value(
                  pk.lastManualSyncDate != null
                      ? DateTime.parse(pk.lastManualSyncDate!)
                      : null,
                ),
              ),
            );
          }
        }

        // 11. Import member groups
        var memberGroupsCreated = 0;
        final existingGroups = await memberGroupsRepository
            .watchAllGroups()
            .first;
        final existingGroupIds = existingGroups.map((g) => g.id).toSet();

        for (final g in export.memberGroups) {
          if (existingGroupIds.contains(g.id)) continue;
          await memberGroupsRepository.createGroup(
            MemberGroup(
              id: g.id,
              name: g.name,
              description: g.description,
              colorHex: g.colorHex,
              emoji: g.emoji,
              avatarImageData: g.avatarImageBytes,
              displayOrder: g.displayOrder,
              parentGroupId: g.parentGroupId,
              groupType: g.groupType,
              filterRules: g.filterRules,
              createdAt: DateTime.parse(g.createdAt),
              sortState: _memberGroupSortState(g),
            ),
          );
          memberGroupsCreated++;
        }

        // 12. Import member group entries
        var memberGroupEntriesCreated = 0;
        final existingEntries = await memberGroupsRepository
            .getAllGroupEntries();
        final existingEntryIds = existingEntries.map((e) => e.id).toSet();
        for (final e in export.memberGroupEntries) {
          if (existingEntryIds.contains(e.id)) continue;
          await memberGroupsRepository.addMemberToGroup(
            e.groupId,
            e.memberId,
            e.id,
          );
          memberGroupEntriesCreated++;
        }

        // 13. Import custom fields
        var customFieldsCreated = 0;
        final existingFields = await customFieldsRepository
            .watchAllFields()
            .first;
        final existingFieldIds = existingFields.map((f) => f.id).toSet();

        for (final f in export.customFields) {
          if (existingFieldIds.contains(f.id)) continue;

          // Preserve raw bytes when the codec can't produce a typed view
          // (malformed, non-object, or unknown future variant) so a re-export
          // from this device doesn't wipe forward-compat data.
          CustomFieldTypeConfig? typeConfig;
          String? unknownTypeConfigRaw;
          final rawConfig = f.typeConfigJson;
          if (rawConfig != null && rawConfig.isNotEmpty) {
            try {
              final decoded = jsonDecode(rawConfig);
              if (decoded is Map<String, dynamic>) {
                typeConfig = CustomFieldTypeConfigCodec.fromJson(decoded);
              } else {
                // Valid JSON but not an object → preserve raw.
                unknownTypeConfigRaw = rawConfig;
              }
            } catch (_) {
              // Codec rejected, or jsonDecode failed → preserve raw.
              unknownTypeConfigRaw = rawConfig;
            }
          }

          // Use the import bypass so a backup row whose parent_field_id
          // points at an invalid parent still imports. Without it,
          // _validateDepth on createField would throw inside the wrapping
          // db.transaction and roll back the whole restore.
          await customFieldsRepository.createFieldFromImport(
            CustomField(
              id: f.id,
              name: f.name,
              fieldType:
                  f.fieldType >= 0 &&
                      f.fieldType < CustomFieldType.values.length
                  ? CustomFieldType.values[f.fieldType]
                  : CustomFieldType.text,
              datePrecision:
                  f.datePrecision != null &&
                      f.datePrecision! >= 0 &&
                      f.datePrecision! < DatePrecision.values.length
                  ? DatePrecision.values[f.datePrecision!]
                  : null,
              displayOrder: f.displayOrder,
              createdAt: DateTime.parse(f.createdAt),
              fieldTypeId: f.fieldTypeId,
              parentFieldId: f.parentFieldId,
              typeConfig: typeConfig,
              unknownTypeConfigRaw: unknownTypeConfigRaw,
            ),
          );
          customFieldsCreated++;
        }

        // 14. Import custom field values
        var customFieldValuesCreated = 0;
        final existingValues = await customFieldsRepository.getAllValues();
        final existingValueKeys = existingValues
            .map((v) => '${v.customFieldId}:${v.memberId}')
            .toSet();
        for (final v in export.customFieldValues) {
          if (existingValueKeys.contains('${v.customFieldId}:${v.memberId}')) {
            continue;
          }
          await customFieldsRepository.upsertValue(
            CustomFieldValue(
              id: v.id,
              customFieldId: v.customFieldId,
              memberId: v.memberId,
              value: v.value,
            ),
          );
          customFieldValuesCreated++;
        }

        // 14b. Per-member profile preferences. Members and custom fields are
        // in place by now. Rows for a member that is not here are skipped.
        var memberProfilePreferencesCreated = 0;
        for (final pref in export.memberProfilePreferences) {
          final String id;
          try {
            id = PreferenceEntityId.memberProfile(pref.memberId, pref.key);
          } on Object {
            continue; // A key this build cannot store.
          }
          final repo = memberProfilePreferenceRepository;
          if (repo != null) {
            final written = await repo.restoreValue(
              memberId: pref.memberId,
              key: pref.key,
              valueType: pref.valueType,
              valueJson: pref.valueJson,
            );
            if (written) memberProfilePreferencesCreated++;
            continue;
          }
          if (!await db.preferenceValuesDao.memberExists(pref.memberId)) {
            continue;
          }
          await db.preferenceValuesDao.upsertMemberProfileValue(
            MemberProfilePreferenceValuesCompanion.insert(
              id: id,
              memberId: pref.memberId,
              key: pref.key,
              valueType: pref.valueType,
              valueJson: Value(pref.valueJson),
              isDeleted: const Value(false),
            ),
          );
          memberProfilePreferencesCreated++;
        }

        // 15. Import notes
        var notesCreated = 0;
        final existingNotes = await notesRepository.watchAllNotes().first;
        final existingNoteIds = existingNotes.map((n) => n.id).toSet();

        for (final n in export.notes) {
          if (existingNoteIds.contains(n.id)) continue;
          await notesRepository.createNote(
            Note(
              id: n.id,
              title: n.title,
              body: n.body,
              colorHex: n.colorHex,
              memberId: n.memberId,
              date: DateTime.parse(n.date),
              createdAt: DateTime.parse(n.createdAt),
              modifiedAt: DateTime.parse(n.modifiedAt),
            ),
          );
          notesCreated++;
        }

        // 16. Import front session comments.
        //
        // Restored comments attach to a physical fronting session row.
        // Current exports carry `sessionId` directly. Legacy rescue rows
        // may have changed ids during PK/SP/native fan-out or adjacent merge,
        // so resolve through `legacySessionParents` first.
        var frontSessionCommentsCreated = 0;
        final existingComments = await frontSessionCommentsRepository
            .getAllComments();
        final existingCommentIds = existingComments.map((c) => c.id).toSet();
        for (final c in export.frontSessionComments) {
          if (existingCommentIds.contains(c.id)) continue;
          final timestamp = DateTime.parse(c.timestamp);
          final createdAt = DateTime.parse(c.createdAt);
          final rawSessionId = c.sessionId?.trim();
          if (rawSessionId == null || rawSessionId.isEmpty) {
            if (c.isTimestampOnlyShape) {
              timestampOnlyFrontSessionCommentsDropped++;
            }
            continue;
          }
          final parent = legacySessionParents[rawSessionId];
          final sessionId = parent == null ? rawSessionId : parent.sessionId;
          if (sessionId == null || sessionId.isEmpty) {
            timestampOnlyFrontSessionCommentsDropped++;
            continue;
          }
          await frontSessionCommentsRepository.createComment(
            FrontSessionComment(
              id: c.id,
              sessionId: sessionId,
              body: c.body,
              timestamp: timestamp,
              createdAt: createdAt,
            ),
          );
          frontSessionCommentsCreated++;
        }

        // 17. Import conversation categories
        var conversationCategoriesCreated = 0;
        final existingCategories = await conversationCategoriesRepository
            .watchAll()
            .first;
        final existingCategoryIds = existingCategories.map((c) => c.id).toSet();

        for (final c in export.conversationCategories) {
          if (existingCategoryIds.contains(c.id)) continue;
          await conversationCategoriesRepository.create(
            ConversationCategory(
              id: c.id,
              name: c.name,
              displayOrder: c.displayOrder,
              createdAt: DateTime.parse(c.createdAt),
              modifiedAt: DateTime.parse(c.modifiedAt),
            ),
          );
          conversationCategoriesCreated++;
        }

        // 18. Import reminders
        var remindersCreated = 0;
        final existingReminders = await remindersRepository.watchAll().first;
        final existingReminderIds = existingReminders.map((r) => r.id).toSet();

        for (final r in export.reminders) {
          if (existingReminderIds.contains(r.id)) continue;
          await remindersRepository.create(
            Reminder(
              id: r.id,
              name: r.name,
              message: r.message,
              trigger:
                  r.trigger >= 0 && r.trigger < ReminderTrigger.values.length
                  ? ReminderTrigger.values[r.trigger]
                  : ReminderTrigger.scheduled,
              frequency: _reminderFrequencyFromExport(r),
              weeklyDays: _weeklyDaysFromExport(r.weeklyDays),
              intervalDays: r.intervalDays,
              timeOfDay: r.timeOfDay,
              delayHours: r.delayHours,
              targetMemberId: r.targetMemberId,
              isActive: r.isActive,
              createdAt: DateTime.parse(r.createdAt),
              modifiedAt: DateTime.parse(r.modifiedAt),
            ),
          );
          remindersCreated++;
        }

        // 19. Import friends
        var friendsCreated = 0;
        final existingFriends = await friendsRepository.watchAll().first;
        final existingFriendIds = existingFriends.map((f) => f.id).toSet();

        for (final f in export.friends) {
          if (existingFriendIds.contains(f.id)) continue;
          await friendsRepository.createFriend(
            FriendRecord(
              id: f.id,
              displayName: f.displayName,
              peerSharingId: f.peerSharingId,
              offeredScopes: f.offeredScopes,
              publicKeyHex: f.publicKeyHex,
              // Export intentionally omits sharedSecretHex to avoid plaintext
              // secrets in backups. Re-pairing is required after restore.
              sharedSecretHex: null,
              grantedScopes: f.grantedScopes,
              isVerified: f.isVerified,
              initId: f.initId,
              createdAt: DateTime.parse(f.createdAt),
              establishedAt: f.establishedAt != null
                  ? DateTime.parse(f.establishedAt!)
                  : null,
              lastSyncAt: f.lastSyncAt != null
                  ? DateTime.parse(f.lastSyncAt!)
                  : null,
            ),
          );
          friendsCreated++;
        }

        // 20. Import media attachment metadata
        var mediaAttachmentsCreated = 0;
        final existingMediaIds = (await db.mediaAttachmentsDao.getAll())
            .map((a) => a.id)
            .toSet();

        for (final a in export.mediaAttachments) {
          if (existingMediaIds.contains(a.id)) continue;
          await db.mediaAttachmentsDao.insertAttachment(
            MediaAttachmentsCompanion.insert(
              id: a.id,
              messageId: Value(a.messageId),
              memberId: Value(a.memberId),
              tag: Value(a.tag),
              mediaId: Value(a.mediaId),
              mediaType: Value(a.mediaType),
              encryptionKeyB64: Value(a.encryptionKeyB64),
              contentHash: Value(a.contentHash),
              plaintextHash: Value(a.plaintextHash),
              mimeType: Value(a.mimeType),
              sizeBytes: Value(a.sizeBytes),
              width: Value(a.width),
              height: Value(a.height),
              durationMs: Value(a.durationMs),
              blurhash: Value(a.blurhash),
              waveformB64: Value(a.waveformB64),
              thumbnailMediaId: Value(a.thumbnailMediaId),
              thumbnailContentHash: Value(a.thumbnailContentHash),
              thumbnailPlaintextHash: Value(a.thumbnailPlaintextHash),
              sourceUrl: Value(a.sourceUrl),
              previewUrl: Value(a.previewUrl),
              isDeleted: Value(a.isDeleted),
            ),
          );
          // The raw DAO insert bypasses DriftMediaAttachmentRepository's
          // paired syncRecordCreate, so without this emission peers receive the
          // imported message but never the attachment row carrying
          // mediaId/encryptionKeyB64/contentHash. Capture a create op built from
          // the shared field-map builder (byte-identical to a repository-created
          // row); the outer fence persists it to the outbox in-txn and drains it
          // post-commit. `isDeleted` carries the row's real state so an imported
          // tombstoned attachment propagates as a tombstone and can't resurrect
          // on a peer (mirroring the board-post path below).
          //
          // Every field below must mirror the inserted row EXACTLY, thumbnail
          // crypto material included: the model's `@Default('')` would otherwise
          // emit default-empty `thumbnail_content_hash`/`thumbnail_plaintext_hash`
          // while the local row keeps the real values. A peer that applied such
          // an op would persist `thumbnail_media_id` with no hashes — the shape
          // that blocks thumbnail healing (hydration skips empty hashes) and
          // makes a PluralPort export fabricate a dangling thumbnail asset.
          captured.add(
            CapturedSyncOp(
              'media_attachments',
              a.id,
              SyncRecordOpType.create,
              DriftMediaAttachmentRepository.attachmentFields(
                MediaAttachment(
                  id: a.id,
                  messageId: a.messageId,
                  memberId: a.memberId,
                  tag: a.tag,
                  mediaId: a.mediaId,
                  mediaType: a.mediaType,
                  encryptionKeyB64: a.encryptionKeyB64,
                  contentHash: a.contentHash,
                  plaintextHash: a.plaintextHash,
                  mimeType: a.mimeType,
                  sizeBytes: a.sizeBytes,
                  width: a.width,
                  height: a.height,
                  durationMs: a.durationMs,
                  blurhash: a.blurhash,
                  waveformB64: a.waveformB64,
                  thumbnailMediaId: a.thumbnailMediaId,
                  thumbnailContentHash: a.thumbnailContentHash,
                  thumbnailPlaintextHash: a.thumbnailPlaintextHash,
                  sourceUrl: a.sourceUrl,
                  previewUrl: a.previewUrl,
                  isDeleted: a.isDeleted,
                ),
                isDeleted: a.isDeleted,
              ),
            ),
          );
          mediaAttachmentsCreated++;
        }

        // 21. Import member board posts
        var memberBoardPostsCreated = 0;
        final existingBoardPosts = await db.select(db.memberBoardPosts).get();
        final existingBoardPostIds = {for (final p in existingBoardPosts) p.id};
        for (final p in export.memberBoardPosts) {
          if (existingBoardPostIds.contains(p.id)) continue;
          await db.memberBoardPostsDao.createPost(
            MemberBoardPostsCompanion(
              id: Value(p.id),
              targetMemberId: Value(p.targetMemberId),
              authorId: Value(p.authorId),
              audience: Value(p.audience),
              title: Value(p.title),
              body: Value(p.body),
              createdAt: Value(DateTime.parse(p.createdAt)),
              writtenAt: Value(DateTime.parse(p.writtenAt)),
              editedAt: Value(
                p.editedAt != null ? DateTime.parse(p.editedAt!) : null,
              ),
              isDeleted: Value(p.isDeleted),
            ),
          );
          // Same missing-emission gap as media above — the raw DAO insert
          // bypasses DriftMemberBoardPostsRepository's syncRecordCreate. Emit a
          // create op via the shared builder, which INCLUDES `is_deleted` so an
          // imported tombstoned post propagates as a tombstone (not a live row)
          // and can't resurrect on a peer.
          captured.add(
            CapturedSyncOp(
              'member_board_posts',
              p.id,
              SyncRecordOpType.create,
              DriftMemberBoardPostsRepository.postFields(
                MemberBoardPost(
                  id: p.id,
                  targetMemberId: p.targetMemberId,
                  authorId: p.authorId,
                  audience: p.audience,
                  title: p.title,
                  body: p.body,
                  createdAt: DateTime.parse(p.createdAt),
                  writtenAt: DateTime.parse(p.writtenAt),
                  editedAt: p.editedAt != null
                      ? DateTime.parse(p.editedAt!)
                      : null,
                  isDeleted: p.isDeleted,
                ),
              ),
            ),
          );
          memberBoardPostsCreated++;
          existingBoardPostIds.add(p.id);
        }

        await beforeCommit?.call();
        for (final archive in export.pluralPortArchives) {
          await PluralPortPreservation(db).retain(archive);
        }

        // Persist the captured emissions into the durable outbox INSIDE
        // this transaction so the imported data rows and their sync-op intents
        // commit atomically; the drainer dispatches them to the FFI strictly
        // after commit (triggered below). Gated on persisted credentials — a
        // never-paired device persists nothing (`bootstrapExistingData` seeds
        // field_versions at pairing).
        if (syncCredentialsPersisted.value) {
          await SyncRecordMixin.persistCapturedOpsToOutbox(db, captured);
        }

        return ImportResult(
          membersCreated: membersCreated,
          frontSessionsCreated: frontSessionsCreated,
          sleepSessionsCreated: sleepSessionsCreated,
          conversationsCreated: conversationsCreated,
          messagesCreated: messagesCreated,
          pollsCreated: pollsCreated,
          pollOptionsCreated: pollOptionsCreated,
          settingsUpdated: settingsUpdated,
          habitsCreated: habitsCreated,
          habitCompletionsCreated: habitCompletionsCreated,
          memberGroupsCreated: memberGroupsCreated,
          memberGroupEntriesCreated: memberGroupEntriesCreated,
          customFieldsCreated: customFieldsCreated,
          customFieldValuesCreated: customFieldValuesCreated,
          notesCreated: notesCreated,
          frontSessionCommentsCreated: frontSessionCommentsCreated,
          conversationCategoriesCreated: conversationCategoriesCreated,
          remindersCreated: remindersCreated,
          friendsCreated: friendsCreated,
          mediaAttachmentsCreated: mediaAttachmentsCreated,
          memberBoardPostsCreated: memberBoardPostsCreated,
          appPreferencesCreated: appPreferencesCreated,
          memberProfilePreferencesCreated: memberProfilePreferencesCreated,
          legacyPkShortIdsSkipped: legacyPkShortIdsSkipped,
          legacyCorruptCoFronterRows: List.unmodifiable(
            legacyCorruptCoFronterRows,
          ),
          unknownSentinelCreated: unknownSentinelCreated,
          legacyClampedCommentsCount: legacyClampedCommentsCount,
          legacySpIdPreservedCount: legacySpIdPreservedCount,
          timestampOnlyFrontSessionCommentsDropped:
              timestampOnlyFrontSessionCommentsDropped,
        );
      }, captured.add);
    } catch (e) {
      // Transaction failed — delete temp media files to avoid orphans
      if (mediaDir != null) await _cleanupTempMedia(mediaBlobs, mediaDir);
      rethrow;
    }

    // Atomically rename temp media files to final paths after DB commit
    if (mediaDir != null) await _finalizeMedia(mediaBlobs, mediaDir);

    // Final-state sync emission for the rescue/import path.
    //
    // The fronting-session import + adjacent-merge pass ran under
    // `SyncRecordMixin.suppress`, so no Rust pending_ops were emitted
    // during the transaction body for the touched ids. Now that the
    // transaction has committed and Drift has the final shape, walk
    // each id once and emit a single `syncRecordCreate` per surviving
    // row. Merge-deleted (soft-deleted) rows are intentionally
    // skipped: the merge collapsed them into an earlier row whose
    // create op above already carries the merged data.
    //
    // We re-fetch through the repository's DAO (rather than caching
    // domain models in the transaction closure) so the emitted field
    // map reflects the post-merge state — `endTime` for the survivor
    // row may have been updated by the merge to absorb the deleted
    // row's end. The deterministic ids from
    // `fronting_namespaces.dart` make these emissions convergent
    // across paired devices: peers that already imported the same
    // file independently produce identical (id, fields) pairs and
    // CRDT field-LWW reconciles boundaries via HLC ordering.
    if (rescueTouchedSessionIds.isNotEmpty) {
      // The repository concrete type owns the field-map encoding, so
      // route through it rather than reaching into the DAO directly.
      // `frontingSessionRepository` is always the Drift-backed
      // implementation in production wiring (see
      // `migration_providers.dart`); test seams that pass a fake should
      // also pass a `DriftFrontingSessionRepository` since the rescue
      // path requires the DAO + sync handle.
      final concrete =
          frontingSessionRepository as DriftFrontingSessionRepository;
      for (final id in rescueTouchedSessionIds) {
        await concrete.emitFinalStateCreateIfSurviving(id);
      }
    }

    // Post-commit drain: the transaction committed atomically with the
    // outbox rows persisted above, so dispatching now (or on any later
    // boot/resume/catch-up/backoff trigger if the engine is momentarily
    // unconfigured) can never run an FFI call before the data committed. Fired
    // after the media finalize and the fronting emit pass so the restore lands
    // as one coherent burst. The drainer owns failure/retry/quarantine.
    //
    // `syncCredentialsPersisted.value` is re-read here on purpose (the in-txn
    // persist gate above read it too): a true->false flip between the two
    // leaves rows durably enqueued for a later boot/health drain, a false->true
    // flip leaves nothing to drain — both safe, so don't cache it as a stale
    // captured boolean.
    if (syncCredentialsPersisted.value && captured.isNotEmpty) {
      await triggerOutboxDrain(db, syncCurrentHandle.value);
    }

    return result;
  }

  Future<Directory> _mediaDirectory() async {
    final appSupport = await _appSupportDirectoryProvider();
    final dir = Directory('${appSupport.path}/prism_media');
    await dir.create(recursive: true);
    return dir;
  }

  Future<void> _writeMediaToTemp(
    List<({String mediaId, Uint8List blob})> blobs,
    Directory mediaDir,
  ) async {
    for (final entry in blobs) {
      if (!_uuidRegex.hasMatch(entry.mediaId)) {
        throw FormatException('Invalid media ID: ${entry.mediaId}');
      }
      final tmp = File('${mediaDir.path}/${entry.mediaId}.enc.tmp');
      await tmp.writeAsBytes(entry.blob);
    }
  }

  Future<void> _finalizeMedia(
    List<({String mediaId, Uint8List blob})> blobs,
    Directory mediaDir,
  ) async {
    for (final entry in blobs) {
      final tmp = File('${mediaDir.path}/${entry.mediaId}.enc.tmp');
      await tmp.rename('${mediaDir.path}/${entry.mediaId}.enc');
    }
  }

  Future<void> _cleanupTempMedia(
    List<({String mediaId, Uint8List blob})> blobs,
    Directory mediaDir,
  ) async {
    for (final entry in blobs) {
      try {
        final tmp = File('${mediaDir.path}/${entry.mediaId}.enc.tmp');
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
    }
  }

  /// Resolve a PK member full UUID to the local Prism member id by
  /// scanning the members table. Used by the PRISM1 rescue importer
  /// (§4.7) to populate `member_id` on the per-member fan-out rows and
  /// select the first resolved PK row as the parent for legacy comments.
  ///
  /// Includes soft-deleted tombstones: the rescue file's intent is
  /// "re-create everything that existed," so a row whose `headmateId`
  /// points at a member the user has since deleted should still resolve
  /// to that member's pluralkit uuid (the API will produce the same
  /// (switch, member) id, and field-LWW honors the user's tombstone).
  /// Filtering tombstones here would silently lose PK history (review
  /// finding #10).
  ///
  /// Returns null when no local member matches — the rescue path
  /// counts that as a skip rather than crashing.
  Future<String?> _localMemberIdForPkUuid(String? pkUuid) async {
    if (pkUuid == null || pkUuid.isEmpty) return null;
    final allMembers = await db.membersDao.getAllMembersIncludingDeleted();
    for (final m in allMembers) {
      if (m.pluralkitUuid == pkUuid) return m.id;
    }
    return null;
  }

  /// Reverse of [_localMemberIdForPkUuid] — returns the local member's
  /// `pluralkit_uuid` (the FULL UUID, not the 5-char `pluralkit_id`
  /// short id) given its local Prism member id. Used by the rescue
  /// importer's empty-`pkMemberIdsJson` fallback (§4.7) to derive the
  /// canonical (switch, member) id that the live PK API importer would
  /// produce — without it, the rescue and API legs land on different
  /// ids and lose the field-LWW boundary correction.
  ///
  /// Includes soft-deleted tombstones (review finding #10): see
  /// [_localMemberIdForPkUuid] for the rationale. The two helpers must
  /// share a tombstone policy so the same headmate id resolves the same
  /// way through both directions.
  Future<String?> _pkUuidForLocalMemberId(String localId) async {
    if (localId.isEmpty) return null;
    final allMembers = await db.membersDao.getAllMembersIncludingDeleted();
    for (final m in allMembers) {
      if (m.id == localId) {
        final uuid = m.pluralkitUuid;
        return (uuid == null || uuid.isEmpty) ? null : uuid;
      }
    }
    return null;
  }

  Future<String?> _resolveFinalLegacyCommentSession(
    _LegacyParentInfo parent,
  ) async {
    final memberId = parent.memberId;
    if (memberId == null || memberId.isEmpty) return parent.sessionId;
    final sessionId = parent.sessionId;
    if (sessionId != null && sessionId.isNotEmpty) {
      final current = await db
          .customSelect(
            'SELECT id FROM fronting_sessions '
            'WHERE id = ? AND is_deleted = 0 LIMIT 1',
            variables: [Variable.withString(sessionId)],
          )
          .getSingleOrNull();
      if (current != null) return sessionId;
    }

    final variables = <Variable>[
      Variable.withString(memberId),
      Variable.withDateTime(parent.startTime),
    ];
    final end = parent.endTime;
    final endPredicate = end == null
        ? 'end_time IS NULL'
        : 'end_time IS NOT NULL AND end_time >= ?';
    if (end != null) {
      variables.add(Variable.withDateTime(end));
    }

    final row = await db
        .customSelect(
          'SELECT id FROM fronting_sessions '
          'WHERE is_deleted = 0 '
          'AND session_type = 0 '
          'AND member_id = ? '
          'AND start_time <= ? '
          'AND $endPredicate '
          'ORDER BY start_time DESC '
          'LIMIT 1',
          variables: variables,
        )
        .getSingleOrNull();
    return row?.read<String>('id') ?? sessionId;
  }
}

GroupSortState _memberGroupSortState(V1MemberGroup group) {
  final raw = group.sortState;
  if (raw == null) return GroupSortState.manualEmpty;
  try {
    return GroupSortState.fromJson(raw);
  } catch (_) {
    final rawMode = raw['mode'];
    final rawOrder = raw['manualOrder'] ?? raw['order'];
    final mode = rawMode is String
        ? GroupSortMode.values.firstWhere(
            (m) => m.name == rawMode,
            orElse: () => GroupSortMode.manual,
          )
        : GroupSortMode.fromInt(rawMode is int ? rawMode : null);
    return GroupSortState(
      mode: mode,
      manualOrder: rawOrder is List
          ? rawOrder.whereType<String>().toList()
          : const [],
    );
  }
}

/// Legacy-shape parent-session info captured during the fronting-session
/// rescue pass and consumed by the comments rescue pass to resolve old
/// session ids to final physical parent session ids.
///
/// Populated for every legacy session row regardless of its rescue
/// disposition (PK fan-out, SP 1:1, native primary, native co-fronter,
/// orphan sentinel) so the comment join can find a parent. For PK rescue
/// rows, `sessionId` is the first resolved per-member PK row.
///
/// `startTime` and `endTime` are retained so after the adjacent-merge pass we
/// can find the surviving row if the originally selected parent was merged
/// away before comments are imported.
class _LegacyParentInfo {
  const _LegacyParentInfo({
    this.sessionId,
    this.memberId,
    required this.startTime,
    this.endTime,
  });
  final String? sessionId;
  final String? memberId;
  final DateTime startTime;
  final DateTime? endTime;

  _LegacyParentInfo copyWith({String? sessionId}) => _LegacyParentInfo(
    sessionId: sessionId ?? this.sessionId,
    memberId: memberId,
    startTime: startTime,
    endTime: endTime,
  );
}

/// Structured dedup key for the (PK switch UUID, local member id) pair
/// used by the rescue importer's `existingPkPairs` set.
///
/// Replaces the previous `'$pluralkitUuid|$memberId'` string-concat
/// scheme which was vulnerable to delimiter-collision in member ids
/// containing `'|'` (review finding #44 — the dedup key is also used
/// for cross-row collision detection, where a false collision skips
/// a legitimate rescue write). A real value type with explicit
/// equality also makes the null-`memberId` case unambiguous: a missing
/// local member id is not the same as the literal string `''`.
@immutable
class PkSessionMemberKey {
  const PkSessionMemberKey({
    required this.pluralkitUuid,
    required this.localMemberId,
  });

  final String pluralkitUuid;
  final String? localMemberId;

  @override
  bool operator ==(Object other) =>
      other is PkSessionMemberKey &&
      other.pluralkitUuid == pluralkitUuid &&
      other.localMemberId == localMemberId;

  @override
  int get hashCode => Object.hash(pluralkitUuid, localMemberId);

  @override
  String toString() =>
      'PkSessionMemberKey(pluralkitUuid: $pluralkitUuid, '
      'localMemberId: $localMemberId)';
}
