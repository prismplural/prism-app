import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:prism_plurality/core/reset/full_reset_service.dart';

/// Recover from a damaged SharedPreferences file on Windows and Linux.
///
/// Both plugins keep every preference in one JSON file that is rewritten in
/// place, so a power cut or crash can leave it unparseable (typically filled
/// with NUL bytes). From then on every `SharedPreferences.getInstance()` throws
/// a [FormatException]: startup falls into the "existing data" recovery screen,
/// and neither continuing nor erasing can succeed, although the databases and
/// their keys are intact.
///
/// The damaged file is kept beside the original with a `.damaged-…` suffix. Its
/// existence proves Prism has launched here before, so the replacement keeps
/// the install marker. Returns whether a repair was made; never throws.
///
/// Must run before anything reads SharedPreferences.
Future<bool> repairDamagedDesktopPreferences({Directory? directory}) async {
  if (directory == null &&
      (kIsWeb || !(Platform.isWindows || Platform.isLinux))) {
    return false;
  }
  try {
    final dir = directory ?? await getApplicationSupportDirectory();
    final file = File(p.join(dir.path, 'shared_preferences.json'));
    if (!await file.exists()) return false;

    // A read error (locked, permissions) is not damage; leave the file alone.
    final bytes = await file.readAsBytes();
    // The plugins treat an empty file as "no preferences".
    if (bytes.isEmpty) return false;
    try {
      if (jsonDecode(utf8.decode(bytes)) is Map) return false;
    } on FormatException {
      // Damaged: fall through to the repair.
    }

    final stamp = DateTime.now().millisecondsSinceEpoch;
    await file.rename('${file.path}.damaged-$stamp');
    await file.writeAsString(
      jsonEncode({'flutter.$kFreshInstallSentinelKey': true}),
      flush: true,
    );
    debugPrint('[BOOT] Damaged preferences file set aside and recreated');
    return true;
  } catch (e) {
    debugPrint('[BOOT] Preferences repair failed (non-fatal): $e');
    return false;
  }
}
