import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:prism_plurality/core/database/database_provider.dart';
import 'package:prism_plurality/core/database/database_providers.dart';
import 'package:prism_plurality/features/data_management/services/data_export_service.dart';
import 'package:prism_plurality/features/data_management/services/data_import_service.dart';

final dataExportServiceProvider = Provider<DataExportService>((ref) {
  return DataExportService(
    db: ref.watch(databaseProvider),
    memberRepository: ref.watch(memberRepositoryProvider),
    frontingSessionRepository: ref.watch(frontingSessionRepositoryProvider),
    conversationRepository: ref.watch(conversationRepositoryProvider),
    chatMessageRepository: ref.watch(chatMessageRepositoryProvider),
    pollRepository: ref.watch(pollRepositoryProvider),
    systemSettingsRepository: ref.watch(systemSettingsRepositoryProvider),
    habitRepository: ref.watch(habitRepositoryProvider),
    pluralKitSyncDao: ref.watch(pluralKitSyncDaoProvider),
    memberGroupsRepository: ref.watch(memberGroupsRepositoryProvider),
    customFieldsRepository: ref.watch(customFieldsRepositoryProvider),
    notesRepository: ref.watch(notesRepositoryProvider),
    frontSessionCommentsRepository:
        ref.watch(frontSessionCommentsRepositoryProvider),
    conversationCategoriesRepository:
        ref.watch(conversationCategoriesRepositoryProvider),
    remindersRepository: ref.watch(remindersRepositoryProvider),
    friendsRepository: ref.watch(friendsRepositoryProvider),
    mediaAttachmentsDao: ref.watch(mediaAttachmentsDaoProvider),
  );
});

final dataImportServiceProvider = Provider<DataImportService>((ref) {
  return DataImportService(
    db: ref.watch(databaseProvider),
    memberRepository: ref.watch(memberRepositoryProvider),
    frontingSessionRepository: ref.watch(frontingSessionRepositoryProvider),
    conversationRepository: ref.watch(conversationRepositoryProvider),
    chatMessageRepository: ref.watch(chatMessageRepositoryProvider),
    pollRepository: ref.watch(pollRepositoryProvider),
    systemSettingsRepository: ref.watch(systemSettingsRepositoryProvider),
    habitRepository: ref.watch(habitRepositoryProvider),
    pluralKitSyncDao: ref.watch(pluralKitSyncDaoProvider),
    memberGroupsRepository: ref.watch(memberGroupsRepositoryProvider),
    customFieldsRepository: ref.watch(customFieldsRepositoryProvider),
    notesRepository: ref.watch(notesRepositoryProvider),
    frontSessionCommentsRepository:
        ref.watch(frontSessionCommentsRepositoryProvider),
    conversationCategoriesRepository:
        ref.watch(conversationCategoriesRepositoryProvider),
    remindersRepository: ref.watch(remindersRepositoryProvider),
    friendsRepository: ref.watch(friendsRepositoryProvider),
    appPreferenceRepository: ref.watch(appPreferenceRepositoryProvider),
    memberProfilePreferenceRepository: ref.watch(
      memberProfilePreferenceRepositoryProvider,
    ),
  );
});
