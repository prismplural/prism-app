import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:meta/meta.dart';
import 'package:synchronized/synchronized.dart';

/// Centralized FlutterSecureStorage instance with correct platform options.
///
/// Uses `first_unlock_this_device` on iOS so that:
/// - Keys are available for background sync (workmanager) while device is locked
/// - Keys are device-bound (not included in iCloud backups or device migration)
/// - Keys are available after the user's first unlock since boot
///
/// On Android, both options are stated explicitly (no defaults relied upon):
///
/// - `resetOnError: false` — fail closed instead of letting
///   flutter_secure_storage delete all entries after a Keystore/storage
///   mismatch. Losing the DB key while `prism.db` remains on disk makes the
///   local database unrecoverable. (fss 10.0.0 flipped this default to
///   `true`; we explicitly opt back out.)
///
/// - `migrateOnAlgorithmChange: true` — keep fss' explicit migration path
///   enabled. FSS 10.2 treats missing algorithm markers as a legacy install;
///   with migration disabled and `resetOnError: false`, a markerless fresh
///   store can fail during initialization instead of writing current markers.
///
/// - `migrateWithBackup: false` — if fss ever sees markerless current data
///   as legacy data, the backup migration path can delete the original
///   entries after a failed decrypt. Failing closed keeps the data on disk.
const secureStorage = FlutterSecureStorage(
  iOptions: IOSOptions(
    accessibility: KeychainAccessibility.first_unlock_this_device,
  ),
  aOptions: AndroidOptions(
    resetOnError: false,
    migrateOnAlgorithmChange: true,
    migrateWithBackup: false,
    keyCipherAlgorithm:
        KeyCipherAlgorithm.RSA_ECB_OAEPwithSHA_256andMGF1Padding,
    storageCipherAlgorithm: StorageCipherAlgorithm.AES_GCM_NoPadding,
  ),
);

const _macLegacySecureStorage = FlutterSecureStorage(
  mOptions: MacOsOptions(usesDataProtectionKeychain: false),
);

@visibleForTesting
bool debugForceMacSecureStorageEntitlementFallback = false;

// flutter_secure_storage_windows 4.1.0 keeps all entries in one
// `flutter_secure_storage.dat` with no concurrency control: concurrent backend
// ops corrupt it, then its recovery path can't delete the locked file (errno
// 32) — the pairing-drain failure. Serialize every backend call behind a
// process-global lock — the same in-process mutex fss_windows 4.2.x added for
// issue #634 (we can't take that bump: win32 5→6 cascade via file_picker /
// package_info_plus / share_plus). Windows-only: other backends are
// transactional, and skipping Android keeps the lock off its interactive
// biometric prompt. All FlutterSecureStorage instances route through
// [runLockedSecureStorageOp].
final Lock _secureStorageLock = Lock();

/// Test seam: force [runLockedSecureStorageOp] to serialize regardless of the
/// host platform, so the lock can be exercised off-Windows. Mirrors
/// [debugForceMacSecureStorageEntitlementFallback].
@visibleForTesting
bool debugForceSecureStorageSerialization = false;

/// Run a single raw secure-storage backend call under the process-global
/// Windows serialization lock; a pass-through off Windows. Exposed so
/// BiometricService's separate instance serializes against the same file.
/// Non-reentrant: wrap only raw backend calls, never another locked helper.
Future<T> runLockedSecureStorageOp<T>(Future<T> Function() op) {
  if (!debugForceSecureStorageSerialization &&
      (kIsWeb || !Platform.isWindows)) {
    return op();
  }
  return _secureStorageLock.synchronized(op);
}

const _nativeSecureStorageChannel = MethodChannel(
  'com.prism.prism_plurality/runtime_dek_wrap',
);

