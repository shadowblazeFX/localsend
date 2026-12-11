import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:localsend_app/util/native/directories.dart';
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart' as path_provider;

enum FileSortField {
  name,
  size,
  modified,
  type,
}

class StorageShortcut {
  final String label;
  final String path;
  final bool isExternal;

  const StorageShortcut({
    required this.label,
    required this.path,
    this.isExternal = false,
  });
}

class FluffyFileItem {
  final String path;
  final String name;
  final bool isDirectory;
  final int size;
  final DateTime modified;

  const FluffyFileItem({
    required this.path,
    required this.name,
    required this.isDirectory,
    required this.size,
    required this.modified,
  });

  String get extension {
    if (isDirectory) return '';
    return p.extension(name).toLowerCase();
  }
}

class FluffyFileService {
  static Future<List<StorageShortcut>> getStorageShortcuts() async {
    final shortcuts = <StorageShortcut>[];
    final seen = <String>{};

    void addIfExists(String label, String dirPath, {bool isExternal = false}) {
      final normalized = p.normalize(dirPath);
      if (seen.contains(normalized)) return;
      if (Directory(normalized).existsSync()) {
        seen.add(normalized);
        shortcuts.add(StorageShortcut(label: label, path: normalized, isExternal: isExternal));
      }
    }

    if (checkPlatform([TargetPlatform.android])) {
      addIfExists('Internal', '/storage/emulated/0');
      addIfExists('Downloads', '/storage/emulated/0/Download');
      addIfExists('Documents', '/storage/emulated/0/Documents');
      addIfExists('Pictures', '/storage/emulated/0/Pictures');
      addIfExists('DCIM', '/storage/emulated/0/DCIM');
      addIfExists('Movies', '/storage/emulated/0/Movies');
      addIfExists('Music', '/storage/emulated/0/Music');

      // Detect removable SD cards / USB OTG volumes under /storage
      try {
        final storageDir = Directory('/storage');
        if (storageDir.existsSync()) {
          for (final entry in storageDir.listSync()) {
            if (entry is Directory) {
              final name = p.basename(entry.path);
              if (name != 'emulated' && name != 'self') {
                addIfExists('SD ($name)', entry.path, isExternal: true);
              }
            }
          }
        }
      } catch (_) {
        // Ignore restricted /storage enumeration
      }

      if (shortcuts.isEmpty) {
        final defaultDir = await getDefaultDestinationDirectory();
        addIfExists('Downloads', defaultDir);
      }
      return shortcuts;
    }

    final defaultDownload = await getDefaultDestinationDirectory();
    addIfExists('Downloads', defaultDownload);

    final home = Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];
    if (home != null && home.isNotEmpty) {
      addIfExists('Home', home);
      addIfExists('Desktop', p.join(home, 'Desktop'));
      addIfExists('Documents', p.join(home, 'Documents'));
      addIfExists('Pictures', p.join(home, 'Pictures'));
      addIfExists('Videos', p.join(home, 'Videos'));
      addIfExists('Music', p.join(home, 'Music'));
    }

    try {
      final appDocs = await path_provider.getApplicationDocumentsDirectory();
      addIfExists('App Docs', appDocs.path);
    } catch (_) {}

