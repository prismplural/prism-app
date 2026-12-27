import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_plurality/core/database/app_database.dart'
    hide Conversation, FrontingSession, Habit, HabitCompletion, Member;
import 'package:prism_plurality/data/repositories/drift_chat_message_repository.dart';
import 'package:prism_plurality/data/repositories/drift_conversation_repository.dart';
import 'package:prism_plurality/data/repositories/drift_fronting_session_repository.dart';
import 'package:prism_plurality/data/repositories/drift_app_preference_repository.dart';
import 'package:prism_plurality/data/repositories/drift_habit_repository.dart';
import 'package:prism_plurality/data/repositories/drift_member_profile_preference_repository.dart';
import 'package:prism_plurality/features/members/providers/custom_field_group_profile_preferences.dart';
import 'package:prism_plurality/domain/preferences/preference_registry.dart';
import 'package:prism_plurality/data/repositories/drift_member_repository.dart';
import 'package:prism_plurality/data/repositories/drift_poll_repository.dart';
import 'package:prism_plurality/data/repositories/drift_system_settings_repository.dart';
import 'package:prism_plurality/data/repositories/drift_member_groups_repository.dart';
import 'package:prism_plurality/data/repositories/drift_custom_fields_repository.dart';
import 'package:prism_plurality/data/repositories/drift_notes_repository.dart';
import 'package:prism_plurality/data/repositories/drift_front_session_comments_repository.dart';
import 'package:prism_plurality/data/repositories/drift_conversation_categories_repository.dart';
import 'package:prism_plurality/data/repositories/drift_reminders_repository.dart';
import 'package:prism_plurality/data/repositories/drift_friends_repository.dart';
import 'package:prism_plurality/domain/models/conversation.dart';
import 'package:prism_plurality/domain/models/chat_message.dart' as domain;
import 'package:prism_plurality/domain/models/poll.dart' as domain;
import 'package:prism_plurality/domain/models/poll_option.dart' as domain;
import 'package:prism_plurality/domain/models/poll_vote.dart' as domain;
import 'package:prism_plurality/domain/models/custom_field.dart';
import 'package:prism_plurality/domain/models/custom_field_value.dart';
import 'package:prism_plurality/domain/models/front_session_comment.dart';
import 'package:prism_plurality/domain/models/fronting_session.dart';
import 'package:prism_plurality/domain/models/group_sort_mode.dart';
import 'package:prism_plurality/domain/models/group_sort_state.dart';
import 'package:prism_plurality/domain/models/habit.dart';
import 'package:prism_plurality/domain/models/habit_completion.dart';
import 'package:prism_plurality/domain/models/member.dart';
import 'package:prism_plurality/domain/models/member_group.dart';
import 'package:prism_plurality/domain/models/reminder.dart';
import 'package:prism_plurality/domain/models/system_settings.dart';
import 'package:prism_plurality/domain/repositories/habit_repository.dart';
import 'package:prism_plurality/domain/repositories/system_settings_repository.dart';
import 'package:prism_plurality/features/data_management/models/export_models.dart';
import 'package:prism_plurality/features/data_management/services/data_export_service.dart';
import 'package:prism_plurality/features/data_management/services/data_import_service.dart';
import 'package:prism_plurality/features/migration/services/sp_mapper.dart';
import 'package:prism_plurality/features/migration/services/sp_parser.dart';

AppDatabase _makeDb() => AppDatabase(NativeDatabase.memory());

DataExportService _makeExport(AppDatabase db) => DataExportService(
  db: db,
  memberRepository: DriftMemberRepository(db.membersDao, null),
  frontingSessionRepository: DriftFrontingSessionRepository(
    db.frontingSessionsDao,
    null,
  ),
  conversationRepository: DriftConversationRepository(
    db.conversationsDao,
    null,
  ),
  chatMessageRepository: DriftChatMessageRepository(db.chatMessagesDao, null),
  pollRepository: DriftPollRepository(
    db.pollsDao,
    db.pollOptionsDao,
    db.pollVotesDao,
    null,
  ),
  systemSettingsRepository: DriftSystemSettingsRepository(
    db.systemSettingsDao,
    null,
  ),
  habitRepository: DriftHabitRepository(db.habitsDao, null),
  pluralKitSyncDao: db.pluralKitSyncDao,
  memberGroupsRepository: DriftMemberGroupsRepository(db.memberGroupsDao, null),
  customFieldsRepository: DriftCustomFieldsRepository(db.customFieldsDao, null),
  notesRepository: DriftNotesRepository(db.notesDao, null),
  frontSessionCommentsRepository: DriftFrontSessionCommentsRepository(
    db.frontSessionCommentsDao,
    null,
  ),
  conversationCategoriesRepository: DriftConversationCategoriesRepository(
    db.conversationCategoriesDao,
    null,
  ),
  remindersRepository: DriftRemindersRepository(db.remindersDao, null),
  friendsRepository: DriftFriendsRepository(db.friendsDao, null),
  mediaAttachmentsDao: db.mediaAttachmentsDao,
);

DataImportService _makeImport(AppDatabase db) => DataImportService(
  db: db,
  memberRepository: DriftMemberRepository(db.membersDao, null),
  frontingSessionRepository: DriftFrontingSessionRepository(
    db.frontingSessionsDao,
    null,
  ),
  conversationRepository: DriftConversationRepository(
    db.conversationsDao,
    null,
  ),
  chatMessageRepository: DriftChatMessageRepository(db.chatMessagesDao, null),
  pollRepository: DriftPollRepository(
    db.pollsDao,
    db.pollOptionsDao,
    db.pollVotesDao,
    null,
  ),
  systemSettingsRepository: DriftSystemSettingsRepository(
    db.systemSettingsDao,
    null,
  ),
  habitRepository: DriftHabitRepository(db.habitsDao, null),
  pluralKitSyncDao: db.pluralKitSyncDao,
  memberGroupsRepository: DriftMemberGroupsRepository(db.memberGroupsDao, null),
  customFieldsRepository: DriftCustomFieldsRepository(db.customFieldsDao, null),
  notesRepository: DriftNotesRepository(db.notesDao, null),
  frontSessionCommentsRepository: DriftFrontSessionCommentsRepository(
    db.frontSessionCommentsDao,
    null,
  ),
  conversationCategoriesRepository: DriftConversationCategoriesRepository(
    db.conversationCategoriesDao,
    null,
  ),
  remindersRepository: DriftRemindersRepository(db.remindersDao, null),
  friendsRepository: DriftFriendsRepository(db.friendsDao, null),
  appPreferenceRepository: DriftAppPreferenceRepository(
    db.preferenceValuesDao,
    null,
  ),
  memberProfilePreferenceRepository: DriftMemberProfilePreferenceRepository(
    db.preferenceValuesDao,
    null,
  ),
);

/// Serialize a [V1Export] to JSON string and back through [DataImportService].
Future<ImportResult> _roundtrip(
  DataExportService exportSvc,
  DataImportService importSvc,
) async {
  final export = await exportSvc.buildExport();
  final jsonStr = const JsonEncoder().convert(export.toJson());
  return importSvc.importData(jsonStr);
}