// ---------------------------------------------------------------------------
// Classified secure-storage wrappers (Prism 0.9.2 secure storage remediation §1)
// ---------------------------------------------------------------------------
//
// Every secure-storage read/write/delete in this codebase should funnel
// through these wrappers so PlatformException leaks cannot surface to the UI.
// See docs/0.9.2-secure-storage-remediation.md for the full plan.

/// Classification of a failed secure-storage operation.
///
/// - [cipher]: Keystore-backed AES-GCM (or related) cipher failure. The stored
///   blob cannot be decrypted with the current key — almost always permanent
///   for that slot; never auto-retry.
/// - [transient]: temporary platform-side condition (e.g. user not
///   authenticated yet, backend busy). Safe to retry with bounded backoff.
/// - [unknown]: everything else. Treat as failure but don't retry blindly.
enum SecureStorageFailure { cipher, transient, unknown }

/// Operations supported by the test-only secure-storage fault injector.
///
/// The injector only throws synthetic wrapper exceptions. It never mutates
/// secure storage, and app builds leave it disabled.
enum SecureStorageFaultOperation { read, readAll, write, delete, deleteAll }

class SecureStorageInjectedFault {
  const SecureStorageInjectedFault({
    required this.operation,
    required this.failure,
    this.key,
  });

  final SecureStorageFaultOperation operation;
  final SecureStorageFailure failure;
  final String? key;

  String get label {
    final keySuffix = key == null ? '' : '($key)';
    return '${operation.name}$keySuffix → ${failure.name}';
  }
}

class SecureStorageFaultInjector {
  SecureStorageFaultInjector._();

  static final List<SecureStorageInjectedFault> _pending =
      <SecureStorageInjectedFault>[];
  static bool _enabledForTesting = false;

  static bool get enabled => !kReleaseMode && _enabledForTesting;

  static List<SecureStorageInjectedFault> get pending =>
      List.unmodifiable(_pending);

  @visibleForTesting
  static void enableForTesting() {
    if (!kReleaseMode) _enabledForTesting = true;
  }

  @visibleForTesting
  static void disableForTesting() {
    _enabledForTesting = false;
    _pending.clear();
  }

  static void queueNext({
    required SecureStorageFaultOperation operation,
    SecureStorageFailure failure = SecureStorageFailure.cipher,
    String? key,
  }) {
    if (!enabled) return;
    _pending.add(
      SecureStorageInjectedFault(
        operation: operation,
        failure: failure,
        key: key,
      ),
    );
  }

  static void clear() {
    _pending.clear();
  }

  static PlatformException? take(
    SecureStorageFaultOperation operation, {
    String? key,
  }) {
    if (!enabled || _pending.isEmpty) return null;
    final index = _pending.indexWhere((fault) {
      if (fault.operation != operation) return false;
      return fault.key == null || fault.key == key;
    });
    if (index < 0) return null;
    final fault = _pending.removeAt(index);
    return _exceptionFor(fault.failure);
  }

  static PlatformException _exceptionFor(SecureStorageFailure failure) {
    switch (failure) {
      case SecureStorageFailure.cipher:
        return PlatformException(
          code: 'Exception encountered',
          message:
              'error:1e000065:Cipher functions:OPENSSL_internal:BAD_DECRYPT',
          details:
              'javax.crypto.AEADBadTagException: Error while decrypting '
              '(injected by Prism debug fault injector)',
        );
      case SecureStorageFailure.transient:
        return PlatformException(
          code: 'UserNotAuthenticated',
          message:
              'UserNotAuthenticated: injected by Prism debug fault injector',
        );
      case SecureStorageFailure.unknown:
        return PlatformException(
          code: 'PrismInjectedSecureStorageFault',
          message: 'Injected secure-storage failure',
        );
    }
  }
}

