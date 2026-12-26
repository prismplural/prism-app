import 'dart:convert';
import 'dart:isolate';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:hashlib/hashlib.dart' as hashlib;
import 'package:local_auth/local_auth.dart';
import 'package:prism_plurality/core/services/keychain_degraded_state.dart';
import 'package:prism_plurality/core/services/secure_storage.dart';
import 'package:synchronized/synchronized.dart';

/// Keys used in secure storage for PIN lock.
const _pinHashKey = 'prism.pin_hash';
const _pinSaltKey = 'prism.pin_salt';
const _pinHashVersionKey = 'prism.pin_hash_version';

/// Serializes whole reads and writes of the hash/salt/version tuple. The keys
/// are written separately and hashing yields, so overlapping operations could
/// pair a hash with the wrong salt. Assumes every caller is on the main
/// isolate; not reentrant, so locked methods call only the unlocked helpers.
final Lock _pinSlotLock = Lock();

/// Counts boots observed while a legacy (SHA-256, version 1) PIN slot is still
/// present and un-migrated. Used by [enforceLegacyPinMigrationPolicy] to
/// force-invalidate the weak slot after [_legacyPinForceMigrateBoots] boots
/// without a successful unlock (which would otherwise migrate it inline).
const _legacyPinBootCounterKey = 'prism.pin_legacy_boot_count';

/// Number of boots a legacy SHA-256 PIN slot is tolerated before it is
/// force-invalidated. A user who actually unlocks during this window migrates
/// to Argon2id inline (in [verifyStoredPin]) and never trips this path; this
/// only catches slots that linger because the user never unlocks (biometric
/// only / background sync). Chosen high enough to never lock out a legit user
/// mid-use, low enough to bound the weak-hash exposure window.
const _legacyPinForceMigrateBoots = 10;

/// Service for PIN lock and biometric authentication.
class PinLockService {
  PinLockService({
    LocalAuthentication? localAuth,
    KeychainDegradedStateService? degradedState,
  })  : _localAuth = localAuth ?? LocalAuthentication(),
        _degradedState = degradedState ?? KeychainDegradedStateService();

  final LocalAuthentication _localAuth;
  final KeychainDegradedStateService _degradedState;

  /// Inspect a [SecureReadResult] / [SecureWriteResult] / [SecureDeleteResult]
  /// for a cipher failure and mark the PIN slot as `unreadable` so the
  /// degraded-state banner (§7/§8) can surface a "set a new PIN" prompt on
  /// the next UI traversal. Cipher failures on the PIN slot are terminal —
  /// the blob cannot be decrypted, so the saved PIN is effectively gone.
  Future<void> _markPinUnreadableIfCipher(
    SecureStorageFailure? failure,
    String op,
  ) async {
    if (failure == SecureStorageFailure.cipher) {
      debugPrint(
        '[PIN_LOCK] Cipher failure during $op — marking PIN slot unreadable',
      );
      await _degradedState.updateSlot('pin', SlotState.unreadable);
    }
  }

  // ---------------------------------------------------------------------------
  // PIN hashing
  // ---------------------------------------------------------------------------

  /// Hash a PIN with a salt using SHA-256 (legacy, kept for migration).
  List<int> hashPin(String pin, String salt) {
    return sha256.convert(utf8.encode(salt + pin)).bytes;
  }

  /// Hash a PIN with Argon2id (slow hash, resistant to brute force).
  static List<int> hashPinArgon2id(String pin, String salt) {
    final pinBytes = Uint8List.fromList(utf8.encode(pin));
    try {
      return hashPinArgon2idBytes(pinBytes, salt);
    } finally {
      pinBytes.fillRange(0, pinBytes.length, 0);
    }
  }

  /// Hash PIN bytes with Argon2id (slow hash, resistant to brute force).
  static List<int> hashPinArgon2idBytes(List<int> pinBytes, String salt) {
    final argon2 = hashlib.Argon2(
      hashLength: 32,
      iterations: 3,
      memorySizeKB: 19456, // 19 MB — mobile-friendly
      parallelism: 1,
      type: hashlib.Argon2Type.argon2id,
      salt: utf8.encode(salt),
    );
    final output = argon2.convert(pinBytes);
    return output.bytes;
  }

