// lib/services/backup/backup_file_io.dart
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

import 'backup_codec.dart';

/// Upper bound for an importable backup; larger files are refused before
/// any bytes are read.
const int kMaxBackupBytes = 100 * 1024 * 1024;

/// Thin seam over file_picker so widget tests inject fakes instead of
/// mocking platform channels.
class BackupFileIO {
  const BackupFileIO();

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
    // content:// on Android, blob/http(s) on web) instead of the old
    // String path. Only file-backed schemes convert to a path; anything
    // else travels through as its string form so the caller can still
    // surface where the artifact went.
    final uri = await FilePicker.saveFile(
      fileName: fileName,
      bytes: Uint8List.fromList(bytes),
    );
    if (uri == null) return null;
    if (uri.scheme.isEmpty || uri.scheme == 'file') {
      final path = uri.toFilePath();
      final file = File(path);
      if (!await file.exists()) {
        throw const BackupFormatException('Backup file missing after write');
      }
      final written = await file.readAsBytes();
      if (written.isEmpty) {
        throw const BackupFormatException('Backup file is empty after write');
      }
      decodeBackupBytes(written);
      return path;
    }
    return uri.toString();
  }

  /// Picks a directory for local automatic backups; returns null if cancelled.
  Future<String?> pickBackupDirectory() async {
    final uri = await FilePicker.pickDirectory(
      dialogTitle: 'Select backup folder',
    );
    if (uri == null) return null;
    if (uri.scheme.isEmpty || uri.scheme == 'file') {
      final path = uri.toFilePath();
      final file = File(path);
      if (!await file.exists()) {
        throw const BackupFormatException('Backup file missing after write');
      }
      final written = await file.readAsBytes();
      if (written.isEmpty) {
        throw const BackupFormatException('Backup file is empty after write');
      }
      decodeBackupBytes(written);
      return path;
    }
    return uri.toString();
  }
}
