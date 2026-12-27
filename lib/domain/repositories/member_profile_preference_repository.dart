import 'package:prism_plurality/domain/preferences/preference_definition.dart';

abstract interface class MemberProfilePreferenceRepository {
  Stream<T> watch<T>(String memberId, PreferenceDefinition<T> definition);

  Future<T> get<T>(String memberId, PreferenceDefinition<T> definition);

  Future<void> set<T>(
    String memberId,
    PreferenceDefinition<T> definition,
    T value,
  );

  Future<void> reset<T>(String memberId, PreferenceDefinition<T> definition);

  Future<void> resetAllForMember(String memberId);

  /// Writes a stored value as it was exported, without a definition, so a
  /// backup restores preferences this build has no definition for. Returns
  /// false, writing nothing, when the member does not exist.
  Future<bool> restoreValue({
    required String memberId,
    required String key,
    required String valueType,
    required String? valueJson,
  });
}