/// Substring fragments that indicate a cipher-level failure.
///
/// Matched case-insensitively against [PlatformException.code], `details`,
/// and `message` in that order. See fss 10.0.0 plugin source —
/// `FlutterSecureStoragePlugin.java#handleException` — which forwards the
/// underlying Java exception's `getMessage()` (and a full stack trace in
/// `details`) for things like `javax.crypto.AEADBadTagException`,
/// `BadPaddingException`, `InvalidKeyException`, `IllegalBlockSizeException`,
/// `UnrecoverableKeyException`, `NoSuchAlgorithmException`, and
/// `KeyPermanentlyInvalidatedException`. Once fss initialization fails, later
/// operations can also surface null-cipher `NullPointerException`s.
const _kCipherSubstrings = <String>[
  'aeadbadtag',
  'badpadding',
  'bad_decrypt',
  'invalidkey',
  'failed to unwrap key',
  'illegalblocksize',
  'migration failed after algorithm change',
  'nosuchalgorithm',
  'nullpointerexception',
  'required cryptographic algorithm not supported',
  'storagecipher',
  'unrecoverablekey',
  'keypermanentlyinvalidated',
];

/// Substring fragments that indicate a transient platform-side failure.
const _kTransientSubstrings = <String>['usernotauthenticated', 'backendbusy'];

/// Classify a [PlatformException] raised by `flutter_secure_storage`.
///
/// Checks fields in priority order: `code`, then `details`, then `message`.
/// Returns the first matching kind, or [SecureStorageFailure.unknown] when
/// nothing matches.
SecureStorageFailure classifySecureStorageError(PlatformException e) {
  // Priority 1: code
  final codeMatch = _classifyText(e.code);
  if (codeMatch != null) return codeMatch;

  // Priority 2: details (may be String, may be other)
  final details = e.details;
  if (details is String) {
    final detailsMatch = _classifyText(details);
    if (detailsMatch != null) return detailsMatch;
  }

  // Priority 3: message
  final message = e.message;
  if (message != null) {
    final messageMatch = _classifyText(message);
    if (messageMatch != null) return messageMatch;
  }

  return SecureStorageFailure.unknown;
}

/// Returns the matching failure kind for [text], or null if no substring
/// fragment is present. Matching is case-insensitive.
SecureStorageFailure? _classifyText(String text) {
  if (text.isEmpty) return null;
  final lower = text.toLowerCase();
  for (final fragment in _kCipherSubstrings) {
    if (lower.contains(fragment)) return SecureStorageFailure.cipher;
  }
  for (final fragment in _kTransientSubstrings) {
    if (lower.contains(fragment)) return SecureStorageFailure.transient;
  }
  return null;
}

/// Result of a single-key secure-storage read.
///
/// - When the operation succeeded the [failure] is null and [value] is the
///   stored string (or null when the key was absent).
/// - When the operation failed [failure] is set and [value] is null; the
///   raw platform [code] and [message] are preserved for diagnostics.
class SecureReadResult {
  const SecureReadResult({this.value, this.failure, this.code, this.message});

  /// Stored value, or null when the key was absent or the read failed.
  final String? value;

  /// Failure classification. Null when the read succeeded.
  final SecureStorageFailure? failure;

  /// Raw `PlatformException.code` when [failure] is non-null.
  final String? code;

  /// Raw `PlatformException.message` when [failure] is non-null.
  final String? message;

  bool get ok => failure == null;
}

/// Result of a `readAll`-style secure-storage read.
///
/// On success [entries] contains every key/value pair the plugin returned and
/// [failure] is null. On failure [entries] may be partially populated (when
/// the wrapper fell back to per-key probes) or empty.
class SecureReadAllResult {
  const SecureReadAllResult({
    this.entries = const <String, String>{},
    this.failure,
    this.code,
    this.message,
  });

  /// Stored entries, possibly partial when [failure] is non-null.
  final Map<String, String> entries;

  /// Failure classification. Null when the read succeeded.
  final SecureStorageFailure? failure;

  /// Raw `PlatformException.code` when [failure] is non-null.
  final String? code;

  /// Raw `PlatformException.message` when [failure] is non-null.
  final String? message;

