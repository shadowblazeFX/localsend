import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

/// Virtual entry inside an archive opened in Fluffy browser mode.
class FluffyArchiveEntry {
  final String fullPath;
  final String name;
  final bool isDirectory;
  final int size;
  final DateTime? modified;

  const FluffyArchiveEntry({
    required this.fullPath,
    required this.name,
    required this.isDirectory,
    required this.size,
    required this.modified,
  });
}

/// Archive inspection, virtual folder navigation, extraction, and creation
/// inspired by mlm-games/Fluffy with path-traversal protection and background isolate execution.
class FluffyArchiveService {
  static const List<String> supportedExtensions = [
    '.zip',
    '.apk',
    '.jar',
    '.tar',
    '.tar.gz',
    '.tgz',
    '.tar.bz2',
    '.tbz2',
    '.tar.xz',
    '.txz',
  ];

  static bool isSupportedArchive(String filePath) {
    final lower = filePath.toLowerCase();
    for (final ext in supportedExtensions) {
      if (lower.endsWith(ext)) {
        return true;
      }
    }
    return false;
  }

  static bool isZipLike(String filePath) {
    final lower = filePath.toLowerCase();
    return lower.endsWith('.zip') || lower.endsWith('.apk') || lower.endsWith('.jar');
  }

  /// Decodes a supported archive file into an in-memory [Archive] on a background isolate.
  static Future<Archive> decodeArchiveFile(
    String archivePath, {
    String? password,
  }) async {
    return Isolate.run(() {
      final bytes = File(archivePath).readAsBytesSync();
      final lower = archivePath.toLowerCase();

      if (lower.endsWith('.zip') || lower.endsWith('.apk') || lower.endsWith('.jar')) {
        return ZipDecoder().decodeBytes(bytes, password: password);
      }
      if (lower.endsWith('.tar.gz') || lower.endsWith('.tgz')) {
        final tarBytes = GZipDecoder().decodeBytes(bytes);
        return TarDecoder().decodeBytes(tarBytes);
      }
      if (lower.endsWith('.tar.bz2') || lower.endsWith('.tbz2')) {
        final tarBytes = BZip2Decoder().decodeBytes(bytes);
        return TarDecoder().decodeBytes(tarBytes);
      }
      if (lower.endsWith('.tar.xz') || lower.endsWith('.txz')) {
        final tarBytes = XZDecoder().decodeBytes(bytes);
        return TarDecoder().decodeBytes(tarBytes);
      }
      if (lower.endsWith('.tar')) {
        return TarDecoder().decodeBytes(bytes);
      }

      throw UnsupportedError('Unsupported archive format: ${p.basename(archivePath)}');
    });
  }

  /// Lists immediate children of [innerFolder] (empty string for archive root).
  static List<FluffyArchiveEntry> listFolder(Archive archive, String innerFolder) {
    final normalizedPrefix = _normalizeInnerPath(innerFolder);
    final directories = <String, FluffyArchiveEntry>{};
    final files = <FluffyArchiveEntry>[];

    for (final file in archive.files) {
      final entryPath = _normalizeInnerPath(file.name);
      if (entryPath.isEmpty) continue;

      if (normalizedPrefix.isNotEmpty) {
        if (!entryPath.startsWith('$normalizedPrefix/')) continue;
      }

      final remainder = normalizedPrefix.isEmpty
          ? entryPath
          : entryPath.substring(normalizedPrefix.length + 1);
      if (remainder.isEmpty) continue;

      final slashIndex = remainder.indexOf('/');
      if (slashIndex != -1) {
        final dirName = remainder.substring(0, slashIndex);
        final dirFullPath = normalizedPrefix.isEmpty ? dirName : '$normalizedPrefix/$dirName';
        directories.putIfAbsent(
          dirFullPath,
          () => FluffyArchiveEntry(
            fullPath: dirFullPath,
            name: dirName,
            isDirectory: true,
            size: 0,
            modified: null,
          ),
        );
      } else if (file.isDirectory) {
        final dirFullPath = normalizedPrefix.isEmpty ? remainder : '$normalizedPrefix/$remainder';
        directories.putIfAbsent(
          dirFullPath,
          () => FluffyArchiveEntry(
            fullPath: dirFullPath,
            name: remainder,
            isDirectory: true,
            size: 0,
            modified: file.lastModTime > 0 ? file.lastModDateTime : null,
          ),
        );
      } else {
        files.add(
          FluffyArchiveEntry(
            fullPath: entryPath,
            name: remainder,
            isDirectory: false,
            size: file.size,
            modified: file.lastModTime > 0 ? file.lastModDateTime : null,
          ),
        );
      }
    }

    final sortedDirs = directories.values.toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    files.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return [...sortedDirs, ...files];
  }