  /// [hashPinArgon2idBytes] on a helper isolate. The lock screen verifies as
  /// the app resumes, and a long main-thread stall there risks an iOS watchdog
  /// kill. Static so the closure doesn't capture the service.
  static Future<List<int>> hashPinArgon2idBytesOffMainIsolate(
    List<int> pinBytes,
    String salt,
  ) {
    return Isolate.run(() => hashPinArgon2idBytes(pinBytes, salt));
  }

  static Future<List<int>> _hashPinArgon2idOffMainIsolate(
    String pin,
    String salt,
  ) async {
    final pinBytes = Uint8List.fromList(utf8.encode(pin));
    try {
      return await hashPinArgon2idBytesOffMainIsolate(pinBytes, salt);
    } finally {
      pinBytes.fillRange(0, pinBytes.length, 0);
    }
  }

  /// Constant-time comparison of two byte lists.
  bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var result = 0;
    for (var i = 0; i < a.length; i++) {
      result |= a[i] ^ b[i];
    }
    return result == 0;
  }

  /// Verify a PIN against a stored hash and salt.
  bool verifyPin(String pin, List<int> storedHash, String salt) {
    final computed = hashPin(pin, salt);
    return _constantTimeEquals(computed, storedHash);
  }

  // ---------------------------------------------------------------------------
  // Secure storage
  // ---------------------------------------------------------------------------

  /// Generate a random 16-byte salt as hex.
  String _generateSalt() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  /// Store a new PIN (hashed with Argon2id) in secure storage.
  ///
  /// Writes version key first so that if a partial write occurs (e.g., app
  /// crash after hash but before salt), verifyStoredPin won't misinterpret
  /// an Argon2id hash as legacy SHA-256.
  Future<void> storePin(String pin) async {
    final pinBytes = Uint8List.fromList(utf8.encode(pin));
    try {
      await storePinBytes(pinBytes);
    } finally {
      pinBytes.fillRange(0, pinBytes.length, 0);
    }
  }

  /// Store new PIN bytes (hashed with Argon2id) in secure storage.
  ///
  /// Each write is wrapped via [safeSecureWrite] so a platform exception
  /// surfaces as a `SecureWriteResult` rather than escaping; on cipher
  /// failure the PIN slot is marked unreadable so the next launch prompts
  /// the user to set a new PIN (per §8). On successful write the slot is
  /// implicitly recovered — clearing the `unreadable` flag is the caller's
  /// responsibility once they've validated the new PIN end-to-end.
  Future<void> storePinBytes(List<int> pinBytes) =>
      _pinSlotLock.synchronized(() => _storePinBytesUnlocked(pinBytes));

  Future<void> _storePinBytesUnlocked(List<int> pinBytes) async {
    final salt = _generateSalt();
    final hash = await hashPinArgon2idBytesOffMainIsolate(pinBytes, salt);
    final hashBase64 = base64Encode(Uint8List.fromList(hash));
    final v = await safeSecureWrite(_pinHashVersionKey, '2');
    await _markPinUnreadableIfCipher(v.failure, 'storePinBytes:version');
    final h = await safeSecureWrite(_pinHashKey, hashBase64);
    await _markPinUnreadableIfCipher(h.failure, 'storePinBytes:hash');
    final s = await safeSecureWrite(_pinSaltKey, salt);
    await _markPinUnreadableIfCipher(s.failure, 'storePinBytes:salt');
    if (v.ok && h.ok && s.ok) {
      // Restore the slot to healthy — caller's new PIN landed cleanly.
      await _degradedState.updateSlot('pin', SlotState.ok);
    }
  }

  /// Clear the stored PIN.
  ///
  /// Cleanup-style deletes — failures here are non-fatal; the slot is either
  /// already gone or will be overwritten on the next setPin.
  Future<void> clearPin() => _pinSlotLock.synchronized(_clearPinUnlocked);

  Future<void> _clearPinUnlocked() async {
    // TODO(pin-storage): should clearPin report a failed delete instead of
    // completing as if the PIN were removed?
    // ignore: unused_result
    await safeSecureDelete(_pinHashKey);
    // TODO(pin-storage): as above.
    // ignore: unused_result
    await safeSecureDelete(_pinSaltKey);
    // TODO(pin-storage): as above.
    // ignore: unused_result
    await safeSecureDelete(_pinHashVersionKey);
  }

  /// Check whether a PIN is currently set.
  ///
  /// Treats a cipher failure as "no PIN" (the slot is effectively gone) and
  /// flags the slot unreadable so the UI can surface the recovery prompt.
  Future<bool> isPinSet() {
    return _pinSlotLock.synchronized(() async {
      final read = await safeSecureRead(_pinHashKey);
      await _markPinUnreadableIfCipher(read.failure, 'isPinSet');
      final hash = read.value;
      return hash != null && hash.isNotEmpty;
    });
  }

  /// Verify a PIN attempt against the stored hash.
  ///
  /// Supports both legacy SHA-256 (version 1) and Argon2id (version 2).
  /// On successful legacy verification, automatically migrates to Argon2id.
  ///
  /// A cipher failure reading either slot is reported via the degraded-state
  /// service and treated as "no stored PIN" — the call returns false rather
  /// than propagating the platform exception. The user lands in the
  /// set-new-PIN recovery path on the next launch.
  Future<bool> verifyStoredPin(String pin) =>
      _pinSlotLock.synchronized(() => _verifyStoredPinUnlocked(pin));

  Future<bool> _verifyStoredPinUnlocked(String pin) async {
    final hashRead = await safeSecureRead(_pinHashKey);
    await _markPinUnreadableIfCipher(hashRead.failure, 'verifyStoredPin:hash');
    final saltRead = await safeSecureRead(_pinSaltKey);
    await _markPinUnreadableIfCipher(saltRead.failure, 'verifyStoredPin:salt');
    final hashBase64 = hashRead.value;
    final salt = saltRead.value;
    if (hashBase64 == null || salt == null) return false;

    final storedHash = base64Decode(hashBase64);
    final versionRead = await safeSecureRead(_pinHashVersionKey);
    await _markPinUnreadableIfCipher(
      versionRead.failure,
      'verifyStoredPin:version',
    );
    final version = versionRead.value;

    if (version == '2') {
      // Argon2id verification — no fallback to SHA-256 since the stored
      // hash is Argon2id format and SHA-256 comparison would always fail.
      try {
        final computed = await _hashPinArgon2idOffMainIsolate(pin, salt);
        return _constantTimeEquals(computed, storedHash);
      } catch (_) {
        return false;
      }
    }

    // Legacy SHA-256 verification.
    //
    // DEPRECATION PLAN: this branch (and [verifyPin]/[hashPin]) exists solely to
    // migrate pre-Argon2id installs. [enforceLegacyPinMigrationPolicy] now
    // force-invalidates any legacy slot that lingers past
    // [_legacyPinForceMigrateBoots] boots, so the population of version-1 slots
    // is self-draining. Once telemetry confirms no version-1 slots remain in the
    // field, delete this branch + [verifyPin]/[hashPin] and treat a non-'2'
    // version as "no PIN set" (force re-enrollment).
    if (!verifyPin(pin, storedHash, salt)) return false;

    // Migration: re-hash with Argon2id on successful legacy verification.
    // Best-effort — retry on next unlock if anything fails.
    try {
      final newHash = await _hashPinArgon2idOffMainIsolate(pin, salt);
      final newHashBase64 = base64Encode(Uint8List.fromList(newHash));
      // TODO(pin-storage): a failed write leaves a mixed hash/version pair;
      // should the migration abort and keep the legacy verifier?
      // ignore: unused_result
      await safeSecureWrite(_pinHashKey, newHashBase64);
      // TODO(pin-storage): as above.
      // ignore: unused_result
      await safeSecureWrite(_pinHashVersionKey, '2');
      // Migrated inline — clear the force-migrate boot counter.
      // TODO(pin-storage): does a stale boot counter matter if this fails?
      // ignore: unused_result
      await safeSecureDelete(_legacyPinBootCounterKey);
    } catch (_) {
      // Migration failed — will retry on next unlock. SHA-256 still works.
    }

    return true;
  }

  /// Force-migration guard for legacy (SHA-256, version-1) PIN slots.
  ///
  /// Call once per boot (before the lock screen is shown). A legacy slot is
  /// normally upgraded to Argon2id inline by [verifyStoredPin] on the next
  /// successful unlock — but a user who never unlocks (biometric-only, or
  /// background-sync-only) keeps a salted SHA-256 of a 4–6 digit PIN
  /// (~microseconds to brute-force offline) in the keychain indefinitely.
  ///
  /// This method bounds that exposure: each boot a legacy slot is still present,
  /// a counter is incremented; after [_legacyPinForceMigrateBoots] boots the
  /// legacy slot is **invalidated** (hash + salt + version cleared) so the next
  /// PIN the user sets is stored as Argon2id.
  ///
  /// This does NOT lock a legit user out of their data: the PIN lock is a
  /// presentation-layer deterrent (at-rest keys do not depend on it), so
  /// clearing the slot simply re-prompts for a fresh PIN at the lock screen
  /// rather than destroying anything. Returns `true` iff a legacy slot was
  /// force-invalidated on this call.
  Future<bool> enforceLegacyPinMigrationPolicy() =>
      _pinSlotLock.synchronized(_enforceLegacyPinMigrationPolicyUnlocked);

  Future<bool> _enforceLegacyPinMigrationPolicyUnlocked() async {
    final versionRead = await safeSecureRead(_pinHashVersionKey);
    await _markPinUnreadableIfCipher(
      versionRead.failure,
      'enforceLegacyPinMigrationPolicy:version',
    );

    final hashRead = await safeSecureRead(_pinHashKey);
    final hasPin = hashRead.ok && (hashRead.value?.isNotEmpty ?? false);

    // No PIN, or already Argon2id → nothing to migrate. Reset the counter so a
    // future legacy slot starts its window fresh.
    if (!hasPin || versionRead.value == '2') {
      // TODO(pin-storage): does a stale boot counter matter if this fails?
      // ignore: unused_result
      await safeSecureDelete(_legacyPinBootCounterKey);
      return false;
    }

    // Legacy slot present. Bump the boot counter.
    final counterRead = await safeSecureRead(_legacyPinBootCounterKey);
    final current = int.tryParse(counterRead.value ?? '0') ?? 0;
    final next = current + 1;

    if (next >= _legacyPinForceMigrateBoots) {
      debugPrint(
        '[PIN_LOCK] Legacy SHA-256 PIN slot survived $next boots without an '
        'unlock-migration — force-invalidating it; user will re-enroll an '
        'Argon2id PIN at the lock screen.',
      );
      await _clearPinUnlocked();
      // TODO(pin-storage): does a stale boot counter matter if this fails?
      // ignore: unused_result
      await safeSecureDelete(_legacyPinBootCounterKey);
      // Surface the slot as needing re-entry via the degraded-state banner.
      await _degradedState.updateSlot('pin', SlotState.unreadable);
      return true;
    }

    // TODO(pin-storage): should a failed counter write be reported?
    // ignore: unused_result
    await safeSecureWrite(_legacyPinBootCounterKey, next.toString());
    return false;
  }

  // ---------------------------------------------------------------------------
  // Biometric
  // ---------------------------------------------------------------------------

  /// Check whether the device supports biometric authentication.
  Future<bool> isBiometricAvailable() async {
    try {
      final canCheck = await _localAuth.canCheckBiometrics;
      final isDeviceSupported = await _localAuth.isDeviceSupported();
      return canCheck && isDeviceSupported;
    } catch (_) {
      return false;
    }
  }

  /// Prompt for biometric authentication. Returns true if successful.
  Future<bool> authenticateBiometric() async {
    try {
      return await _localAuth.authenticate(
        localizedReason: 'Unlock Prism',
        persistAcrossBackgrounding: true,
        biometricOnly: true,
      );
    } catch (_) {
      return false;
    }
  }
}