  bool get ok => failure == null;
}

/// Result of a secure-storage write.
class SecureWriteResult {
  const SecureWriteResult({this.failure, this.code, this.message});

  /// Failure classification. Null when the write succeeded.
  final SecureStorageFailure? failure;

  /// Raw `PlatformException.code` when [failure] is non-null.
  final String? code;

  /// Raw `PlatformException.message` when [failure] is non-null.
  final String? message;

  bool get ok => failure == null;
}

/// Result of a secure-storage delete (single key or `deleteAll`).
class SecureDeleteResult {
  const SecureDeleteResult({this.failure, this.code, this.message});

  /// Failure classification. Null when the delete succeeded.
  final SecureStorageFailure? failure;

  /// Raw `PlatformException.code` when [failure] is non-null.
  final String? code;

  /// Raw `PlatformException.message` when [failure] is non-null.
  final String? message;

  bool get ok => failure == null;
}

/// Read [key] from secure storage, classifying any [PlatformException] into a
/// [SecureReadResult]. Callers must decide what to do with [SecureReadResult.failure].
///
/// When [storage] is omitted the canonical [secureStorage] singleton is used;
/// injection exists for testing.
@useResult
Future<SecureReadResult> safeSecureRead(
  String key, {
  FlutterSecureStorage storage = secureStorage,
}) async {
  try {
    final injected = SecureStorageFaultInjector.take(
      SecureStorageFaultOperation.read,
      key: key,
    );
    if (injected != null) throw injected;
    final value = await runLockedSecureStorageOp(() => storage.read(key: key));
    if (value == null && _shouldProbeMacLegacyKeychain(storage)) {
      final legacy = await safeSecureRead(
        key,
        storage: _macLegacySecureStorage,
      );
      if (!legacy.ok || legacy.value != null) return legacy;
    }
    return SecureReadResult(value: value);
  } on PlatformException catch (e) {
    if (_shouldTryMacLegacyKeychain(e, storage)) {
      final legacy = await safeSecureRead(key, storage: _macLegacySecureStorage);
      // If legacy had the key (or failed itself), return that. But a clean
      // empty from legacy is NOT "key absent" — the data-protection slot that
      // errored above was never read. Surface the original error as a failure
      // so callers treat it as "couldn't read", not "missing" (which would
      // condemn an intact DB to the reset path).
      if (!legacy.ok || legacy.value != null) return legacy;
      return SecureReadResult(
        failure: classifySecureStorageError(e),
        code: e.code,
        message: e.message,
      );
    }
    return SecureReadResult(
      failure: classifySecureStorageError(e),
      code: e.code,
      message: e.message,
    );
  }
}

/// Error code our Linux plugin fork reports when the Secret Service (GNOME
/// Keyring, KWallet, oo7…) is not running, or its keyring stayed locked.
const kLinuxKeyringUnavailableCode = 'KeyringLocked';

/// Whether this Linux session has no usable keyring. Nothing can be read,
/// written or erased until there is one, so startup must stop before any screen
/// that interprets the failure as lost keys or leftover data. Always false on
/// other platforms.
Future<bool> isLinuxKeyringUnavailable({
  FlutterSecureStorage storage = secureStorage,
  bool? isLinux,
}) async {
  if (!(isLinux ?? (!kIsWeb && Platform.isLinux))) return false;
  final probe = await safeSecureRead('prism.keyring_probe', storage: storage);
  return probe.code == kLinuxKeyringUnavailableCode;
}