  /// Searches all entries inside an opened archive by query.
  static List<FluffyArchiveEntry> searchEntries(Archive archive, String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return const [];

    final matches = <FluffyArchiveEntry>[];
    final seenDirs = <String>{};

    for (final file in archive.files) {
      final normalized = _normalizeInnerPath(file.name);
      if (normalized.isEmpty) continue;
      final base = p.posix.basename(normalized);
      if (base.toLowerCase().contains(q) || normalized.toLowerCase().contains(q)) {
        if (file.isDirectory) {
          if (seenDirs.add(normalized)) {
            matches.add(
              FluffyArchiveEntry(
                fullPath: normalized,
                name: normalized,
                isDirectory: true,
                size: 0,
                modified: file.lastModTime > 0 ? file.lastModDateTime : null,
              ),
            );
          }
        } else {
          matches.add(
            FluffyArchiveEntry(
              fullPath: normalized,
              name: normalized,
              isDirectory: false,
              size: file.size,
              modified: file.lastModTime > 0 ? file.lastModDateTime : null,
            ),
          );
        }
      }
    }

    matches.sort((a, b) {
      if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return matches;
  }

  /// Reads raw bytes for a single file entry inside an [Archive] (for direct LocalSend transfer).
  static Uint8List? readEntryBytes(Archive archive, String entryFullPath) {
    final target = _normalizeInnerPath(entryFullPath);
    for (final file in archive.files) {
      if (!file.isFile) continue;
      if (_normalizeInnerPath(file.name) == target) {
        return file.readBytes();
      }
    }
    return null;
  }

  /// Safely extracts all entries or only [selectedPaths] into [destinationDir].
  /// Enforces path-traversal prevention (Zip Slip protection).
  static Future<int> extractArchive({
    required Archive archive,
    required String destinationDir,
    Set<String>? selectedPaths,
  }) async {
    final rootDir = Directory(destinationDir);
    await rootDir.create(recursive: true);
    final canonicalRoot = p.normalize(rootDir.absolute.path);

    int extractedCount = 0;
    final normalizedSelected = selectedPaths?.map(_normalizeInnerPath).toSet();

    for (final entry in archive.files) {
      final entryPath = _normalizeInnerPath(entry.name);
      if (entryPath.isEmpty) continue;

      if (normalizedSelected != null && normalizedSelected.isNotEmpty) {
        final matchesSelection = normalizedSelected.any(
          (sel) => entryPath == sel || entryPath.startsWith('$sel/'),
        );
        if (!matchesSelection) continue;
      }

      if (entry.isSymbolicLink) {
        // Skip symlinks for safety against symlink traversal attacks.
        continue;
      }

      final safeTarget = _resolveSafeTargetPath(canonicalRoot, entryPath);
      if (safeTarget == null) {
        // Path traversal attempt blocked.
        continue;
      }

      if (entry.isDirectory) {
        await Directory(safeTarget).create(recursive: true);
      } else {
        final outFile = File(safeTarget);
        await outFile.parent.create(recursive: true);
        final bytes = entry.readBytes();
        if (bytes != null) {
          await outFile.writeAsBytes(bytes, flush: true);
          extractedCount++;
        }
      }
    }

    return extractedCount;
  }

  /// Creates a ZIP archive (optionally AES-256 encrypted with [password]) on a background isolate.
  static Future<File> createZipArchive({
    required List<String> sourcePaths,
    required String outputZipPath,
    String? password,
  }) async {
    await Isolate.run(() {
      final archive = Archive();

      for (final sourcePath in sourcePaths) {
        final entityType = FileSystemEntity.typeSync(sourcePath);
        if (entityType == FileSystemEntityType.file) {
          final file = File(sourcePath);
          final bytes = file.readAsBytesSync();
          archive.addFile(ArchiveFile.bytes(p.basename(sourcePath), bytes));
        } else if (entityType == FileSystemEntityType.directory) {
          final rootName = p.basename(sourcePath);
          final dir = Directory(sourcePath);
          for (final entity in dir.listSync(recursive: true, followLinks: false)) {
            final rel = p.relative(entity.path, from: sourcePath).replaceAll('\\', '/');
            final archiveName = '$rootName/$rel';
            if (entity is Directory) {
              archive.addFile(ArchiveFile.directory('$archiveName/'));
            } else if (entity is File) {
              final bytes = entity.readAsBytesSync();
              archive.addFile(ArchiveFile.bytes(archiveName, bytes));
            }
          }
        }
      }

      final cleanPassword = password != null && password.isNotEmpty ? password : null;
      final encoder = ZipEncoder(password: cleanPassword);
      final encoded = encoder.encode(archive);

      final outFile = File(outputZipPath);
      outFile.parent.createSync(recursive: true);
      outFile.writeAsBytesSync(encoded, flush: true);
    });

    return File(outputZipPath);
  }

  static String _normalizeInnerPath(String raw) {
    var normalized = raw.replaceAll('\\', '/').trim();
    while (normalized.startsWith('/')) {
      normalized = normalized.substring(1);
    }
    while (normalized.endsWith('/')) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    return normalized;
  }

  static String? _resolveSafeTargetPath(String canonicalRoot, String entryRelativePath) {
    final parts = entryRelativePath.split('/').where((part) => part.isNotEmpty).toList();
    if (parts.isEmpty) return null;
    for (final part in parts) {
      if (part == '..' || part == '.') {
        return null;
      }
    }
    final candidate = p.normalize(p.joinAll([canonicalRoot, ...parts]));
    if (candidate == canonicalRoot || !p.isWithin(canonicalRoot, candidate)) {
      return null;
    }
    return candidate;
  }
}