    return shortcuts;
  }

  static Future<String> getInitialDirectory() async {
    if (checkPlatform([TargetPlatform.android])) {
      final internal = Directory('/storage/emulated/0');
      if (internal.existsSync()) {
        return internal.path;
      }
    }
    return getDefaultDestinationDirectory();
  }

  /// Checks whether [dirPath] can actually be written to (e.g., before setting as receive destination).
  static Future<bool> isDirectoryWritable(String dirPath) async {
    final probe = File(p.join(dirPath, '.localsend_fluffy_write_test_${DateTime.now().microsecondsSinceEpoch}'));
    try {
      await probe.writeAsBytes(const <int>[], flush: true);
      await probe.delete();
      return true;
    } catch (_) {
      try {
        if (await probe.exists()) {
          await probe.delete();
        }
      } catch (_) {}
      return false;
    }
  }

  static Future<List<FluffyFileItem>> listDirectory(
    String dirPath, {
    required FileSortField sortField,
    required bool ascending,
    required bool showHidden,
  }) async {
    final dir = Directory(dirPath);
    final items = <FluffyFileItem>[];

    await for (final entity in dir.list(followLinks: false)) {
      final name = p.basename(entity.path);
      if (!showHidden && name.startsWith('.')) {
        continue;
      }
      try {
        final stat = await entity.stat();
        final isDir = stat.type == FileSystemEntityType.directory;
        items.add(
          FluffyFileItem(
            path: entity.path,
            name: name,
            isDirectory: isDir,
            size: isDir ? 0 : stat.size,
            modified: stat.modified,
          ),
        );
      } catch (_) {
        // Skip unreadable entries
      }
    }

    sortItems(items, sortField: sortField, ascending: ascending);
    return items;
  }

  static void sortItems(
    List<FluffyFileItem> items, {
    required FileSortField sortField,
    required bool ascending,
  }) {
    items.sort((a, b) {
      if (a.isDirectory != b.isDirectory) {
        return a.isDirectory ? -1 : 1;
      }
      int cmp;
      switch (sortField) {
        case FileSortField.name:
          cmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        case FileSortField.size:
          cmp = a.size.compareTo(b.size);
        case FileSortField.modified:
          cmp = a.modified.compareTo(b.modified);
        case FileSortField.type:
          cmp = a.extension.compareTo(b.extension);
          if (cmp == 0) {
            cmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
          }
      }
      return ascending ? cmp : -cmp;
    });
  }

  /// Recursive search matching folders AND files (Fluffy-style), capped at [maxResults].
  static Future<List<FluffyFileItem>> searchRecursive(
    String rootDirPath,
    String query, {
    required bool showHidden,
    int maxResults = 300,
  }) async {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return const [];

    final results = <FluffyFileItem>[];
    final queue = <Directory>[Directory(rootDirPath)];

    while (queue.isNotEmpty && results.length < maxResults) {
      final current = queue.removeAt(0);
      try {
        await for (final entity in current.list(followLinks: false)) {
          if (results.length >= maxResults) break;
          final name = p.basename(entity.path);
          if (!showHidden && name.startsWith('.')) continue;

          final isDir = entity is Directory;
          if (isDir) {
            queue.add(entity);
          }

          if (name.toLowerCase().contains(q)) {
            try {
              final stat = await entity.stat();
              results.add(
                FluffyFileItem(
                  path: entity.path,
                  name: name,
                  isDirectory: isDir,
                  size: isDir ? 0 : stat.size,
                  modified: stat.modified,
                ),
              );
            } catch (_) {}
          }
        }
      } catch (_) {
        // Skip folders without read permission
      }
    }

    return results;
  }

  static Future<Directory> createDirectory(String parentPath, String folderName) async {
    final cleanName = folderName.trim();
    if (cleanName.isEmpty || cleanName == '.' || cleanName == '..' || cleanName.contains('/') || cleanName.contains('\\')) {
      throw const FormatException('Invalid folder name');
    }
    final targetPath = p.join(parentPath, cleanName);
    if (await FileSystemEntity.type(targetPath) != FileSystemEntityType.notFound) {
      throw FileSystemException('An item named "$cleanName" already exists', targetPath);
    }
    return Directory(targetPath).create(recursive: true);
  }

  static Future<void> renameEntity(String sourcePath, String newName) async {
    final cleanName = newName.trim();
    if (cleanName.isEmpty || cleanName == '.' || cleanName == '..' || cleanName.contains('/') || cleanName.contains('\\')) {
      throw const FormatException('Invalid name');
    }
    final targetPath = p.join(p.dirname(sourcePath), cleanName);
    if (p.equals(sourcePath, targetPath)) return;
    if (await FileSystemEntity.type(targetPath) != FileSystemEntityType.notFound) {
      throw FileSystemException('An item named "$cleanName" already exists', targetPath);
    }
    final type = await FileSystemEntity.type(sourcePath);
    if (type == FileSystemEntityType.directory) {
      await Directory(sourcePath).rename(targetPath);
    } else {
      await File(sourcePath).rename(targetPath);
    }
  }

  static Future<void> deleteEntity(String entityPath) async {
    final type = await FileSystemEntity.type(entityPath);
    if (type == FileSystemEntityType.directory) {
      await Directory(entityPath).delete(recursive: true);
    } else if (type != FileSystemEntityType.notFound) {
      await File(entityPath).delete();
    }
  }

  static Future<void> copyEntity(String sourcePath, String destinationDir) async {
    final type = await FileSystemEntity.type(sourcePath);
    final baseName = p.basename(sourcePath);
    final targetPath = uniqueTargetPath(destinationDir, baseName);

    if (type == FileSystemEntityType.file) {
      await File(sourcePath).copy(targetPath);
    } else if (type == FileSystemEntityType.directory) {
      if (p.equals(sourcePath, destinationDir) || p.isWithin(sourcePath, destinationDir)) {
        throw const FileSystemException('Cannot copy a folder into itself');
      }
      await _copyDirectoryRecursive(Directory(sourcePath), Directory(targetPath));
    }
  }

  static Future<void> moveEntity(String sourcePath, String destinationDir) async {
    final baseName = p.basename(sourcePath);
    final targetPath = uniqueTargetPath(destinationDir, baseName);
    final type = await FileSystemEntity.type(sourcePath);

    if (type == FileSystemEntityType.directory) {
      if (p.equals(sourcePath, destinationDir) || p.isWithin(sourcePath, destinationDir)) {
        throw const FileSystemException('Cannot move a folder into itself');
      }
      try {
        await Directory(sourcePath).rename(targetPath);
      } on FileSystemException {
        await _copyDirectoryRecursive(Directory(sourcePath), Directory(targetPath));
        await Directory(sourcePath).delete(recursive: true);
      }
    } else if (type == FileSystemEntityType.file) {
      try {
        await File(sourcePath).rename(targetPath);
      } on FileSystemException {
        await File(sourcePath).copy(targetPath);
        await File(sourcePath).delete();
      }
    }
  }

  static Future<String> computeSha256(String filePath) async {
    final digest = await sha256.bind(File(filePath).openRead()).first;
    return digest.toString();
  }

  static String uniqueTargetPath(String destinationDir, String fileName) {
    var candidate = p.join(destinationDir, fileName);
    if (!File(candidate).existsSync() && !Directory(candidate).existsSync()) {
      return candidate;
    }

    final ext = p.extension(fileName);
    final stem = ext.isEmpty ? fileName : fileName.substring(0, fileName.length - ext.length);
    int counter = 1;
    while (true) {
      candidate = p.join(destinationDir, '$stem ($counter)$ext');
      if (!File(candidate).existsSync() && !Directory(candidate).existsSync()) {
        return candidate;
      }
      counter++;
    }
  }

  static Future<void> _copyDirectoryRecursive(Directory source, Directory destination) async {
    await destination.create(recursive: true);
    await for (final entity in source.list(followLinks: false)) {
      final newPath = p.join(destination.path, p.basename(entity.path));
      if (entity is Directory) {
        await _copyDirectoryRecursive(entity, Directory(newPath));
      } else if (entity is File) {
        await entity.copy(newPath);
      }
    }
  }
}
