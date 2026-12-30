// lib/services/backup/backup_file_io.dart
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';

import 'backup_codec.dart';

/// Upper bound for an importable backup; larger files are refused before
/// any bytes are read.
const int kMaxBackupBytes = 100 * 1024 * 1024;

/// Thin seam over file_picker so widget tests inject fakes instead of
/// mocking platform channels.
class BackupFileIO {
  const BackupFileIO();

  /// True when [uri] points to an Android Storage Access Framework (SAF)
  /// virtual location rather than a direct POSIX filesystem path.
  ///
  /// `android_file_picker` returns `renamedUri.path` (e.g.
  /// `/document/primary:Download/koma-backup.tachibk` or `/tree/primary:...`)
  /// with an empty scheme; `File(path).exists()` always returns `false` for
  /// those virtual SAF paths even though Android wrote the file successfully.
  @visibleForTesting
  static bool isAndroidSafVirtualUri(Uri uri) {
    if (uri.scheme == 'content') return true;
    if (uri.scheme.isEmpty) {
      final path = uri.path;
      if (path.startsWith('/document/') ||
          path.startsWith('/tree/') ||
          path.startsWith('/msf:')) {
        return true;
      }
    }
    return false;
  }

  /// Validates and converts the [Uri] returned by `FilePicker.saveFile`.
  @visibleForTesting
  static Future<String> finalizeSavedUri(
    Uri uri,
    List<int> bytes, {
    bool? isAndroidOverride,
  }) async {
    if (bytes.isEmpty) {
      throw const BackupFormatException('Backup file is empty after write');
    }
    final isAndroid = isAndroidOverride ?? (!kIsWeb && Platform.isAndroid);
    if (isAndroidSafVirtualUri(uri) ||
        (uri.scheme.isNotEmpty && uri.scheme != 'file')) {
      decodeBackupBytes(bytes);
      return uri.toString();
    }
    final path = uri.toFilePath();
    final file = File(path);
    if (!await file.exists()) {
      if (isAndroid && uri.scheme.isEmpty) {
        // Some OEM Android document providers expose scheme-less virtual paths
        // outside `/document/` and `/tree/`. The native picker already reported
        // a successful write via ContentResolver, so verify the payload bytes
        // directly instead of failing on a non-POSIX stat check.
        decodeBackupBytes(bytes);
        return uri.toString();
      }
      throw const BackupFormatException('Backup file missing after write');
    }
    final written = await file.readAsBytes();
    if (written.isEmpty) {
      throw const BackupFormatException('Backup file is empty after write');
    }
    decodeBackupBytes(written);
    return path;
  }

  /// Converts the [Uri] returned by `FilePicker.pickDirectory` to a usable
  /// directory path or SAF URI string without attempting to read it as a file.
  @visibleForTesting
  static String resolvePickedDirectoryUri(Uri uri) {
    if (uri.scheme == 'file' ||
        (uri.scheme.isEmpty && !isAndroidSafVirtualUri(uri))) {
      return uri.toFilePath();
    }
    return uri.toString();
  }

  /// Returns the picked backup file's absolute path, or null when cancelled.
  Future<String?> pickBackupPath() async {
    // file_picker 13: FilePicker.pickFiles is a static member returning the
    // picked files directly (an EMPTY list means the user cancelled); the
    // native dialog is single-select unless a subclass opts into multi.
    final files = await FilePicker.pickFiles(type: FileType.any);
    if (files.isEmpty) return null;
    return files.first.path;
  }

  /// Reads the backup at [path]; null when it is missing or over
  /// [kMaxBackupBytes]. Byte-reading lives on the seam so widget tests
  /// never touch real file IO (FakeAsync cannot resume dart:io futures).
  Future<List<int>?> readBackupFile(String path) async {
    final file = File(path);
    try {
      if (await file.length() > kMaxBackupBytes) return null;
      return await file.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  /// Saves bytes via the platform save dialog; returns the path or null.
  Future<String?> saveToDevice(String fileName, List<int> bytes) async {
    // file_picker 13: saveFile resolves to a Uri (file:// on desktops,
    // content:// or scheme-less SAF virtual path on Android, blob/http(s) on
    // web). Only genuine POSIX file-backed paths are read back via dart:io.
    final uri = await FilePicker.saveFile(
      fileName: fileName,
      bytes: Uint8List.fromList(bytes),
    );
    if (uri == null) return null;
    return finalizeSavedUri(uri, bytes);
  }

  /// Picks a directory for local automatic backups; returns null if cancelled.
  Future<String?> pickBackupDirectory() async {
    final uri = await FilePicker.pickDirectory(
      dialogTitle: 'Select backup folder',
    );
    if (uri == null) return null;
    return resolvePickedDirectoryUri(uri);
  }
}