/// Read every entry from secure storage, classifying any [PlatformException]
/// into a [SecureReadAllResult].
@useResult
Future<SecureReadAllResult> safeSecureReadAll({
  FlutterSecureStorage storage = secureStorage,
}) async {
  try {
    final injected = SecureStorageFaultInjector.take(
      SecureStorageFaultOperation.readAll,
    );
    if (injected != null) throw injected;
    final all = await runLockedSecureStorageOp(() => storage.readAll());
    final entries = Map<String, String>.from(all);
    if (_shouldProbeMacLegacyKeychain(storage)) {
      final legacy = await safeSecureReadAll(storage: _macLegacySecureStorage);
      if (!legacy.ok) {
        if (entries.isEmpty) return legacy;
        return SecureReadAllResult(entries: entries);
      }
      if (legacy.entries.isNotEmpty) {
        return SecureReadAllResult(
          entries: <String, String>{...legacy.entries, ...entries},
        );
      }
    }
    return SecureReadAllResult(entries: entries);
  } on PlatformException catch (e) {
    if (_shouldTryMacLegacyKeychain(e, storage)) {
      return safeSecureReadAll(storage: _macLegacySecureStorage);
    }
    return SecureReadAllResult(
      failure: classifySecureStorageError(e),
      code: e.code,
      message: e.message,
    );
  }
}

/// Read every entry from secure storage; if the top-level `readAll` fails with
/// a cipher error, fall back to probing each of [knownKeys] individually so
/// diagnostic capture isn't empty.
///
/// The returned [SecureReadAllResult.failure] reflects the original `readAll`
/// failure; `entries` may contain whatever individual keys did succeed.
@useResult
Future<SecureReadAllResult> safeSecureReadAllWithSlotProbe(
  List<String> knownKeys, {
  FlutterSecureStorage storage = secureStorage,
}) async {
  final initial = await safeSecureReadAll(storage: storage);
  if (initial.ok || initial.failure != SecureStorageFailure.cipher) {
    return initial;
  }

  final salvaged = <String, String>{};
  for (final key in knownKeys) {
    final probe = await safeSecureRead(key, storage: storage);
    if (probe.ok && probe.value != null) {
      salvaged[key] = probe.value!;
    }
  }
  return SecureReadAllResult(
    entries: salvaged,
    failure: initial.failure,
    code: initial.code,
    message: initial.message,
  );
}

/// Write [value] under [key], classifying any [PlatformException] into a
/// [SecureWriteResult].
@useResult
Future<SecureWriteResult> safeSecureWrite(
  String key,
  String value, {
  FlutterSecureStorage storage = secureStorage,
}) async {
  try {
    final injected = SecureStorageFaultInjector.take(
      SecureStorageFaultOperation.write,
      key: key,
    );
    if (injected != null) throw injected;
    await runLockedSecureStorageOp(() => storage.write(key: key, value: value));
    final commitFailure = await _commitAndroidSecureStoragePrefs();
    if (commitFailure != null) return commitFailure;
    return const SecureWriteResult();
  } on PlatformException catch (e) {
    if (_shouldTryMacLegacyKeychainForWrite(e, storage)) {
      debugPrint(
        '[SECURE_STORAGE] macOS data-protection keychain write failed '
        '(code=${e.code}); routing key "$key" into the LEGACY login keychain '
        '(weaker isolation, Time-Machine-backed). Debug/dev builds only.',
      );
      return safeSecureWrite(key, value, storage: _macLegacySecureStorage);
    }
    return SecureWriteResult(
      failure: classifySecureStorageError(e),
      code: e.code,
      message: e.message,
    );
  }
}