void main() {
  group('V3 export/import roundtrip', () {
    late bool previousMultipleDbWarningSetting;
    late AppDatabase sourceDb;
    late AppDatabase targetDb;
    late DataExportService exportService;
    late DataImportService importService;
    late HabitRepository sourceHabitRepo;
    late SystemSettingsRepository sourceSettingsRepo;

    setUpAll(() {
      previousMultipleDbWarningSetting =
          drift.driftRuntimeOptions.dontWarnAboutMultipleDatabases;
      // These tests intentionally keep isolated source and target in-memory
      // databases open at the same time to verify export/import roundtrips.
      drift.driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    });

    tearDownAll(() {
      drift.driftRuntimeOptions.dontWarnAboutMultipleDatabases =
          previousMultipleDbWarningSetting;
    });

    setUp(() {
      sourceDb = _makeDb();
      targetDb = _makeDb();
      exportService = _makeExport(sourceDb);
      importService = _makeImport(targetDb);
      sourceHabitRepo = DriftHabitRepository(sourceDb.habitsDao, null);
      sourceSettingsRepo = DriftSystemSettingsRepository(
        sourceDb.systemSettingsDao,
        null,
      );
    });

    tearDown(() async {
      await sourceDb.close();
      await targetDb.close();
    });

    test('multiline pronouns survive export JSON and import', () async {
      const pronouns =
          'elle / accord féminin\nshe / her\n[terms](https://example.com)';
      await exportService.memberRepository.createMember(
        Member(
          id: 'pronouns-member',
          name: 'Alice',
          pronouns: pronouns,
          createdAt: DateTime.utc(2026, 1, 15),
        ),
      );

      final result = await _roundtrip(exportService, importService);
      expect(result.membersCreated, 1);
      final restored = await importService.memberRepository.getMemberById(
        'pronouns-member',
      );
      expect(restored, isNotNull);
      expect(restored!.pronouns, pronouns);
    });

    test('everyone-group conversations survive export -> import', () async {
      final now = DateTime(2026, 1, 15, 10, 0, 0).toUtc();
      await exportService.conversationRepository.createConversation(
        Conversation(
          id: 'everyone-1',
          createdAt: now,
          lastActivityAt: now,
          title: 'Everyone',
          creatorId: 'alice',
          participantIds: const ['alice'],
          includesAllMembers: true,
        ),
      );

      final result = await _roundtrip(exportService, importService);

      expect(result.conversationsCreated, 1);
      final conversations = await importService.conversationRepository
          .getAllConversations();
      expect(conversations, hasLength(1));
      expect(conversations.single.includesAllMembers, isTrue);
    });

    test(
      'backup omits deleted conversations and their messages and media',
      () async {
        final now = DateTime.utc(2026, 1, 15);
        for (final id in ['live', 'archived', 'deleted']) {
          await exportService.conversationRepository.createConversation(
            Conversation(
              id: id,
              title: id,
              createdAt: now,
              lastActivityAt: now,
              archivedForEveryone: id == 'archived',
            ),
          );
          await exportService.chatMessageRepository.createMessage(
            domain.ChatMessage(
              id: '$id-message',
              content: '$id content',
              timestamp: now,
              conversationId: id,
            ),
          );
          await sourceDb.mediaAttachmentsDao.insertAttachment(
            MediaAttachmentsCompanion.insert(
              id: '$id-media',
              messageId: drift.Value('$id-message'),
            ),
          );
        }
        await exportService.chatMessageRepository.createMessage(
          domain.ChatMessage(
            id: 'deleted-message-in-live-chat',
            content: 'removed content',
            timestamp: now,
            conversationId: 'live',
          ),
        );
        await exportService.chatMessageRepository.deleteMessage(
          'deleted-message-in-live-chat',
        );
        await exportService.conversationRepository.deleteConversation(
          'deleted',
        );
        await sourceDb.mediaAttachmentsDao.insertAttachment(
          MediaAttachmentsCompanion.insert(
            id: 'member-media',
            memberId: const drift.Value('member'),
          ),
        );
        await sourceDb.mediaAttachmentsDao.insertAttachment(
          MediaAttachmentsCompanion.insert(
            id: 'library-media',
            tag: const drift.Value('library'),
          ),
        );

        final backup = await exportService.buildExport();
        expect(
          backup.conversations.map((c) => c.id),
          unorderedEquals(['live', 'archived']),
        );
        expect(
          backup.messages.map((m) => m.id),
          unorderedEquals(['live-message', 'archived-message']),
        );
        expect(
          backup.mediaAttachments.map((a) => a.id),
          unorderedEquals([
            'live-media',
            'archived-media',
            'member-media',
            'library-media',
          ]),
        );
        final result = await importService.importData(
          jsonEncode(backup.toJson()),
        );
        expect(result.messagesCreated, 2);
        expect(
          (await targetDb.select(targetDb.chatMessages).get()).map((m) => m.id),
          unorderedEquals(['live-message', 'archived-message']),
        );
        expect(
          (await targetDb.conversationsDao.getConversationById(
            'archived',
          ))!.archivedForEveryone,
          isTrue,
        );
        expect(
          (await sourceDb.conversationsDao.getConversationById(
            'deleted',
          ))!.isDeleted,
          isTrue,
        );
        expect(
          (await sourceDb.chatMessagesDao.getMessageById(
            'deleted-message',
          ))!.isDeleted,
          isFalse,
        );
        expect(
          await sourceDb.mediaAttachmentsDao.getById('deleted-media'),
          isNotNull,
        );
      },
    );

    test(
      'backup preserves messages whose parent is missing rather than deleted',
      () async {
        await exportService.chatMessageRepository.createMessage(
          domain.ChatMessage(
            id: 'pending-parent-message',
            content: 'Synthetic partial sync content',
            timestamp: DateTime.utc(2026, 1, 15),
            conversationId: 'pending-parent',
          ),
        );
        await sourceDb.mediaAttachmentsDao.insertAttachment(
          MediaAttachmentsCompanion.insert(
            id: 'pending-parent-media',
            messageId: const drift.Value('pending-parent-message'),
          ),
        );
        final backup = await exportService.buildExport();
        expect(backup.messages.single.id, 'pending-parent-message');
        expect(backup.mediaAttachments.single.id, 'pending-parent-media');
        await importService.importData(jsonEncode(backup.toJson()));
        expect(
          await targetDb.chatMessagesDao.getMessageById(
            'pending-parent-message',
          ),
          isNotNull,
        );
        expect(
          await targetDb.mediaAttachmentsDao.getById('pending-parent-media'),
          isNotNull,
        );
      },
    );

    test(
      'Simply Plural poll creation date survives backup roundtrip',
      () async {
        final importedAt = DateTime.utc(2026, 10, 2);
        final data = SpParser.parse(
          jsonEncode({
            'polls': [
              {
                '_id': '6553f1000000000000000000',
                'name': 'Historical question',
              },
            ],
          }),
        );
        final poll = SpMapper(now: () => importedAt).mapAll(data).polls.single;
        await exportService.pollRepository.createPoll(poll);

        final backup = await exportService.buildExport();
        await importService.importData(jsonEncode(backup.toJson()));

        final restored = await targetDb.pollsDao.getPollById(poll.id);
        expect(
          restored!.createdAt.toUtc(),
          DateTime.utc(2023, 11, 14, 22, 13, 20),
        );
      },
    );

    for (final repeatVote in [false, true]) {
      test(
        'freeform poll backup roundtrip with repeated vote: $repeatVote',
        () async {
          final now = DateTime.utc(2026, 1, 15);
          await exportService.pollRepository.createPoll(
            domain.Poll(
              id: 'poll',
              question: 'Synthetic question',
              createdAt: now,
            ),
          );
          for (final id in ['first', 'second']) {
            await exportService.pollRepository.createOption(
              domain.PollOption(id: id, text: id, isOtherOption: true),
              'poll',
            );
            await exportService.pollRepository.castVote(
              domain.PollVote(
                id: '$id-vote',
                memberId: 'member',
                votedAt: now,
                responseText: '$id response',
              ),
              id,
            );
          }
          final backup = (await exportService.buildExport()).toJson();
          final options = backup['pollOptions'] as List;
          expect(options, hasLength(2));
          final firstVotes = options[0]['votes'] as List;
          final secondVotes = options[1]['votes'] as List;
          expect(firstVotes, hasLength(1));
          expect(secondVotes, hasLength(1));
          if (repeatVote) {
            firstVotes.add(Map<String, dynamic>.from(firstVotes.first as Map));
            secondVotes.insert(
              0,
              Map<String, dynamic>.from(firstVotes.first as Map),
            );
          }
          final result = await importService.importData(jsonEncode(backup));
          expect(result.pollsCreated, 1);
          expect(result.pollOptionsCreated, 2);
          final restored = await targetDb.pollVotesDao.getAllVotes();
          expect(restored, hasLength(2));
          expect(
            restored.map((v) => v.responseText),
            unorderedEquals(['first response', 'second response']),
          );
          expect(
            restored.singleWhere((v) => v.id == 'first-vote').pollOptionId,
            'first',
          );
          expect(
            restored.singleWhere((v) => v.id == 'second-vote').pollOptionId,
            'second',
          );
          await importService.importData(jsonEncode(backup));
          expect(await targetDb.pollVotesDao.getAllVotes(), hasLength(2));
        },
      );
    }

    test('app preferences survive export → import', () async {
      // The nav-bar "full labels when expanded" choice lives in the key-value
      // preferences table, not a system_settings column, so it has to ride the
      // backup file as its own section to survive a fresh import.
      final sourcePrefs = DriftAppPreferenceRepository(
        sourceDb.preferenceValuesDao,
        null,
      );
      await sourcePrefs.set(navBarExpandedLabelsFullPreference, true);

      final export = await exportService.buildExport();
      final jsonStr = const JsonEncoder().convert(export.toJson());
      final preview = importService.parsePreview(jsonStr);
      expect(preview.appPreferences, 1);

      final result = await importService.importData(jsonStr);
      expect(result.appPreferencesCreated, 1);
      expect(result.totalRecordsCreated, preview.totalRecords);

      final targetPrefs = DriftAppPreferenceRepository(
        targetDb.preferenceValuesDao,
        null,
      );
      expect(await targetPrefs.get(navBarExpandedLabelsFullPreference), isTrue);
    });

    test('member profile preferences survive export → import', () async {
      await exportService.memberRepository.createMember(
        Member(
          id: 'pref-member',
          name: 'Alice',
          createdAt: DateTime.utc(2026, 1, 15),
        ),
      );
      final definition = customFieldGroupCollapsedPreference('group-1');
      await DriftMemberProfilePreferenceRepository(
        sourceDb.preferenceValuesDao,
        null,
      ).set('pref-member', definition, true);

      final export = await exportService.buildExport();
      final json = export.toJson();
      // A row for a member the backup does not contain must be skipped, not
      // abort the import.
      (json['memberProfilePreferences'] as List).add({
        'memberId': 'missing-member',
        'key': definition.key,
        'valueType': 'bool',
        'valueJson': 'true',
      });
      final jsonStr = const JsonEncoder().convert(json);
      expect(importService.parsePreview(jsonStr).memberProfilePreferences, 2);

      final result = await importService.importData(jsonStr);
      expect(result.memberProfilePreferencesCreated, 1);

      final target = DriftMemberProfilePreferenceRepository(
        targetDb.preferenceValuesDao,
        null,
      );
      expect(await target.get('pref-member', definition), isTrue);
      expect(await target.get('missing-member', definition), isFalse);
    });

    test('a backup without member profile preferences still imports', () async {
      final json = (await exportService.buildExport()).toJson();
      expect(json.containsKey('memberProfilePreferences'), isFalse);
      final result = await importService.importData(
        const JsonEncoder().convert(json),
      );
      expect(result.memberProfilePreferencesCreated, 0);
    });

    test('habits and completions survive export → import', () async {
      // Arrange: create a habit and two completions in the source DB
      final now = DateTime(2026, 1, 15, 10, 0, 0).toUtc();
      final habit = Habit(
        id: 'habit-1',
        name: 'Morning Walk',
        description: 'Walk for 30 minutes',
        icon: '🚶',
        colorHex: '#FF5733',
        isActive: true,
        createdAt: now,
        modifiedAt: now,
        frequency: HabitFrequency.daily,
        weeklyDays: [1, 3, 5],
        reminderTime: '08:00',
        notificationsEnabled: true,
        notificationMessage: 'Time to walk!',
        assignedMemberId: 'member-1',
        onlyNotifyWhenFronting: true,
        isPrivate: false,
        currentStreak: 5,
        bestStreak: 10,
        totalCompletions: 42,
      );
      await sourceHabitRepo.createHabit(habit);

      final completion1 = HabitCompletion(
        id: 'completion-1',
        habitId: 'habit-1',
        completedAt: now,
        completedByMemberId: 'member-1',
        notes: 'Felt great!',
        wasFronting: true,
        rating: 5,
        createdAt: now,
        modifiedAt: now,
      );
      final completion2 = HabitCompletion(
        id: 'completion-2',
        habitId: 'habit-1',
        completedAt: now.subtract(const Duration(days: 1)),
        completedByMemberId: null,
        notes: null,
        wasFronting: false,
        rating: null,
        createdAt: now.subtract(const Duration(days: 1)),
        modifiedAt: now.subtract(const Duration(days: 1)),
      );
      await sourceHabitRepo.createCompletion(completion1);
      await sourceHabitRepo.createCompletion(completion2);

      // Act
      final result = await _roundtrip(exportService, importService);

      // Assert: import succeeded

      expect(result.habitsCreated, 1);
      expect(result.habitCompletionsCreated, 2);

      // Assert: habit fields restored correctly
      final targetHabitRepo = DriftHabitRepository(targetDb.habitsDao, null);
      final importedHabits = await targetHabitRepo.getAllHabits();
      expect(importedHabits, hasLength(1));
      final importedHabit = importedHabits.single;
      expect(importedHabit.id, habit.id);
      expect(importedHabit.name, habit.name);
      expect(importedHabit.description, habit.description);
      expect(importedHabit.icon, habit.icon);
      expect(importedHabit.colorHex, habit.colorHex);
      expect(importedHabit.isActive, habit.isActive);
      expect(importedHabit.frequency, habit.frequency);
      expect(importedHabit.weeklyDays, habit.weeklyDays);
      expect(importedHabit.reminderTime, habit.reminderTime);
      expect(importedHabit.notificationsEnabled, habit.notificationsEnabled);
      expect(importedHabit.notificationMessage, habit.notificationMessage);
      expect(importedHabit.assignedMemberId, habit.assignedMemberId);
      expect(
        importedHabit.onlyNotifyWhenFronting,
        habit.onlyNotifyWhenFronting,
      );
      expect(importedHabit.isPrivate, habit.isPrivate);
      expect(importedHabit.currentStreak, habit.currentStreak);
      expect(importedHabit.bestStreak, habit.bestStreak);
      expect(importedHabit.totalCompletions, habit.totalCompletions);

      // Assert: completions restored
      final importedCompletions = await targetHabitRepo.getCompletionsForHabit(
        'habit-1',
      );
      expect(importedCompletions, hasLength(2));

      final c1 = importedCompletions.firstWhere((c) => c.id == 'completion-1');
      expect(c1.habitId, 'habit-1');
      expect(c1.completedByMemberId, 'member-1');
      expect(c1.notes, 'Felt great!');
      expect(c1.wasFronting, true);
      expect(c1.rating, 5);

      final c2 = importedCompletions.firstWhere((c) => c.id == 'completion-2');
      expect(c2.completedByMemberId, isNull);
      expect(c2.notes, isNull);
      expect(c2.wasFronting, false);
      expect(c2.rating, isNull);
    });

    test('current SystemSettings fields survive roundtrip', () async {
      final backfilledAt = DateTime.utc(2026, 4, 15, 12, 30);
      await sourceSettingsRepo.getSettings();
      await sourceSettingsRepo.updateSettings(
        SystemSettings(
          systemName: 'Test System',
          sharingId: 'share-1',
          themeBrightness: ThemeBrightness.dark,
          themeStyle: ThemeStyle.oled,
          cornerStyle: CornerStyle.angular,
          paletteSource: PaletteSource.device,
          paletteSeedColorHex: '#abcdef',
          paletteMood: PaletteMood.vibrant,
          paletteContrast: PaletteContrast.high,
          quickSwitchThresholdSeconds: 45,
          chatLogsFront: true,
          syncThemeEnabled: true,
          gifSearchEnabled: false,
          voiceNotesEnabled: false,
          sleepSuggestionEnabled: true,
          sleepSuggestionHour: 21,
          sleepSuggestionMinute: 15,
          wakeSuggestionEnabled: true,
          wakeSuggestionAfterHours: 7.5,
          systemColor: '#123456',
          pkGroupSyncV2Enabled: true,
          systemTag: 'sys',
          localeOverride: 'es',
          gifConsentState: GifConsentState.declined,
          displayFontInAppBar: false,
          defaultSleepQuality: SleepQuality.good,
          frontingListViewMode: FrontingListViewMode.timeline,
          addFrontDefaultBehavior: FrontStartBehavior.replace,
          quickFrontDefaultBehavior: FrontStartBehavior.replace,
          autoPromoteLongFrontingSessions: false,
          boardsEnabled: true,
          spBoardsBackfilledAt: backfilledAt,
          membersListViewMode: MembersListViewMode.folders,
          membersGroupedDefaultState: MembersGroupedDefaultState.closed,
          membersFolderMemberVisibility:
              MembersFolderMemberVisibility.ungroupedOnly,
          membersShowPronouns: false,
          membersShowFrontButtons: true,
          membersFrontButtonBehavior: FrontStartBehavior.replace,
          bioMarkdownEnabled: false,
        ),
      );

      final result = await _roundtrip(exportService, importService);

      expect(result.settingsUpdated, true);

      final targetSettingsRepo = DriftSystemSettingsRepository(
        targetDb.systemSettingsDao,
        null,
      );
      final imported = await targetSettingsRepo.getSettings();
      expect(imported.systemName, 'Test System');
      expect(imported.sharingId, 'share-1');
      expect(imported.themeBrightness, ThemeBrightness.dark);
      expect(imported.themeStyle, ThemeStyle.oled);
      expect(imported.cornerStyle, CornerStyle.angular);
      expect(imported.paletteSource, PaletteSource.device);
      expect(imported.paletteSeedColorHex, '#abcdef');
      expect(imported.paletteMood, PaletteMood.vibrant);
      expect(imported.paletteContrast, PaletteContrast.high);
      expect(imported.quickSwitchThresholdSeconds, 45);
      expect(imported.chatLogsFront, true);
      expect(imported.syncThemeEnabled, true);
      expect(imported.gifSearchEnabled, false);
      expect(imported.voiceNotesEnabled, false);
      expect(imported.sleepSuggestionEnabled, true);
      expect(imported.sleepSuggestionHour, 21);
      expect(imported.sleepSuggestionMinute, 15);
      expect(imported.wakeSuggestionEnabled, true);
      expect(imported.wakeSuggestionAfterHours, 7.5);
      expect(imported.systemColor, '#123456');
      expect(imported.pkGroupSyncV2Enabled, true);
      expect(imported.systemTag, 'sys');
      expect(imported.localeOverride, 'es');
      expect(imported.gifConsentState, GifConsentState.declined);
      expect(imported.displayFontInAppBar, false);
      expect(imported.defaultSleepQuality, SleepQuality.good);
      expect(imported.frontingListViewMode, FrontingListViewMode.timeline);
      expect(imported.addFrontDefaultBehavior, FrontStartBehavior.replace);
      expect(imported.quickFrontDefaultBehavior, FrontStartBehavior.replace);
      expect(imported.autoPromoteLongFrontingSessions, false);
      expect(imported.boardsEnabled, true);
      expect(imported.spBoardsBackfilledAt?.toUtc(), backfilledAt);
      expect(imported.membersListViewMode, MembersListViewMode.folders);
      expect(
        imported.membersGroupedDefaultState,
        MembersGroupedDefaultState.closed,
      );
      expect(
        imported.membersFolderMemberVisibility,
        MembersFolderMemberVisibility.ungroupedOnly,
      );
      expect(imported.membersShowPronouns, false);
      expect(imported.membersShowFrontButtons, true);
      expect(imported.membersFrontButtonBehavior, FrontStartBehavior.replace);
      expect(imported.bioMarkdownEnabled, false);
    });

    test('member board posts survive export -> import', () async {
      final now = DateTime.utc(2026, 4, 16, 9, 0);
      await sourceDb.memberBoardPostsDao.createPost(
        MemberBoardPostsCompanion(
          id: const drift.Value('post-1'),
          targetMemberId: const drift.Value('member-target'),
          authorId: const drift.Value('member-author'),
          audience: const drift.Value('private'),
          title: const drift.Value('Checking in'),
          body: const drift.Value('How are we doing today?'),
          createdAt: drift.Value(now),
          writtenAt: drift.Value(now.subtract(const Duration(hours: 2))),
          editedAt: drift.Value(now.add(const Duration(minutes: 5))),
          isDeleted: const drift.Value(false),
        ),
      );
      await sourceDb.memberBoardPostsDao.createPost(
        MemberBoardPostsCompanion(
          id: const drift.Value('post-deleted'),
          targetMemberId: const drift.Value(null),
          authorId: const drift.Value(null),
          audience: const drift.Value('public'),
          title: const drift.Value(null),
          body: const drift.Value('Deleted public post'),
          createdAt: drift.Value(now),
          writtenAt: drift.Value(now),
          editedAt: const drift.Value(null),
          isDeleted: const drift.Value(true),
        ),
      );

      final export = await exportService.buildExport();
      expect(export.memberBoardPosts, hasLength(2));

      final result = await importService.importData(
        const JsonEncoder().convert(export.toJson()),
      );

      expect(result.memberBoardPostsCreated, 2);
      final imported = await targetDb.select(targetDb.memberBoardPosts).get();
      expect(imported, hasLength(2));
      final post = imported.singleWhere((p) => p.id == 'post-1');
      expect(post.targetMemberId, 'member-target');
      expect(post.authorId, 'member-author');
      expect(post.audience, 'private');
      expect(post.title, 'Checking in');
      expect(post.body, 'How are we doing today?');
      expect(post.writtenAt.toUtc(), now.subtract(const Duration(hours: 2)));
      expect(post.editedAt?.toUtc(), now.add(const Duration(minutes: 5)));

      final deleted = imported.singleWhere((p) => p.id == 'post-deleted');
      expect(deleted.isDeleted, isTrue);
      expect(deleted.targetMemberId, isNull);
      expect(deleted.authorId, isNull);
    });

    test(
      'member profile customization fields survive export -> import',
      () async {
        final createdAt = DateTime(2026, 4, 2, 9, 30).toUtc();
        final boardLastReadAt = DateTime(2026, 4, 2, 14, 45).toUtc();
        final prismHeader = Uint8List.fromList([10, 20, 30, 40]);
        final pkBanner = Uint8List.fromList([50, 60, 70, 80]);

        await DriftMemberRepository(sourceDb.membersDao, null).createMember(
          Member(
            id: 'member-header',
            name: 'Header Member',
            emoji: '*',
            createdAt: createdAt,
            pkAvatarCachedUrl: 'https://cdn.example.com/member/avatar.png',
            pkBannerUrl: 'https://cdn.example.com/member/banner.png',
            profileHeaderSource: MemberProfileHeaderSource.pluralKit,
            profileHeaderLayout: MemberProfileHeaderLayout.classicOverlap,
            profileHeaderVisible: false,
            nameStyleFont: MemberNameFont.mono,
            nameStyleBold: false,
            nameStyleItalic: true,
            nameStyleColorMode: MemberNameColorMode.custom,
            nameStyleColorHex: '#112233',
            profileHeaderImageData: prismHeader,
            pkBannerImageData: pkBanner,
            pkBannerCachedUrl: 'https://cdn.example.com/member/banner.png',
            isAlwaysFronting: true,
          ),
        );
        await (sourceDb.update(
          sourceDb.members,
        )..where((m) => m.id.equals('member-header'))).write(
          MembersCompanion(boardLastReadAt: drift.Value(boardLastReadAt)),
        );

        final export = await exportService.buildExport();
        final exported = export.headmates.single;
        expect(
          exported.profileHeaderSource,
          MemberProfileHeaderSource.pluralKit.index,
        );
        expect(
          exported.profileHeaderLayout,
          MemberProfileHeaderLayout.classicOverlap.index,
        );
        expect(exported.profileHeaderVisible, isFalse);
        expect(exported.nameStyleFont, MemberNameFont.mono.index);
        expect(exported.nameStyleBold, isFalse);
        expect(exported.nameStyleItalic, isTrue);
        expect(exported.nameStyleColorMode, MemberNameColorMode.custom.index);
        expect(exported.nameStyleColorHex, '#112233');
        expect(exported.profileHeaderImageData, base64Encode(prismHeader));
        expect(exported.pkBannerImageData, base64Encode(pkBanner));
        expect(
          exported.pkAvatarCachedUrl,
          'https://cdn.example.com/member/avatar.png',
        );
        expect(
          exported.pkBannerCachedUrl,
          'https://cdn.example.com/member/banner.png',
        );
        expect(
          exported.pkBannerUrl,
          'https://cdn.example.com/member/banner.png',
        );
        expect(exported.isAlwaysFronting, isTrue);
        expect(exported.boardLastReadAt, boardLastReadAt.toIso8601String());

        final result = await importService.importData(
          const JsonEncoder().convert(export.toJson()),
        );
        expect(result.membersCreated, 1);

        final imported = (await targetDb.membersDao.getAllMembers()).single;
        expect(
          imported.profileHeaderSource,
          MemberProfileHeaderSource.pluralKit.index,
        );
        expect(
          imported.profileHeaderLayout,
          MemberProfileHeaderLayout.classicOverlap.index,
        );
        expect(imported.profileHeaderVisible, isFalse);
        expect(imported.nameStyleFont, MemberNameFont.mono.index);
        expect(imported.nameStyleBold, isFalse);
        expect(imported.nameStyleItalic, isTrue);
        expect(imported.nameStyleColorMode, MemberNameColorMode.custom.index);
        expect(imported.nameStyleColorHex, '#112233');
        expect(imported.profileHeaderImageData, prismHeader);
        expect(imported.pkBannerImageData, pkBanner);
        expect(
          imported.pkAvatarCachedUrl,
          'https://cdn.example.com/member/avatar.png',
        );
        expect(
          imported.pkBannerCachedUrl,
          'https://cdn.example.com/member/banner.png',
        );
        expect(
          imported.pkBannerUrl,
          'https://cdn.example.com/member/banner.png',
        );
        expect(imported.isAlwaysFronting, isTrue);
        expect(imported.boardLastReadAt?.toUtc(), boardLastReadAt);
      },
    );

    test(
      'old member exports default profile header fields on import',
      () async {
        final oldExport = V1Export(
          formatVersion: '1.0',
          version: '1.0',
          appName: 'Prism Plurality',
          exportDate: DateTime(2026, 4, 3).toUtc().toIso8601String(),
          totalRecords: 2,
          headmates: [
            V1Headmate(
              id: 'old-with-banner',
              name: 'Old PK',
              createdAt: DateTime(2026, 4, 3).toUtc().toIso8601String(),
              pkBannerUrl: 'https://cdn.example.com/old/banner.png',
            ),
            V1Headmate(
              id: 'old-without-banner',
              name: 'Old Prism',
              createdAt: DateTime(2026, 4, 3).toUtc().toIso8601String(),
            ),
          ],
          frontSessions: const [],
          sleepSessions: const [],
          conversations: const [],
          messages: const [],
          polls: const [],
          pollOptions: const [],
          systemSettings: const [],
          habits: const [],
          habitCompletions: const [],
        );

        final result = await importService.importData(
          const JsonEncoder().convert(oldExport.toJson()),
        );

        expect(result.membersCreated, 2);
        final imported = await targetDb.membersDao.getAllMembers();
        final withBanner = imported.singleWhere(
          (m) => m.id == 'old-with-banner',
        );
        final withoutBanner = imported.singleWhere(
          (m) => m.id == 'old-without-banner',
        );
        expect(
          withBanner.profileHeaderSource,
          MemberProfileHeaderSource.pluralKit.index,
        );
        expect(
          withBanner.profileHeaderLayout,
          MemberProfileHeaderLayout.compactBackground.index,
        );
        expect(withBanner.profileHeaderVisible, isTrue);
        expect(withBanner.profileHeaderImageData, isNull);
        expect(withBanner.pkBannerImageData, isNull);
        expect(withBanner.pkBannerCachedUrl, isNull);
        expect(
          withoutBanner.profileHeaderSource,
          MemberProfileHeaderSource.prism.index,
        );
        expect(
          withoutBanner.profileHeaderLayout,
          MemberProfileHeaderLayout.compactBackground.index,
        );
        expect(withoutBanner.profileHeaderVisible, isTrue);
      },
    );

    test('V1SystemSettings JSON serialization includes all new fields', () {
      // Verify toJson/fromJson symmetry for the 5 new fields
      final original = V1SystemSettings(
        themeBrightness: 2, // materialYou
        themeStyle: 1, // oled
        quickSwitchThresholdSeconds: 60,
        chatLogsFront: true,
        syncThemeEnabled: true,
      );

      final json = original.toJson();
      expect(json['themeBrightness'], 2);
      expect(json['themeStyle'], 1);
      expect(json['quickSwitchThresholdSeconds'], 60);
      expect(json['chatLogsFront'], true);
      expect(json['syncThemeEnabled'], true);

      final roundtripped = V1SystemSettings.fromJson(json);
      expect(roundtripped.themeBrightness, original.themeBrightness);
      expect(roundtripped.themeStyle, original.themeStyle);
      expect(
        roundtripped.quickSwitchThresholdSeconds,
        original.quickSwitchThresholdSeconds,
      );
      expect(roundtripped.chatLogsFront, original.chatLogsFront);
      expect(roundtripped.syncThemeEnabled, original.syncThemeEnabled);
    });

    test(
      'V1SystemSettings fromJson defaults new fields to safe values for old exports',
      () {
        // Simulate an old export that lacks the 5 new fields
        final oldJson = <String, dynamic>{
          'showQuickFront': true,
          'accentColorHex': '#7C3AED',
          'perMemberAccentColors': true,
          'terminology': 0,
          'frontingRemindersEnabled': false,
          'frontingReminderIntervalMinutes': 60,
          'themeMode': 0,
          'chatEnabled': true,
          'pollsEnabled': true,
          'habitsEnabled': true,
          'sleepTrackingEnabled': true,
          'hasCompletedOnboarding': false,
        };

        final parsed = V1SystemSettings.fromJson(oldJson);
        expect(parsed.themeBrightness, 0); // system
        expect(parsed.themeStyle, 0); // standard
        expect(parsed.quickSwitchThresholdSeconds, 30);
        expect(parsed.chatLogsFront, false);
        expect(parsed.syncThemeEnabled, false);
      },
    );

    test(
      'sleep sessions survive export → import as unified fronting rows',
      () async {
        final sleepRepo = DriftFrontingSessionRepository(
          sourceDb.frontingSessionsDao,
          null,
        );
        await sleepRepo.createSession(
          FrontingSession(
            id: 'sleep-1',
            startTime: DateTime(2026, 1, 20, 22, 0, 0).toUtc(),
            endTime: DateTime(2026, 1, 21, 6, 0, 0).toUtc(),
            memberId: null,
            sessionType: SessionType.sleep,
            quality: SleepQuality.good,
            notes: 'Slept well',
            isHealthKitImport: true,
          ),
        );

        final result = await _roundtrip(exportService, importService);
        expect(result.sleepSessionsCreated, 1);

        final targetSleepRepo = DriftFrontingSessionRepository(
          targetDb.frontingSessionsDao,
          null,
        );
        final imported = await targetSleepRepo.getAllSessions();
        expect(imported, hasLength(1));
        expect(imported.single.id, 'sleep-1');
        expect(imported.single.sessionType, SessionType.sleep);
        expect(imported.single.quality, SleepQuality.good);
        expect(imported.single.isHealthKitImport, isTrue);
      },
    );

    test(
      'member groups, entries, custom fields, values, and front session comments survive roundtrip',
      () async {
        final now = DateTime(2026, 3, 10, 12, 0, 0).toUtc();

        // --- Seed a member (needed as FK target for group entries and field values)
        await DriftMemberRepository(sourceDb.membersDao, null).createMember(
          Member(
            id: 'member-rnd',
            name: 'Roundtrip Member',
            pronouns: 'they/them',
            emoji: '\u2728',
            createdAt: now,
          ),
        );

        // --- Seed member groups + entries
        final sourceGroupsRepo = DriftMemberGroupsRepository(
          sourceDb.memberGroupsDao,
          null,
        );
        await sourceGroupsRepo.createGroup(
          MemberGroup(
            id: 'group-1',
            name: 'Test Group',
            description: 'A test group',
            colorHex: '#FF0000',
            emoji: '\uD83C\uDF1F',
            displayOrder: 1,
            groupType: 2,
            filterRules: '{"match":"fronting"}',
            createdAt: now,
            sortState: const GroupSortState(
              mode: GroupSortMode.nameAsc,
              manualOrder: ['entry-1'],
            ),
          ),
        );
        await sourceGroupsRepo.addMemberToGroup(
          'group-1',
          'member-rnd',
          'entry-1',
        );

        // --- Seed custom fields + values
        final sourceFieldsRepo = DriftCustomFieldsRepository(
          sourceDb.customFieldsDao,
          null,
        );
        await sourceFieldsRepo.createField(
          CustomField(
            id: 'field-1',
            name: 'Favorite Color',
            fieldType: CustomFieldType.text,
            displayOrder: 0,
            createdAt: now,
          ),
        );
        await sourceFieldsRepo.upsertValue(
          const CustomFieldValue(
            id: 'fv-1',
            customFieldId: 'field-1',
            memberId: 'member-rnd',
            value: 'Purple',
          ),
        );

        // --- Seed a fronting session (needed as FK target for comments)
        await DriftFrontingSessionRepository(
          sourceDb.frontingSessionsDao,
          null,
        ).createSession(
          FrontingSession(
            id: 'session-rnd',
            startTime: now.subtract(const Duration(hours: 2)),
            endTime: now,
            memberId: 'member-rnd',
          ),
        );

        // --- Seed front session comments
        final sourceCommentsRepo = DriftFrontSessionCommentsRepository(
          sourceDb.frontSessionCommentsDao,
          null,
        );
        await sourceCommentsRepo.createComment(
          FrontSessionComment(
            id: 'comment-1',
            sessionId: 'session-rnd',
            body: 'Felt good today',
            timestamp: now,
            createdAt: now,
          ),
        );
        await sourceCommentsRepo.createComment(
          FrontSessionComment(
            id: 'comment-2',
            sessionId: 'session-rnd',
            body: 'Second comment',
            timestamp: now.add(const Duration(minutes: 5)),
            createdAt: now.add(const Duration(minutes: 5)),
          ),
        );

        // Act: export from source, import into target
        final result = await _roundtrip(exportService, importService);

        // Assert counts
        expect(result.memberGroupsCreated, 1);
        expect(result.memberGroupEntriesCreated, 1);
        expect(result.customFieldsCreated, 1);
        expect(result.customFieldValuesCreated, 1);
        expect(result.frontSessionCommentsCreated, 2);

        // Assert member group fields restored
        final targetGroupsRepo = DriftMemberGroupsRepository(
          targetDb.memberGroupsDao,
          null,
        );
        final importedGroups = await targetGroupsRepo.watchAllGroups().first;
        expect(importedGroups, hasLength(1));
        expect(importedGroups.single.id, 'group-1');
        expect(importedGroups.single.name, 'Test Group');
        expect(importedGroups.single.description, 'A test group');
        expect(importedGroups.single.groupType, 2);
        expect(importedGroups.single.filterRules, '{"match":"fronting"}');
        expect(importedGroups.single.sortState.mode, GroupSortMode.nameAsc);
        expect(importedGroups.single.sortState.manualOrder, ['entry-1']);

        // Assert member group entry restored
        final importedEntries = await targetGroupsRepo.getAllGroupEntries();
        expect(importedEntries, hasLength(1));
        expect(importedEntries.single.groupId, 'group-1');
        expect(importedEntries.single.memberId, 'member-rnd');

        // Assert custom field restored
        final targetFieldsRepo = DriftCustomFieldsRepository(
          targetDb.customFieldsDao,
          null,
        );
        final importedFields = await targetFieldsRepo.watchAllFields().first;
        expect(importedFields, hasLength(1));
        expect(importedFields.single.name, 'Favorite Color');
        expect(importedFields.single.fieldType, CustomFieldType.text);

        // Assert custom field value restored
        final importedValues = await targetFieldsRepo.getAllValues();
        expect(importedValues, hasLength(1));
        expect(importedValues.single.value, 'Purple');
        expect(importedValues.single.memberId, 'member-rnd');

        // Assert front session comments restored
        final targetCommentsRepo = DriftFrontSessionCommentsRepository(
          targetDb.frontSessionCommentsDao,
          null,
        );
        final importedComments = await targetCommentsRepo.getAllComments();
        expect(importedComments, hasLength(2));
        final c1 = importedComments.firstWhere((c) => c.id == 'comment-1');
        expect(c1.body, 'Felt good today');
        expect(c1.sessionId, 'session-rnd');
        final c2 = importedComments.firstWhere((c) => c.id == 'comment-2');
        expect(c2.body, 'Second comment');
      },
    );

    test('reminder schedule fields survive export -> import', () async {
      final now = DateTime(2026, 4, 6, 10).toUtc();
      await DriftRemindersRepository(sourceDb.remindersDao, null).create(
        Reminder(
          id: 'reminder-1',
          name: 'Check in',
          message: 'Hydrate',
          trigger: ReminderTrigger.onFrontChange,
          frequency: ReminderFrequency.weekly,
          weeklyDays: const [1, 3, 5],
          intervalDays: 7,
          timeOfDay: '09:30',
          delayHours: 2,
          targetMemberId: 'member-target',
          createdAt: now,
          modifiedAt: now.add(const Duration(minutes: 1)),
        ),
      );

      final result = await _roundtrip(exportService, importService);
      expect(result.remindersCreated, 1);

      final imported = await DriftRemindersRepository(
        targetDb.remindersDao,
        null,
      ).watchAll().first;
      expect(imported, hasLength(1));
      final reminder = imported.single;
      expect(reminder.frequency, ReminderFrequency.weekly);
      expect(reminder.weeklyDays, [1, 3, 5]);
      expect(reminder.intervalDays, 7);
      expect(reminder.targetMemberId, 'member-target');
    });

    test('media source and preview URLs survive export -> import', () async {
      await sourceDb.mediaAttachmentsDao.insertAttachment(
        const MediaAttachmentsCompanion(
          id: drift.Value('attachment-url'),
          messageId: drift.Value('message-url'),
          mediaId: drift.Value('media-url'),
          mediaType: drift.Value('image'),
          encryptionKeyB64: drift.Value('key'),
          contentHash: drift.Value('content'),
          plaintextHash: drift.Value('plain'),
          mimeType: drift.Value('image/png'),
          sizeBytes: drift.Value(100),
          sourceUrl: drift.Value('https://cdn.example/source.png'),
          previewUrl: drift.Value('https://cdn.example/preview.png'),
        ),
      );

      final result = await _roundtrip(exportService, importService);
      expect(result.mediaAttachmentsCreated, 1);

      final imported = await targetDb.mediaAttachmentsDao.getAll();
      expect(imported, hasLength(1));
      expect(imported.single.sourceUrl, 'https://cdn.example/source.png');
      expect(imported.single.previewUrl, 'https://cdn.example/preview.png');
    });

    test(
      'idempotent import of groups, fields, and comments creates zero duplicates',
      () async {
        final now = DateTime(2026, 3, 11, 8, 0, 0).toUtc();

        // Seed member
        await DriftMemberRepository(sourceDb.membersDao, null).createMember(
          Member(
            id: 'member-idem',
            name: 'Idempotent Member',
            pronouns: 'she/her',
            emoji: '\uD83D\uDC9C',
            createdAt: now,
          ),
        );

        // Seed group + entry
        final sourceGroupsRepo = DriftMemberGroupsRepository(
          sourceDb.memberGroupsDao,
          null,
        );
        await sourceGroupsRepo.createGroup(
          MemberGroup(id: 'group-idem', name: 'Idem Group', createdAt: now),
        );
        await sourceGroupsRepo.addMemberToGroup(
          'group-idem',
          'member-idem',
          'entry-idem',
        );

        // Seed custom field + value
        final sourceFieldsRepo = DriftCustomFieldsRepository(
          sourceDb.customFieldsDao,
          null,
        );
        await sourceFieldsRepo.createField(
          CustomField(
            id: 'field-idem',
            name: 'Role',
            fieldType: CustomFieldType.text,
            createdAt: now,
          ),
        );
        await sourceFieldsRepo.upsertValue(
          const CustomFieldValue(
            id: 'fv-idem',
            customFieldId: 'field-idem',
            memberId: 'member-idem',
            value: 'Host',
          ),
        );

        // Seed fronting session + comment
        await DriftFrontingSessionRepository(
          sourceDb.frontingSessionsDao,
          null,
        ).createSession(
          FrontingSession(
            id: 'session-idem',
            startTime: now.subtract(const Duration(hours: 1)),
            endTime: now,
            memberId: 'member-idem',
          ),
        );

        final sourceCommentsRepo = DriftFrontSessionCommentsRepository(
          sourceDb.frontSessionCommentsDao,
          null,
        );
        await sourceCommentsRepo.createComment(
          FrontSessionComment(
            id: 'comment-idem',
            sessionId: 'session-idem',
            body: 'Test comment',
            timestamp: now,
            createdAt: now,
          ),
        );

        // First import
        final result1 = await _roundtrip(exportService, importService);
        expect(result1.memberGroupsCreated, 1);
        expect(result1.memberGroupEntriesCreated, 1);
        expect(result1.customFieldsCreated, 1);
        expect(result1.customFieldValuesCreated, 1);
        expect(result1.frontSessionCommentsCreated, 1);

        // Second import — same data, same target DB
        final result2 = await _roundtrip(exportService, importService);
        expect(result2.memberGroupsCreated, 0);
        expect(result2.memberGroupEntriesCreated, 0);
        expect(result2.customFieldsCreated, 0);
        expect(result2.customFieldValuesCreated, 0);
        expect(result2.frontSessionCommentsCreated, 0);
      },
    );

    test('PluralKit Phase 2 member fields survive export → import', () async {
      // Arrange: create a member with all PK Phase 2 fields populated
      final now = DateTime(2026, 4, 17, 12, 0, 0).toUtc();
      await DriftMemberRepository(sourceDb.membersDao, null).createMember(
        Member(
          id: 'pk-member-1',
          name: 'Alex',
          pronouns: 'they/them',
          emoji: '\u2728',
          createdAt: now,
          pluralkitUuid: '11111111-1111-1111-1111-111111111111',
          pluralkitId: 'abcde',
          displayName: 'Alex (fronting)',
          birthday: '1995-06-15',
          proxyTagsJson: '[{"prefix":"A:","suffix":null}]',
          pluralkitSyncIgnored: true,
        ),
      );

      // Act
      final result = await _roundtrip(exportService, importService);
      expect(result.membersCreated, 1);

      // Assert: all PK fields round-tripped
      final targetMemberRepo = DriftMemberRepository(targetDb.membersDao, null);
      final imported = await targetMemberRepo.getAllMembers();
      expect(imported, hasLength(1));
      final m = imported.single;
      expect(m.id, 'pk-member-1');
      expect(m.pluralkitUuid, '11111111-1111-1111-1111-111111111111');
      expect(m.pluralkitId, 'abcde');
      expect(m.displayName, 'Alex (fronting)');
      expect(m.birthday, '1995-06-15');
      expect(m.proxyTagsJson, '[{"prefix":"A:","suffix":null}]');
      expect(m.pluralkitSyncIgnored, true);
    });

    test(
      'PluralKit fronting session pluralkitUuid survives new-shape roundtrip',
      () async {
        final now = DateTime(2026, 4, 17, 14, 0, 0).toUtc();

        // Seed a member (FK target) and a session with pkMemberIdsJson
        await DriftMemberRepository(sourceDb.membersDao, null).createMember(
          Member(
            id: 'pk-session-member',
            name: 'Co-fronter',
            emoji: '\u2728',
            createdAt: now,
          ),
        );
        await DriftFrontingSessionRepository(
          sourceDb.frontingSessionsDao,
          null,
        ).createSession(
          FrontingSession(
            id: 'pk-session-1',
            startTime: now.subtract(const Duration(hours: 1)),
            endTime: now,
            memberId: 'pk-session-member',
            pluralkitUuid: '22222222-2222-2222-2222-222222222222',
            pkImportSource: 'file',
            pkFileSwitchId: 'switch-file-2222',
          ),
        );

        final result = await _roundtrip(exportService, importService);
        expect(result.frontSessionsCreated, 1);

        final targetSessionsRepo = DriftFrontingSessionRepository(
          targetDb.frontingSessionsDao,
          null,
        );
        final imported = await targetSessionsRepo.getAllSessions();
        expect(imported, hasLength(1));
        final s = imported.single;
        expect(s.id, 'pk-session-1');
        expect(s.pluralkitUuid, '22222222-2222-2222-2222-222222222222');
        expect(s.pkImportSource, 'file');
        expect(s.pkFileSwitchId, 'switch-file-2222');
        // Post-Phase-5 the FrontingSession model no longer carries
        // `pkMemberIdsJson` — the field is read off the v7 Drift column
        // only when the legacy-fields export branch runs (migration-time).
        // The new-shape exporter omits it; per-member rows are derived via
        // §2.6 deterministic v5 ids on import.
      },
    );

    test(
      'V1Headmate/V1FrontSession fromJson defaults PK Phase 2 fields for old exports',
      () {
        // Old export without PK Phase 2 fields — must parse cleanly.
        final oldHeadmateJson = <String, dynamic>{
          'id': 'm1',
          'name': 'Legacy',
          'isActive': true,
          'createdAt': '2026-01-01T00:00:00.000Z',
          'displayOrder': 0,
          'isAdmin': false,
          'customColorEnabled': false,
          'markdownEnabled': false,
        };
        final h = V1Headmate.fromJson(oldHeadmateJson);
        expect(h.displayName, isNull);
        expect(h.birthday, isNull);
        expect(h.proxyTagsJson, isNull);
        expect(h.pluralkitSyncIgnored, false);
        expect(h.markdownEnabled, false);

        final oldHeadmateWithoutMarkdownJson = <String, dynamic>{
          'id': 'm2',
          'name': 'Older Legacy',
          'isActive': true,
          'createdAt': '2026-01-01T00:00:00.000Z',
          'displayOrder': 1,
          'isAdmin': false,
          'customColorEnabled': false,
        };
        final missingMarkdown = V1Headmate.fromJson(
          oldHeadmateWithoutMarkdownJson,
        );
        expect(missingMarkdown.markdownEnabled, true);

        final oldSessionJson = <String, dynamic>{
          'id': 's1',
          'startTime': '2026-01-01T00:00:00.000Z',
        };
        final s = V1FrontSession.fromJson(oldSessionJson);
        expect(s.pkMemberIdsJson, isNull);
      },
    );

    test('idempotent import skips already-imported habits', () async {
      // Arrange: create one habit in source
      final now = DateTime(2026, 2, 1).toUtc();
      await sourceHabitRepo.createHabit(
        Habit(
          id: 'habit-idempotent',
          name: 'Idempotent Habit',
          createdAt: now,
          modifiedAt: now,
          frequency: HabitFrequency.daily,
        ),
      );

      // First import
      final result1 = await _roundtrip(exportService, importService);
      expect(result1.habitsCreated, 1);

      // Second import of same data using same importService (same target DB)
      final result2 = await _roundtrip(exportService, importService);
      expect(result2.habitsCreated, 0);
    });
  });

  // -- PR G SP rescue tier round-trips
  group('PR G — SP rescue tier round-trips', () {
    late AppDatabase targetDb;
    late DataImportService importService;

    setUp(() {
      targetDb = _makeDb();
      importService = _makeImport(targetDb);
    });

    tearDown(() async {
      await targetDb.close();
    });

    test('tier 1 (sp_id_map present): importing the same legacy file '
        'twice produces zero new rows on the second pass', () async {
      const memberId = 'sp-tier1-member';
      const sessionId = 'sp-tier1-session';
      const spEntityId = 'sp-source-tier1';
      // Seed the member + sp_id_map in target before import.
      final memberRepo = DriftMemberRepository(targetDb.membersDao, null);
      await memberRepo.createMember(
        Member(
          id: memberId,
          name: 'M',
          emoji: 'M',
          createdAt: DateTime(2026, 1, 1).toUtc(),
        ),
      );
      await targetDb.spImportDao.upsertMapping(
        SpIdMapTableCompanion.insert(
          spId: spEntityId,
          entityType: 'session',
          prismId: sessionId,
        ),
      );

      final start = DateTime.utc(2026, 4, 1, 9);
      final end = DateTime.utc(2026, 4, 1, 11);
      final json = const JsonEncoder().convert({
        'formatVersion': '1.0',
        'version': '1.0',
        'appName': 'Prism Plurality',
        'exportDate': DateTime(2026, 4, 25).toUtc().toIso8601String(),
        'totalRecords': 1,
        'headmates': [],
        'frontSessions': [
          {
            'id': sessionId,
            'startTime': start.toIso8601String(),
            'endTime': end.toIso8601String(),
            'headmateId': memberId,
            'coFronterIds': <String>[],
          },
        ],
        'sleepSessions': [],
        'conversations': [],
        'messages': [],
        'polls': [],
        'pollOptions': [],
        'systemSettings': [],
        'habits': [],
        'habitCompletions': [],
      });

      // First import: tier 1 derives the row id.
      final r1 = await importService.importData(json);
      expect(r1.frontSessionsCreated, 1);
      expect(r1.legacySpIdPreservedCount, 0);

      // Second import: dedup hits on the deterministic id.
      final r2 = await importService.importData(json);
      expect(r2.frontSessionsCreated, 0);
      expect(r2.legacySpIdPreservedCount, 0);

      final rows = await targetDb.frontingSessionsDao.getAllSessions();
      expect(rows, hasLength(1));
    });

    test('tier 3 (legacy v4 id, no map entry): importing the same legacy '
        'file twice produces zero new rows on the second pass', () async {
      const memberId = 'sp-tier3-member';
      const sessionId = 'sp-tier3-random-v4';
      // Seed sp_id_map entry with empty spId so the row is
      // classified SP-rescue but tier-1/2 derivation falls through
      // to tier 3 (preserve s.id).
      final memberRepo = DriftMemberRepository(targetDb.membersDao, null);
      await memberRepo.createMember(
        Member(
          id: memberId,
          name: 'M',
          emoji: 'M',
          createdAt: DateTime(2026, 1, 1).toUtc(),
        ),
      );
      await targetDb.spImportDao.upsertMapping(
        SpIdMapTableCompanion.insert(
          spId: '',
          entityType: 'session',
          prismId: sessionId,
        ),
      );

      final start = DateTime.utc(2026, 4, 1, 9);
      final end = DateTime.utc(2026, 4, 1, 11);
      final json = const JsonEncoder().convert({
        'formatVersion': '1.0',
        'version': '1.0',
        'appName': 'Prism Plurality',
        'exportDate': DateTime(2026, 4, 25).toUtc().toIso8601String(),
        'totalRecords': 1,
        'headmates': [],
        'frontSessions': [
          {
            'id': sessionId,
            'startTime': start.toIso8601String(),
            'endTime': end.toIso8601String(),
            'headmateId': memberId,
            'coFronterIds': <String>[],
          },
        ],
        'sleepSessions': [],
        'conversations': [],
        'messages': [],
        'polls': [],
        'pollOptions': [],
        'systemSettings': [],
        'habits': [],
        'habitCompletions': [],
      });

      // First import: tier 3 preserves the legacy v4 id.
      final r1 = await importService.importData(json);
      expect(r1.frontSessionsCreated, 1);
      expect(r1.legacySpIdPreservedCount, 1);

      // Second import: dedup hits on the preserved v4 id.
      final r2 = await importService.importData(json);
      expect(r2.frontSessionsCreated, 0);
      // Counter ticks again because tier 3 ran again before the
      // dedup short-circuit (writeSession returns false). The
      // counter measures policy-tier hits, not row writes.
      expect(r2.legacySpIdPreservedCount, 1);

      final rows = await targetDb.frontingSessionsDao.getAllSessions();
      expect(rows, hasLength(1));
      expect(rows.single.id, sessionId);
    });
  });

  group('V1Headmate.fromJson age back-compat', () {
    test('numeric age (int) coerces to string form', () {
      final headmate = V1Headmate.fromJson({
        'id': 'hm-1',
        'name': 'Tester',
        'age': 27,
        'isActive': true,
        'createdAt': '2026-01-01T00:00:00.000Z',
        'displayOrder': 0,
        'isAdmin': false,
        'customColorEnabled': false,
        'markdownEnabled': true,
        'pluralkitSyncIgnored': false,
      });
      expect(headmate.age, '27');
    });

    test('string age passes through unchanged', () {
      final headmate = V1Headmate.fromJson({
        'id': 'hm-2',
        'name': 'Ageless',
        'age': 'ageless',
        'isActive': true,
        'createdAt': '2026-01-01T00:00:00.000Z',
        'displayOrder': 0,
        'isAdmin': false,
        'customColorEnabled': false,
        'markdownEnabled': true,
        'pluralkitSyncIgnored': false,
      });
      expect(headmate.age, 'ageless');
    });

    test('null age stays null', () {
      final headmate = V1Headmate.fromJson({
        'id': 'hm-3',
        'name': 'NoAge',
        'isActive': true,
        'createdAt': '2026-01-01T00:00:00.000Z',
        'displayOrder': 0,
        'isAdmin': false,
        'customColorEnabled': false,
        'markdownEnabled': true,
        'pluralkitSyncIgnored': false,
      });
      expect(headmate.age, isNull);
    });

    test('toJson writes age as string when set', () {
      final headmate = V1Headmate.fromJson({
        'id': 'hm-4',
        'name': 'StringAge',
        'age': 30,
        'isActive': true,
        'createdAt': '2026-01-01T00:00:00.000Z',
        'displayOrder': 0,
        'isAdmin': false,
        'customColorEnabled': false,
        'markdownEnabled': true,
        'pluralkitSyncIgnored': false,
      });
      final json = headmate.toJson();
      expect(json['age'], '30');
      expect(json['age'], isA<String>());
    });
  });
}