/// Write [value] and immediately verify the stored value can be read back.
///
/// This is used for DB encryption keys, where a write that only reaches
/// Android's in-memory `SharedPreferences` cache can create an unrecoverable
/// orphaned encrypted database if the process dies before the XML flush.
@useResult
Future<SecureWriteResult> safeSecureWriteVerified(
  String key,
  String value, {
  FlutterSecureStorage storage = secureStorage,
}) async {
  final write = await safeSecureWrite(key, value, storage: storage);
  if (!write.ok) return write;

  final verify = await safeSecureRead(key, storage: storage);
  if (!verify.ok) {
    if (_shouldRetryVerifiedWriteFailureInMacLegacyKeychain(storage, verify)) {
      debugPrint(
        '[SECURE_STORAGE] verified write read-back failed in the '
        'data-protection keychain; routing key "$key" into the LEGACY login '
        'keychain (weaker, Time-Machine-backed). Debug/dev builds only.',
      );
      return safeSecureWriteVerified(
        key,
        value,
        storage: _macLegacySecureStorage,
      );
    }
    return SecureWriteResult(
      failure: verify.failure,
      code: verify.code,
      message: verify.message,
    );
  }
  if (verify.value != value) {
    if (verify.value == null &&
        _shouldRetryVerifiedWriteInMacLegacyKeychain(storage)) {
      debugPrint(
        '[SECURE_STORAGE] verified write read back null in the '
        'data-protection keychain; routing key "$key" into the LEGACY login '
        'keychain (weaker, Time-Machine-backed). Debug/dev builds only.',
      );
      return safeSecureWriteVerified(
        key,
        value,
        storage: _macLegacySecureStorage,
      );
    }
    return const SecureWriteResult(
      failure: SecureStorageFailure.unknown,
      code: 'PrismSecureStorageVerifyMismatch',
      message: 'Secure-storage write verification read back a different value',
    );
  }
  return const SecureWriteResult();
}

@useResult
Future<SecureWriteResult?> _commitAndroidSecureStoragePrefs() async {
  if (kIsWeb || !Platform.isAndroid) return null;
  try {
    await _nativeSecureStorageChannel.invokeMethod<void>(
      'commitFlutterSecureStorage',
    );
    return null;
  } on PlatformException catch (e) {
    return SecureWriteResult(
      failure: classifySecureStorageError(e),
      code: e.code,
      message: e.message,
    );
  } on MissingPluginException catch (e) {
    return SecureWriteResult(
      failure: SecureStorageFailure.unknown,
      code: 'MissingPluginException',
      message: e.message,
    );
  }
}

/// Collect native secure-storage backend state for user-shareable diagnostics.
///
/// On Android this includes FlutterSecureStorage SharedPreferences namespace
/// presence plus relevant Android Keystore aliases. On Apple platforms it
/// reports the existing native reset-key presence map. Unsupported platforms
/// return null so diagnostic JSON can distinguish "not available" from
/// "probe failed".
Future<Map<String, dynamic>?> collectNativeSecureStorageDiagnostics() async {
  if (kIsWeb) return null;
  final supported = Platform.isAndroid || Platform.isIOS || Platform.isMacOS;
  if (!supported) return null;

  try {
    final raw = await _nativeSecureStorageChannel
        .invokeMapMethod<String, dynamic>('hasPrismResetKeys');
    return raw == null ? null : Map<String, dynamic>.from(raw);
  } on MissingPluginException {
    return null;
  } on PlatformException catch (e) {
    return <String, dynamic>{'error_code': e.code, 'error_message': e.message};
  } catch (e) {
    return <String, dynamic>{'error': e.toString()};
  }
}

/// Delete [key] from secure storage, classifying any [PlatformException] into
/// a [SecureDeleteResult].
@useResult
Future<SecureDeleteResult> safeSecureDelete(
  String key, {
  FlutterSecureStorage storage = secureStorage,
}) async {
  try {
    final injected = SecureStorageFaultInjector.take(
      SecureStorageFaultOperation.delete,
      key: key,
    );
    if (injected != null) throw injected;
    await runLockedSecureStorageOp(() => storage.delete(key: key));
    return const SecureDeleteResult();
  } on PlatformException catch (e) {
    if (_shouldTryMacLegacyKeychain(e, storage)) {
      return _deleteMacLegacyKeyIfPresent(key);
    }
    return SecureDeleteResult(
      failure: classifySecureStorageError(e),
      code: e.code,
      message: e.message,
    );
  }
}

/// Delete every entry from secure storage, classifying any [PlatformException]
/// into a [SecureDeleteResult].
@useResult
Future<SecureDeleteResult> safeSecureDeleteAll({
  FlutterSecureStorage storage = secureStorage,
}) async {
  try {
    final injected = SecureStorageFaultInjector.take(
      SecureStorageFaultOperation.deleteAll,
    );
    if (injected != null) throw injected;
    await runLockedSecureStorageOp(() => storage.deleteAll());
    if (_shouldProbeMacLegacyKeychain(storage)) {
      return await _deleteAllMacLegacyKeychainEntries();
    }
    return const SecureDeleteResult();
  } on PlatformException catch (e) {
    if (_shouldTryMacLegacyKeychain(e, storage)) {
      return _deleteAllMacLegacyKeychainEntries();
    }
    return SecureDeleteResult(
      failure: classifySecureStorageError(e),
      code: e.code,
      message: e.message,
    );
  }
}

bool _shouldTryMacLegacyKeychain(
  PlatformException e,
  FlutterSecureStorage storage,
) {
  if (identical(storage, _macLegacySecureStorage)) return false;
  if (kIsWeb) return false;
  if (!Platform.isMacOS && !debugForceMacSecureStorageEntitlementFallback) {
    return false;
  }
  return _isMissingEntitlement(e) || _isMacDataProtectionKeychainParamError(e);
}

bool _shouldProbeMacLegacyKeychain(FlutterSecureStorage storage) {
  if (identical(storage, _macLegacySecureStorage)) return false;
  if (kIsWeb) return false;
  return Platform.isMacOS || debugForceMacSecureStorageEntitlementFallback;
}

/// Whether a WRITE that hit a macOS entitlement/param error may be rerouted
/// into the weaker legacy login keychain.
///
/// Reads and deletes from the legacy keychain are always permitted (existing
/// secrets may live there and must remain accessible / removable). But routing
/// a NEW secret into `usesDataProtectionKeychain: false` storage is a security
/// downgrade (weaker isolation, Time-Machine-backed) and is a known dev-signing
/// artifact (the "Prism Dev" build drops keychain-access-groups). We therefore
/// gate the legacy-WRITE fallback to debug/dev builds only; release builds fail
/// closed and surface the classified error instead of silently degrading.
bool _shouldTryMacLegacyKeychainForWrite(
  PlatformException e,
  FlutterSecureStorage storage,
) {
  if (!kDebugMode && !debugForceMacSecureStorageEntitlementFallback) {
    return false;
  }
  return _shouldTryMacLegacyKeychain(e, storage);
}

bool _shouldRetryVerifiedWriteInMacLegacyKeychain(
  FlutterSecureStorage storage,
) {
  if (!kDebugMode && !debugForceMacSecureStorageEntitlementFallback) {
    return false;
  }
  return _shouldProbeMacLegacyKeychain(storage);
}

bool _shouldRetryVerifiedWriteFailureInMacLegacyKeychain(
  FlutterSecureStorage storage,
  SecureReadResult verify,
) {
  if (!_shouldRetryVerifiedWriteInMacLegacyKeychain(storage)) return false;
  return _isMissingEntitlementText(verify.code, verify.message) ||
      _isMacDataProtectionKeychainParamText(verify.code, verify.message);
}

bool _isMissingEntitlement(PlatformException e) {
  final details = e.details;
  if (details is int && details == -34018) return true;
  return _isMissingEntitlementText(e.code, e.message);
}

bool _isMacDataProtectionKeychainParamError(PlatformException e) {
  final details = e.details;
  if (details is int && details == -50) return true;
  return _isMacDataProtectionKeychainParamText(e.code, e.message);
}

bool _isMissingEntitlementText(String? rawCode, String? rawMessage) {
  final message = rawMessage?.toLowerCase() ?? '';
  final code = rawCode?.toLowerCase() ?? '';
  return code.contains('-34018') ||
      message.contains('-34018') ||
      message.contains('missingentitlement') ||
      message.contains('missing entitlement') ||
      message.contains('required entitlement');
}

bool _isMacDataProtectionKeychainParamText(
  String? rawCode,
  String? rawMessage,
) {
  final message = rawMessage?.toLowerCase() ?? '';
  final code = rawCode?.toLowerCase() ?? '';
  return code.contains('-50') ||
      message.contains('-50') ||
      code.contains('errsecparam') ||
      message.contains('errsecparam') ||
      message.contains('parameters passed to a function were not valid');
}

@useResult
Future<SecureDeleteResult> _deleteMacLegacyKeyIfPresent(String key) async {
  try {
    final existing = await runLockedSecureStorageOp(
      () => _macLegacySecureStorage.read(key: key),
    );
    if (existing == null) return const SecureDeleteResult();
    await runLockedSecureStorageOp(() => _macLegacySecureStorage.delete(key: key));
    return const SecureDeleteResult();
  } on PlatformException catch (e) {
    return SecureDeleteResult(
      failure: classifySecureStorageError(e),
      code: e.code,
      message: e.message,
    );
  }
}

@useResult
Future<SecureDeleteResult> _deleteAllMacLegacyKeychainEntries() async {
  try {
    await runLockedSecureStorageOp(() => _macLegacySecureStorage.deleteAll());
    return const SecureDeleteResult();
  } on PlatformException {
    // Fall back to per-entry deletion for plugin versions whose deleteAll
    // query is rejected but read/delete still work.
  }

  try {
    final entries = await runLockedSecureStorageOp(
      () => _macLegacySecureStorage.readAll(),
    );
    for (final key in entries.keys) {
      await runLockedSecureStorageOp(() => _macLegacySecureStorage.delete(key: key));
    }
    return const SecureDeleteResult();
  } on PlatformException catch (e) {
    return SecureDeleteResult(
      failure: classifySecureStorageError(e),
      code: e.code,
      message: e.message,
    );
  }
}

/// One-time migration: rewrite relay URL from old domain to new one.
/// Safe to remove once all devices have launched with this build.
///
/// Wrapped via [safeSecureRead] / [safeSecureWrite] so a cipher failure on
/// the relay-URL slot cannot crash boot. The relay URL is reconstructable
/// (users can re-pair); skip the migration on any read/write failure.
Future<void> migrateRelayUrl() async {
  const key = 'prism_sync.relay_url';
  final read = await safeSecureRead(key);
  if (!read.ok) {
    // Cipher / transient / unknown — skip the migration. Relay URL is
    // reconstructable on the next successful pair.
    return;
  }
  final stored = read.value;
  if (stored == null) return;

  // The URL is stored base64-encoded. Decode, check, re-encode.
  const oldUrl = 'https://prismrelay.neatkit.xyz';
  const newUrl = 'https://sync.prismplural.com';

  String decoded;
  try {
    decoded = String.fromCharCodes(base64Decode(stored));
  } catch (_) {
    decoded = stored; // plain text fallback
  }

  if (decoded == oldUrl) {
    // Write failure is non-fatal — the migration will be retried next boot.
    // ignore: unused_result -- retried next boot, see comment above.
    await safeSecureWrite(key, base64Encode(utf8.encode(newUrl)));
  }
}

/// Read every keychain entry whose key starts with [prefix].
///
/// Used by sync setup/reset paths that need to operate on the entire
/// `prism_sync.*` namespace without hardcoding the key list (which silently
/// goes stale when new transient pairing keys are added).
Future<Map<String, String>> readPrefixed(String prefix) async {
  final result = await safeSecureReadAll();
  if (!result.ok) {
    throw StateError(
      'secure storage readAll failed '
      '(failure=${result.failure?.name ?? 'unknown'}, code=${result.code}, '
      'message=${result.message})',
    );
  }
  return Map.fromEntries(
    result.entries.entries.where((e) => e.key.startsWith(prefix)),
  );
}
