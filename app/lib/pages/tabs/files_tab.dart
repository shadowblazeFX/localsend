import 'dart:async';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:localsend_app/config/theme.dart';
import 'package:localsend_app/pages/home_page.dart';
import 'package:localsend_app/pages/home_page_controller.dart';
import 'package:localsend_app/provider/files_tab_provider.dart';
import 'package:localsend_app/provider/selection/selected_sending_files_provider.dart';
import 'package:localsend_app/util/file_manager/fluffy_archive_service.dart';
import 'package:localsend_app/util/file_manager/fluffy_file_service.dart';
import 'package:localsend_app/util/file_type_ext.dart';
import 'package:localsend_app/util/native/cross_file_converters.dart';
import 'package:localsend_app/util/native/open_file.dart';
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:localsend_isolates/util/file_path_helper.dart';
import 'package:localsend_isolates/util/file_size_helper.dart';
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';
import 'package:refena_flutter/refena_flutter.dart';

enum _ClipboardMode { copy, move }

class FilesTab extends StatefulWidget {
  const FilesTab({super.key});

  @override
  State<FilesTab> createState() => _FilesTabState();
}

class _FilesTabState extends State<FilesTab> with AutomaticKeepAliveClientMixin, Refena {
  List<StorageShortcut> _shortcuts = const [];
  String _currentPath = '';
  List<FluffyFileItem> _items = const [];
  bool _loading = true;
  bool _busy = false;
  String? _error;

  // Android storage permission state
  bool _needsAllFilesPermission = false;

  // View & sort options
  FileSortField _sortField = FileSortField.name;
  bool _ascending = true;
  bool _showHidden = false;
  bool _gridView = false;

  // Search & filter
  bool _searchActive = false;
  bool _recursiveSearch = false;
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  List<FluffyFileItem>? _recursiveResults;

  // Multi-selection & clipboard
  final Set<String> _selectedPaths = <String>{};
  List<String> _clipboardPaths = const [];
  _ClipboardMode? _clipboardMode;

  // External open-folder request tracking
  int _lastNavRequestId = 0;
  String? _highlightedFileName;

  // Fluffy Archive virtual browsing mode
  String? _openedArchivePath;
  Archive? _openedArchive;
  String _archiveInnerPath = '';
  final Set<String> _selectedArchiveEntries = <String>{};

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    unawaited(_initStorage());
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _initStorage() async {
    await _checkPermissions();
    final shortcuts = await FluffyFileService.getStorageShortcuts();
    final initialDir = await FluffyFileService.getInitialDirectory();
    if (!mounted) return;
    setState(() {
      _shortcuts = shortcuts;
      _currentPath = initialDir;
    });
    await _loadDirectory(initialDir);
  }

  Future<void> _checkPermissions() async {
    if (!checkPlatform([TargetPlatform.android])) return;
    try {
      final manageStatus = await Permission.manageExternalStorage.status;
      if (!mounted) return;
      setState(() {
        _needsAllFilesPermission = !manageStatus.isGranted;
      });
    } catch (_) {}
  }

  Future<void> _requestStoragePermission() async {
    if (!checkPlatform([TargetPlatform.android])) return;
    try {
      final status = await Permission.manageExternalStorage.request();
      if (!status.isGranted) {
        await Permission.storage.request();
      }
      await _checkPermissions();
      final shortcuts = await FluffyFileService.getStorageShortcuts();
      if (!mounted) return;
      setState(() {
        _shortcuts = shortcuts;
      });
      if (_currentPath.isNotEmpty) {
        await _loadDirectory(_currentPath);
      }
    } catch (e) {
      _showSnack('Permission request failed: $e');
    }
  }

  Future<void> _loadDirectory(String path, {bool clearHighlight = false}) async {
    setState(() {
      _loading = true;
      _error = null;
      _openedArchivePath = null;
      _openedArchive = null;
      _archiveInnerPath = '';
      _selectedPaths.clear();
      _selectedArchiveEntries.clear();
      _recursiveResults = null;
      if (clearHighlight) {
        _highlightedFileName = null;
      }
    });

    try {
      final items = await FluffyFileService.listDirectory(
        path,
        sortField: _sortField,
        ascending: _ascending,
        showHidden: _showHidden,
      );
      if (!mounted) return;
      setState(() {
        _currentPath = path;
        _items = items;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _currentPath = path;
        _items = const [];
        _loading = false;
        _error = 'Cannot read folder: $e';
      });
    }
  }

  Future<void> _navigateUp() async {
    if (_openedArchive != null) {
      if (_archiveInnerPath.isEmpty) {
        setState(() {
          _openedArchivePath = null;
          _openedArchive = null;
          _archiveInnerPath = '';
          _selectedArchiveEntries.clear();
        });
      } else {
        final parent = p.posix.dirname(_archiveInnerPath);
        setState(() {
          _archiveInnerPath = parent == '.' ? '' : parent;
          _selectedArchiveEntries.clear();
        });
      }
      return;
    }

    if (_currentPath.isEmpty) return;
    final parent = p.dirname(_currentPath);
    if (parent != _currentPath) {
      await _loadDirectory(parent, clearHighlight: true);
    }
  }

  Future<void> _openArchive(String archivePath, {String? password}) async {
    setState(() {
      _busy = true;
    });

    try {
      final archive = await FluffyArchiveService.decodeArchiveFile(
        archivePath,
        password: password,
      );
      if (!mounted) return;
      setState(() {
        _openedArchivePath = archivePath;
        _openedArchive = archive;
        _archiveInnerPath = '';
        _selectedPaths.clear();
        _selectedArchiveEntries.clear();
        _busy = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
      });

      final message = e.toString().toLowerCase();
      if (password == null &&
          FluffyArchiveService.isZipLike(archivePath) &&
          (message.contains('password') || message.contains('encrypt') || message.contains('aes'))) {
        final enteredPassword = await _promptTextDialog(
          title: 'Encrypted Archive',
          label: 'Archive password',
          obscureText: true,
          confirmLabel: 'Unlock',
        );
        if (enteredPassword != null && enteredPassword.isNotEmpty) {
          await _openArchive(archivePath, password: enteredPassword);
        }
        return;
      }

      _showSnack('Could not open archive: $e');
    }
  }

  Future<void> _runRecursiveSearch() async {
    final query = _searchQuery.trim();
    if (query.isEmpty || _currentPath.isEmpty) {
      setState(() {
        _recursiveResults = null;
      });
      return;
    }

    setState(() {
      _loading = true;
    });

    final results = await FluffyFileService.searchRecursive(
      _currentPath,
      query,
      showHidden: _showHidden,
    );
    if (!mounted) return;
    setState(() {
      _recursiveResults = results;
      _loading = false;
    });
  }

  Future<void> _sendPathsViaLocalSend(List<String> paths) async {
    if (paths.isEmpty) return;
    setState(() {
      _busy = true;
    });

    try {
      final files = <File>[];
      final dirs = <String>[];
      for (final entityPath in paths) {
        final type = await FileSystemEntity.type(entityPath);
        if (type == FileSystemEntityType.directory) {
          dirs.add(entityPath);
        } else if (type == FileSystemEntityType.file) {
          files.add(File(entityPath));
        }
      }

      if (files.isNotEmpty) {
        await ref.redux(selectedSendingFilesProvider).dispatchAsync(
              AddFilesAction(
                files: files,
                converter: CrossFileConverters.convertFile,
              ),
            );
      }
      for (final dirPath in dirs) {
        await ref.redux(selectedSendingFilesProvider).dispatchAsync(AddDirectoryAction(dirPath));
      }

      if (!mounted) return;
      setState(() {
        _selectedPaths.clear();
        _busy = false;
      });
      ref.redux(homePageControllerProvider).dispatch(ChangeTabAction(HomeTab.send));
      _showSnack('Queued ${paths.length} item(s) for LocalSend transfer');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
      });
      _showSnack('Failed to queue transfer: $e');
    }
  }

  Future<void> _sendArchiveEntriesViaLocalSend(List<FluffyArchiveEntry> entries) async {
    final archive = _openedArchive;
    if (archive == null) return;

    int queued = 0;
    for (final entry in entries) {
      if (entry.isDirectory) continue;
      final bytes = FluffyArchiveService.readEntryBytes(archive, entry.fullPath);
      if (bytes == null) continue;
      final fileName = p.posix.basename(entry.fullPath);
      ref.redux(selectedSendingFilesProvider).dispatch(
            AddBinaryAction(
              bytes: bytes,
              fileType: fileName.guessFileType(),
              fileName: fileName,
            ),
          );
      queued++;
    }

    if (queued > 0) {
      setState(() {
        _selectedArchiveEntries.clear();
      });
      ref.redux(homePageControllerProvider).dispatch(ChangeTabAction(HomeTab.send));
      _showSnack('Queued $queued archive file(s) for LocalSend transfer');
    } else {
      _showSnack('Select one or more files inside the archive to send');
    }
  }

  Future<void> _extractOpenedArchive({bool onlySelected = false}) async {
    final archive = _openedArchive;
    final archivePath = _openedArchivePath;
    if (archive == null || archivePath == null) return;

    final defaultFolderName = p.basenameWithoutExtension(archivePath);
    final folderName = await _promptTextDialog(
      title: onlySelected ? 'Extract Selected Entries' : 'Extract Archive',
      label: 'Destination folder name',
      initialValue: defaultFolderName,
      confirmLabel: 'Extract',
    );
    if (folderName == null || folderName.trim().isEmpty) return;

    setState(() {
      _busy = true;
    });

    try {
      final destDir = FluffyFileService.uniqueTargetPath(_currentPath, folderName.trim());
      final count = await FluffyArchiveService.extractArchive(
        archive: archive,
        destinationDir: destDir,
        selectedPaths: onlySelected ? _selectedArchiveEntries : null,
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
      });
      _showSnack('Extracted $count file(s) to ${p.basename(destDir)}');
      await _loadDirectory(_currentPath, clearHighlight: true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
      });
      _showSnack('Extraction failed: $e');
    }
  }

  Future<void> _extractArchiveFileDirectly(String archivePath) async {
    setState(() {
      _busy = true;
    });
    try {
      final archive = await FluffyArchiveService.decodeArchiveFile(archivePath);
      final destDir = FluffyFileService.uniqueTargetPath(
        _currentPath,
        p.basenameWithoutExtension(archivePath),
      );
      final count = await FluffyArchiveService.extractArchive(
        archive: archive,
        destinationDir: destDir,
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
      });
      _showSnack('Extracted $count file(s) to ${p.basename(destDir)}');
      await _loadDirectory(_currentPath, clearHighlight: true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
      });
      _showSnack('Extraction failed: $e');
    }
  }

  Future<void> _compressSelectedToZip(List<String> sourcePaths) async {
    if (sourcePaths.isEmpty) return;

    final defaultName = sourcePaths.length == 1
        ? '${p.basenameWithoutExtension(sourcePaths.first)}.zip'
        : 'archive_${DateTime.now().millisecondsSinceEpoch}.zip';

    final nameController = TextEditingController(text: defaultName);
    final passwordController = TextEditingController();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Create ZIP Archive'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameController,
                decoration: const InputDecoration(
                  labelText: 'Archive file name',
                  hintText: 'my-files.zip',
                ),
                autofocus: true,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: passwordController,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'AES-256 Password (optional)',
                  hintText: 'Leave blank for unencrypted ZIP',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Create ZIP'),
            ),
          ],
        );
      },
    );

    final archiveName = nameController.text.trim();
    final password = passwordController.text;
    nameController.dispose();
    passwordController.dispose();

    if (confirmed != true || archiveName.isEmpty) return;

    final finalName = archiveName.toLowerCase().endsWith('.zip') ? archiveName : '$archiveName.zip';

    setState(() {
      _busy = true;
    });

    try {
      final outPath = FluffyFileService.uniqueTargetPath(_currentPath, finalName);
      await FluffyArchiveService.createZipArchive(
        sourcePaths: sourcePaths,
        outputZipPath: outPath,
        password: password.isNotEmpty ? password : null,
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _selectedPaths.clear();
      });
      _showSnack('Created ${p.basename(outPath)}');
      await _loadDirectory(_currentPath, clearHighlight: true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
      });
      _showSnack('Failed to create ZIP: $e');
    }
  }

  Future<void> _createNewFolder() async {
    final name = await _promptTextDialog(
      title: 'New Folder',
      label: 'Folder name',
      confirmLabel: 'Create',
    );
    if (name == null || name.trim().isEmpty) return;
    try {
      await FluffyFileService.createDirectory(_currentPath, name);
      await _loadDirectory(_currentPath, clearHighlight: true);
      _showSnack('Created folder "$name"');
    } catch (e) {
      _showSnack('Could not create folder: $e');
    }
  }

  Future<void> _renamePath(String entityPath) async {
    final currentName = p.basename(entityPath);
    final newName = await _promptTextDialog(
      title: 'Rename',
      label: 'New name',
      initialValue: currentName,
      confirmLabel: 'Rename',
    );
    if (newName == null || newName.trim().isEmpty || newName.trim() == currentName) return;

    try {
      await FluffyFileService.renameEntity(entityPath, newName);
      await _loadDirectory(_currentPath, clearHighlight: true);
      _showSnack('Renamed to "$newName"');
    } catch (e) {
      _showSnack('Rename failed: $e');
    }
  }

  Future<void> _deletePaths(List<String> paths) async {
    if (paths.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete items?'),
        content: Text(
          paths.length == 1
              ? 'Permanently delete "${p.basename(paths.first)}"?'
              : 'Permanently delete ${paths.length} selected items?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() {
      _busy = true;
    });
    try {
      for (final entityPath in paths) {
        await FluffyFileService.deleteEntity(entityPath);
      }
      if (!mounted) return;
      setState(() {
        _selectedPaths.clear();
        _busy = false;
      });
      await _loadDirectory(_currentPath, clearHighlight: true);
      _showSnack('Deleted ${paths.length} item(s)');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
      });
      _showSnack('Delete failed: $e');
    }
  }

  void _stageClipboard(List<String> paths, _ClipboardMode mode) {
    setState(() {
      _clipboardPaths = List<String>.from(paths);
      _clipboardMode = mode;
      _selectedPaths.clear();
    });
    _showSnack(
      mode == _ClipboardMode.copy
          ? 'Copied ${paths.length} item(s). Navigate to destination and tap Paste.'
          : 'Cut ${paths.length} item(s). Navigate to destination and tap Paste.',
    );
  }

  Future<void> _pasteClipboard() async {
    if (_clipboardPaths.isEmpty || _clipboardMode == null || _openedArchive != null) return;
    setState(() {
      _busy = true;
    });

    try {
      for (final src in _clipboardPaths) {
        if (_clipboardMode == _ClipboardMode.copy) {
          await FluffyFileService.copyEntity(src, _currentPath);
        } else {
          await FluffyFileService.moveEntity(src, _currentPath);
        }
      }
      final count = _clipboardPaths.length;
      final wasMove = _clipboardMode == _ClipboardMode.move;
      if (!mounted) return;
      setState(() {
        _clipboardPaths = const [];
        _clipboardMode = null;
        _busy = false;
      });
      await _loadDirectory(_currentPath, clearHighlight: true);
      _showSnack('${wasMove ? 'Moved' : 'Copied'} $count item(s)');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
      });
      _showSnack('Paste failed: $e');
    }
  }

  Future<void> _showPropertiesSheet(FluffyFileItem item) async {
    String? hashResult;
    bool startedHash = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) {
        final theme = Theme.of(context);
        final colorScheme = theme.colorScheme;
        final mimeType = item.isDirectory ? 'Directory' : (lookupMimeType(item.path) ?? 'application/octet-stream');

        return StatefulBuilder(
          builder: (context, setSheetState) {
            if (!item.isDirectory && !startedHash) {
              startedHash = true;
              unawaited(
                FluffyFileService.computeSha256(item.path).then((hash) {
                  if (context.mounted) {
                    setSheetState(() {
                      hashResult = hash;
                    });
                  }
                }).catchError((_) {
                  if (context.mounted) {
                    setSheetState(() {
                      hashResult = 'Unavailable';
                    });
                  }
                }),
              );
            }

            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        _FileBadge(
                          name: item.name,
                          isDirectory: item.isDirectory,
                          selected: false,
                          colorScheme: colorScheme,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.name,
                                style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                mimeType,
                                style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    const Divider(height: 1),
                    const SizedBox(height: 14),
                    _PropRow(
                      label: 'Location',
                      value: item.path,
                      onCopy: () {
                        unawaited(Clipboard.setData(ClipboardData(text: item.path)));
                        _showSnack('Path copied');
                      },
                    ),
                    if (!item.isDirectory)
                      _PropRow(
                        label: 'Size',
                        value: '${item.size.asReadableFileSize} (${item.size} bytes)',
                      ),
                    _PropRow(label: 'Modified', value: _formatDate(item.modified)),
                    if (!item.isDirectory)
                      _PropRow(
                        label: 'SHA-256 Checksum',
                        value: hashResult ?? 'Calculating...',
                        onCopy: hashResult == null
                            ? null
                            : () {
                                unawaited(Clipboard.setData(ClipboardData(text: hashResult!)));
                                _showSnack('SHA-256 copied');
                              },
                      ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () => Navigator.of(context).pop(),
                            child: const Text('Close'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: () {
                              Navigator.of(context).pop();
                              unawaited(_sendPathsViaLocalSend([item.path]));
                            },
                            icon: const Icon(Icons.send_rounded, size: 18),
                            label: const Text('Send File'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<String?> _promptTextDialog({
    required String title,
    required String label,
    String initialValue = '',
    bool obscureText = false,
    String confirmLabel = 'OK',
  }) async {
    final controller = TextEditingController(text: initialValue);
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          obscureText: obscureText,
          autofocus: true,
          decoration: InputDecoration(labelText: label),
          onSubmitted: (value) => Navigator.of(context).pop(value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    controller.dispose();
    return result;
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message), behavior: SnackBarBehavior.floating));
  }

  List<FluffyFileItem> get _visibleFileItems {
    if (_recursiveSearch && _searchQuery.trim().isNotEmpty && _recursiveResults != null) {
      return _recursiveResults!;
    }
    final q = _searchQuery.trim().toLowerCase();
    if (q.isEmpty) return _items;
    return _items.where((item) => item.name.toLowerCase().contains(q)).toList();
  }

  List<FluffyArchiveEntry> get _visibleArchiveEntries {
    final archive = _openedArchive;
    if (archive == null) return const [];
    if (_searchQuery.trim().isNotEmpty) {
      return FluffyArchiveService.searchEntries(archive, _searchQuery);
    }
    return FluffyArchiveService.listFolder(archive, _archiveInnerPath);
  }

  List<({String label, String path})> _buildBreadcrumbs() {
    if (_currentPath.isEmpty) return const [];
    final normalized = _currentPath.replaceAll('\\', '/');
    if (checkPlatform([TargetPlatform.android]) && normalized.startsWith('/storage/emulated/0')) {
      final rest = normalized.substring('/storage/emulated/0'.length);
      final segments = rest.split('/').where((s) => s.isNotEmpty).toList();
      final crumbs = <({String label, String path})>[
        (label: 'Internal', path: '/storage/emulated/0'),
      ];
      var acc = '/storage/emulated/0';
      for (final seg in segments) {
        acc = '$acc/$seg';
        crumbs.add((label: seg, path: acc));
      }
      return crumbs;
    }

    final parts = normalized.split('/').where((s) => s.isNotEmpty).toList();
    final crumbs = <({String label, String path})>[];
    var acc = normalized.startsWith('/') ? '' : '';
    for (final part in parts) {
      acc = acc.isEmpty ? (normalized.startsWith('/') ? '/$part' : part) : '$acc/$part';
      crumbs.add((label: part, path: acc));
    }
    return crumbs;
  }

  IconData _shortcutIcon(StorageShortcut shortcut) {
    if (shortcut.isExternal) return Icons.sd_storage_rounded;
    switch (shortcut.label.toLowerCase()) {
      case 'internal':
      case 'home':
        return Icons.smartphone_rounded;
      case 'downloads':
        return Icons.download_rounded;
      case 'documents':
      case 'app docs':
        return Icons.description_rounded;
      case 'pictures':
        return Icons.photo_library_rounded;
      case 'dcim':
        return Icons.camera_alt_rounded;
      case 'movies':
      case 'videos':
        return Icons.movie_rounded;
      case 'music':
        return Icons.music_note_rounded;
      default:
        return Icons.folder_rounded;
    }
  }

  String _formatDate(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$y-$m-$d $hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final inArchive = _openedArchive != null;
    final hasSelection = inArchive ? _selectedArchiveEntries.isNotEmpty : _selectedPaths.isNotEmpty;

    final navReq = context.watch(filesTabNavProvider);
    if (navReq != null && navReq.requestId != _lastNavRequestId) {
      _lastNavRequestId = navReq.requestId;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() {
          _highlightedFileName = navReq.highlightFileName;
        });
        if (Directory(navReq.path).existsSync()) {
          unawaited(_loadDirectory(navReq.path));
        }
      });
    }

    final canGoBackInsideTab = inArchive ||
        (_currentPath.isNotEmpty &&
            p.dirname(_currentPath) != _currentPath &&
            !(checkPlatform([TargetPlatform.android]) && _currentPath == '/storage/emulated/0'));

    final itemCount = inArchive ? _visibleArchiveEntries.length : _visibleFileItems.length;
    final breadcrumbs = _buildBreadcrumbs();

    return PopScope(
      canPop: !canGoBackInsideTab,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && canGoBackInsideTab) {
          unawaited(_navigateUp());
        }
      },
      child: Column(
        children: [
          // Top Header Bar
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 12, 6),
            child: Row(
              children: [
                if (canGoBackInsideTab)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: IconButton.filledTonal(
                      tooltip: 'Up',
                      icon: const Icon(Icons.arrow_back_rounded, size: 20),
                      onPressed: () => unawaited(_navigateUp()),
                    ),
                  ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        inArchive ? p.basename(_openedArchivePath!) : 'Files',
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.2,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 1),
                      Text(
                        inArchive
                            ? 'Archive  ·  $itemCount ${itemCount == 1 ? 'entry' : 'entries'}'
                            : '$itemCount ${itemCount == 1 ? 'item' : 'items'}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Search',
                  icon: Icon(_searchActive ? Icons.search_off_rounded : Icons.search_rounded),
                  onPressed: () {
                    setState(() {
                      _searchActive = !_searchActive;
                      if (!_searchActive) {
                        _searchController.clear();
                        _searchQuery = '';
                        _recursiveResults = null;
                      }
                    });
                  },
                ),
                if (!inArchive)
                  IconButton(
                    tooltip: 'New Folder',
                    icon: const Icon(Icons.create_new_folder_outlined),
                    onPressed: () => unawaited(_createNewFolder()),
                  ),
                IconButton(
                  tooltip: _gridView ? 'List View' : 'Grid View',
                  icon: Icon(_gridView ? Icons.view_agenda_outlined : Icons.grid_view_rounded),
                  onPressed: () => setState(() => _gridView = !_gridView),
                ),
                if (!inArchive)
                  PopupMenuButton<String>(
                    tooltip: 'Sort & Options',
                    icon: const Icon(Icons.more_vert_rounded),
                    onSelected: (value) {
                      if (value == 'hidden') {
                        setState(() => _showHidden = !_showHidden);
                        unawaited(_loadDirectory(_currentPath));
                      } else if (value == 'order') {
                        setState(() => _ascending = !_ascending);
                        unawaited(_loadDirectory(_currentPath));
                      } else if (value == 'refresh') {
                        unawaited(_loadDirectory(_currentPath));
                      } else if (value == 'select_all') {
                        setState(() {
                          _selectedPaths.addAll(_visibleFileItems.map((e) => e.path));
                        });
                      } else {
                        final field = FileSortField.values.firstWhere((f) => f.name == value);
                        setState(() => _sortField = field);
                        unawaited(_loadDirectory(_currentPath));
                      }
                    },
                    itemBuilder: (context) => [
                      const PopupMenuItem(
                        value: 'select_all',
                        child: Text('Select All'),
                      ),
                      const PopupMenuDivider(),
                      CheckedPopupMenuItem(
                        value: FileSortField.name.name,
                        checked: _sortField == FileSortField.name,
                        child: const Text('Sort by Name'),
                      ),
                      CheckedPopupMenuItem(
                        value: FileSortField.size.name,
                        checked: _sortField == FileSortField.size,
                        child: const Text('Sort by Size'),
                      ),
                      CheckedPopupMenuItem(
                        value: FileSortField.modified.name,
                        checked: _sortField == FileSortField.modified,
                        child: const Text('Sort by Date'),
                      ),
                      CheckedPopupMenuItem(
                        value: FileSortField.type.name,
                        checked: _sortField == FileSortField.type,
                        child: const Text('Sort by Type'),
                      ),
                      const PopupMenuDivider(),
                      CheckedPopupMenuItem(
                        value: 'order',
                        checked: _ascending,
                        child: const Text('Ascending Order'),
                      ),
                      CheckedPopupMenuItem(
                        value: 'hidden',
                        checked: _showHidden,
                        child: const Text('Show Hidden Files'),
                      ),
                      const PopupMenuDivider(),
                      const PopupMenuItem(
                        value: 'refresh',
                        child: Text('Refresh'),
                      ),
                    ],
                  ),
              ],
            ),
          ),

          if (_busy) const LinearProgressIndicator(minHeight: 2),

          // Android All-Files Access Permission Banner
          if (_needsAllFilesPermission && !inArchive)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: colorScheme.secondaryContainer.withValues(alpha: 0.75),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  children: [
                    Icon(Icons.shield_outlined, size: 20, color: colorScheme.onSecondaryContainer),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Enable All Files Access to browse internal storage, extract archives, and save transfers anywhere.',
                        style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.onSecondaryContainer),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: () => unawaited(_requestStoragePermission()),
                      child: const Text('Grant'),
                    ),
                  ],
                ),
              ),
            ),

          // Search Bar (Current Folder / Recursive / Inside Archive)
          if (_searchActive)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchController,
                      autofocus: true,
                      decoration: InputDecoration(
                        isDense: true,
                        prefixIcon: const Icon(Icons.search_rounded, size: 20),
                        hintText: inArchive
                            ? 'Search inside archive...'
                            : (_recursiveSearch ? 'Search across subfolders...' : 'Filter this folder...'),
                        suffixIcon: _searchQuery.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear_rounded, size: 18),
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() {
                                    _searchQuery = '';
                                    _recursiveResults = null;
                                  });
                                },
                              )
                            : null,
                      ),
                      onChanged: (value) {
                        setState(() {
                          _searchQuery = value;
                        });
                        if (!inArchive && _recursiveSearch) {
                          unawaited(_runRecursiveSearch());
                        }
                      },
                      onSubmitted: (_) {
                        if (!inArchive && _recursiveSearch) {
                          unawaited(_runRecursiveSearch());
                        }
                      },
                    ),
                  ),
                  if (!inArchive) ...[
                    const SizedBox(width: 8),
                    FilterChip(
                      label: const Text('Subfolders'),
                      selected: _recursiveSearch,
                      onSelected: (selected) {
                        setState(() {
                          _recursiveSearch = selected;
                          if (!selected) _recursiveResults = null;
                        });
                        if (selected && _searchQuery.trim().isNotEmpty) {
                          unawaited(_runRecursiveSearch());
                        }
                      },
                    ),
                  ],
                ],
              ),
            ),

          // Storage Shortcuts Strip (Normal mode) or Archive Control Card (Archive mode)
          if (inArchive)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colorScheme.tertiaryContainer.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: colorScheme.outlineVariant.withValues(alpha: 0.5)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.folder_zip_rounded, size: 18, color: colorScheme.onTertiaryContainer),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _archiveInnerPath.isEmpty ? 'Archive root' : '/$_archiveInnerPath',
                            style: theme.textTheme.labelMedium?.copyWith(color: colorScheme.onTertiaryContainer),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton.tonalIcon(
                          onPressed: () => unawaited(_extractOpenedArchive(onlySelected: false)),
                          icon: const Icon(Icons.unarchive_rounded, size: 17),
                          label: const Text('Extract All'),
                        ),
                        if (_selectedArchiveEntries.isNotEmpty)
                          FilledButton.icon(
                            onPressed: () => unawaited(_extractOpenedArchive(onlySelected: true)),
                            icon: const Icon(Icons.download_done_rounded, size: 17),
                            label: Text('Extract (${_selectedArchiveEntries.length})'),
                          ),
                        if (_selectedArchiveEntries.isNotEmpty)
                          FilledButton.icon(
                            onPressed: () {
                              final entries = _visibleArchiveEntries
                                  .where((e) => _selectedArchiveEntries.contains(e.fullPath))
                                  .toList();
                              unawaited(_sendArchiveEntriesViaLocalSend(entries));
                            },
                            icon: const Icon(Icons.send_rounded, size: 17),
                            label: const Text('Send Selected'),
                          ),
                        OutlinedButton.icon(
                          onPressed: () {
                            setState(() {
                              _openedArchivePath = null;
                              _openedArchive = null;
                              _archiveInnerPath = '';
                              _selectedArchiveEntries.clear();
                            });
                          },
                          icon: const Icon(Icons.close_rounded, size: 17),
                          label: const Text('Close'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            )
          else ...[
            if (_shortcuts.isNotEmpty)
              SizedBox(
                height: 44,
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  scrollDirection: Axis.horizontal,
                  itemCount: _shortcuts.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final shortcut = _shortcuts[index];
                    final isActive = p.equals(_currentPath, shortcut.path);
                    return ChoiceChip(
                      showCheckmark: false,
                      avatar: Icon(_shortcutIcon(shortcut), size: 16),
                      label: Text(shortcut.label),
                      selected: isActive,
                      onSelected: (_) => unawaited(_loadDirectory(shortcut.path, clearHighlight: true)),
                    );
                  },
                ),
              ),

            // Interactive Clickable Breadcrumb Trail
            if (breadcrumbs.isNotEmpty)
              SizedBox(
                height: 36,
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  scrollDirection: Axis.horizontal,
                  itemCount: breadcrumbs.length,
                  separatorBuilder: (_, _) => Icon(
                    Icons.chevron_right_rounded,
                    size: 16,
                    color: colorScheme.onSurfaceVariant,
                  ),
                  itemBuilder: (context, index) {
                    final crumb = breadcrumbs[index];
                    final isLast = index == breadcrumbs.length - 1;
                    return InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: isLast ? null : () => unawaited(_loadDirectory(crumb.path, clearHighlight: true)),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                        child: Text(
                          crumb.label,
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontWeight: isLast ? FontWeight.w600 : FontWeight.w400,
                            color: isLast ? colorScheme.onSurface : colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
          ],

          // Multi-Select Action Bar
          if (!inArchive && hasSelection)
            Container(
              margin: const EdgeInsets.fromLTRB(16, 4, 16, 6),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  Text(
                    '${_selectedPaths.length} selected',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: colorScheme.onPrimaryContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: 'Send via LocalSend',
                    icon: Icon(Icons.send_rounded, size: 20, color: colorScheme.onPrimaryContainer),
                    onPressed: () => unawaited(_sendPathsViaLocalSend(_selectedPaths.toList())),
                  ),
                  IconButton(
                    tooltip: 'Copy',
                    icon: Icon(Icons.copy_rounded, size: 20, color: colorScheme.onPrimaryContainer),
                    onPressed: () => _stageClipboard(_selectedPaths.toList(), _ClipboardMode.copy),
                  ),
                  IconButton(
                    tooltip: 'Move',
                    icon: Icon(Icons.drive_file_move_rounded, size: 20, color: colorScheme.onPrimaryContainer),
                    onPressed: () => _stageClipboard(_selectedPaths.toList(), _ClipboardMode.move),
                  ),
                  IconButton(
                    tooltip: 'Compress to ZIP',
                    icon: Icon(Icons.archive_rounded, size: 20, color: colorScheme.onPrimaryContainer),
                    onPressed: () => unawaited(_compressSelectedToZip(_selectedPaths.toList())),
                  ),
                  IconButton(
                    tooltip: 'Delete',
                    icon: Icon(Icons.delete_outline_rounded, size: 20, color: colorScheme.error),
                    onPressed: () => unawaited(_deletePaths(_selectedPaths.toList())),
                  ),
                  IconButton(
                    tooltip: 'Clear Selection',
                    icon: Icon(Icons.close_rounded, size: 20, color: colorScheme.onPrimaryContainer),
                    onPressed: () => setState(() => _selectedPaths.clear()),
                  ),
                ],
              ),
            ),

          // Clipboard Paste Bar
          if (!inArchive && _clipboardPaths.isNotEmpty && _clipboardMode != null)
            Container(
              margin: const EdgeInsets.fromLTRB(16, 4, 16, 6),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: theme.cardColorWithElevation,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: colorScheme.outlineVariant),
              ),
              child: Row(
                children: [
                  Icon(
                    _clipboardMode == _ClipboardMode.copy ? Icons.content_paste_rounded : Icons.drive_file_move_rounded,
                    size: 18,
                    color: colorScheme.primary,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '${_clipboardPaths.length} item(s) ready to ${_clipboardMode == _ClipboardMode.copy ? 'copy' : 'move'} here',
                      style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w500),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  TextButton(
                    onPressed: () => setState(() {
                      _clipboardPaths = const [];
                      _clipboardMode = null;
                    }),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: () => unawaited(_pasteClipboard()),
                    child: const Text('Paste'),
                  ),
                ],
              ),
            ),

          const Divider(height: 1),

          // Main File / Archive Listing
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 64,
                                height: 64,
                                decoration: BoxDecoration(
                                  color: colorScheme.errorContainer.withValues(alpha: 0.5),
                                  borderRadius: BorderRadius.circular(18),
                                ),
                                child: Icon(Icons.folder_off_rounded, size: 32, color: colorScheme.error),
                              ),
                              const SizedBox(height: 14),
                              Text(
                                _error!,
                                textAlign: TextAlign.center,
                                style: theme.textTheme.bodyMedium,
                              ),
                              const SizedBox(height: 18),
                              Wrap(
                                spacing: 12,
                                runSpacing: 8,
                                alignment: WrapAlignment.center,
                                children: [
                                  if (_needsAllFilesPermission)
                                    FilledButton(
                                      onPressed: () => unawaited(_requestStoragePermission()),
                                      child: const Text('Grant All Files Access'),
                                    ),
                                  FilledButton.tonal(
                                    onPressed: () => unawaited(_loadDirectory(_currentPath)),
                                    child: const Text('Retry'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      )
                    : inArchive
                        ? _buildArchiveList(context)
                        : _buildFileList(context),
          ),
        ],
      ),
    );
  }

  Widget _buildFileList(BuildContext context) {
    final items = _visibleFileItems;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    if (items.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 68,
                height: 68,
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Icon(Icons.folder_open_rounded, size: 34, color: colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 14),
              Text(
                _searchQuery.isNotEmpty ? 'No matching files or folders' : 'This folder is empty',
                style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Text(
                _searchQuery.isNotEmpty
                    ? 'Try a different keyword or enable Subfolders search.'
                    : 'Create a new folder or receive files over LocalSend.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      );
    }

    if (_gridView) {
      return GridView.builder(
        padding: const EdgeInsets.all(14),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 176,
          childAspectRatio: 0.88,
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
        ),
        itemCount: items.length,
        itemBuilder: (context, index) {
          final item = items[index];
          final selected = _selectedPaths.contains(item.path);
          return Material(
            color: selected ? colorScheme.primaryContainer.withValues(alpha: 0.55) : theme.cardColorWithElevation,
            borderRadius: BorderRadius.circular(16),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => _handleFileTap(item),
              onLongPress: () => _toggleFileSelection(item.path),
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: selected ? colorScheme.primary : colorScheme.outlineVariant.withValues(alpha: 0.45),
                  ),
                ),
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _FileBadge(
                          name: item.name,
                          isDirectory: item.isDirectory,
                          selected: selected,
                          colorScheme: colorScheme,
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: 'Send',
                          icon: Icon(Icons.send_rounded, size: 18, color: colorScheme.primary),
                          onPressed: () => unawaited(_sendPathsViaLocalSend([item.path])),
                        ),
                      ],
                    ),
                    const Spacer(),
                    Text(
                      item.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      item.isDirectory ? 'Folder' : item.size.asReadableFileSize,
                      style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 10),
      itemCount: items.length,
      separatorBuilder: (_, _) => const SizedBox(height: 2),
      itemBuilder: (context, index) {
        final item = items[index];
        final selected = _selectedPaths.contains(item.path);
        final highlighted = _highlightedFileName != null && item.name == _highlightedFileName;
        final isArchive = !item.isDirectory && FluffyArchiveService.isSupportedArchive(item.name);

        return Material(
          color: selected
              ? colorScheme.primaryContainer.withValues(alpha: 0.45)
              : highlighted
                  ? colorScheme.tertiaryContainer.withValues(alpha: 0.45)
                  : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
            leading: _FileBadge(
              name: item.name,
              isDirectory: item.isDirectory,
              selected: selected,
              colorScheme: colorScheme,
            ),
            title: Text(
              item.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w500),
            ),
            subtitle: Text(
              item.isDirectory
                  ? 'Folder  ·  ${_formatDate(item.modified)}'
                  : '${item.size.asReadableFileSize}  ·  ${_formatDate(item.modified)}${isArchive ? '  ·  Archive' : ''}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'Send via LocalSend',
                  icon: Icon(Icons.send_rounded, size: 19, color: colorScheme.primary),
                  onPressed: () => unawaited(_sendPathsViaLocalSend([item.path])),
                ),
                PopupMenuButton<String>(
                  icon: const Icon(Icons.more_vert_rounded, size: 20),
                  onSelected: (action) => unawaited(_handleItemMenuAction(item, action)),
                  itemBuilder: (context) => [
                    const PopupMenuItem(value: 'send', child: Text('Send via LocalSend')),
                    if (!item.isDirectory) const PopupMenuItem(value: 'open', child: Text('Open')),
                    if (isArchive) const PopupMenuItem(value: 'browse_archive', child: Text('Browse Archive')),
                    if (isArchive) const PopupMenuItem(value: 'extract', child: Text('Extract Here')),
                    const PopupMenuItem(value: 'zip', child: Text('Compress to ZIP')),
                    const PopupMenuDivider(),
                    const PopupMenuItem(value: 'copy', child: Text('Copy')),
                    const PopupMenuItem(value: 'move', child: Text('Move')),
                    const PopupMenuItem(value: 'rename', child: Text('Rename')),
                    const PopupMenuItem(value: 'properties', child: Text('Properties & SHA-256')),
                    const PopupMenuDivider(),
                    const PopupMenuItem(value: 'delete', child: Text('Delete')),
                  ],
                ),
              ],
            ),
            onTap: () => _handleFileTap(item),
            onLongPress: () => _toggleFileSelection(item.path),
          ),
        );
      },
    );
  }

  Widget _buildArchiveList(BuildContext context) {
    final entries = _visibleArchiveEntries;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    if (entries.isEmpty) {
      return Center(
        child: Text(
          _searchQuery.isNotEmpty ? 'No matching archive entries' : 'Archive folder is empty',
          style: theme.textTheme.titleMedium,
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 10),
      itemCount: entries.length,
      separatorBuilder: (_, _) => const SizedBox(height: 2),
      itemBuilder: (context, index) {
        final entry = entries[index];
        final selected = _selectedArchiveEntries.contains(entry.fullPath);

        return Material(
          color: selected ? colorScheme.primaryContainer.withValues(alpha: 0.45) : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
            leading: _FileBadge(
              name: entry.name,
              isDirectory: entry.isDirectory,
              selected: selected,
              colorScheme: colorScheme,
            ),
            title: Text(
              entry.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w500),
            ),
            subtitle: Text(
              entry.isDirectory
                  ? 'Archive folder'
                  : '${entry.size.asReadableFileSize}${entry.modified != null ? '  ·  ${_formatDate(entry.modified!)}' : ''}',
              style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
            ),
            trailing: entry.isDirectory
                ? const Icon(Icons.chevron_right_rounded)
                : IconButton(
                    tooltip: 'Send directly via LocalSend',
                    icon: Icon(Icons.send_rounded, size: 19, color: colorScheme.primary),
                    onPressed: () => unawaited(_sendArchiveEntriesViaLocalSend([entry])),
                  ),
            onTap: () {
              if (_selectedArchiveEntries.isNotEmpty) {
                _toggleArchiveSelection(entry.fullPath);
                return;
              }
              if (entry.isDirectory) {
                setState(() {
                  _archiveInnerPath = entry.fullPath;
                });
              } else {
                _toggleArchiveSelection(entry.fullPath);
              }
            },
            onLongPress: () => _toggleArchiveSelection(entry.fullPath),
          ),
        );
      },
    );
  }

  void _toggleFileSelection(String path) {
    setState(() {
      if (_selectedPaths.contains(path)) {
        _selectedPaths.remove(path);
      } else {
        _selectedPaths.add(path);
      }
    });
  }

  void _toggleArchiveSelection(String fullPath) {
    setState(() {
      if (_selectedArchiveEntries.contains(fullPath)) {
        _selectedArchiveEntries.remove(fullPath);
      } else {
        _selectedArchiveEntries.add(fullPath);
      }
    });
  }

  void _handleFileTap(FluffyFileItem item) {
    if (_selectedPaths.isNotEmpty) {
      _toggleFileSelection(item.path);
      return;
    }

    if (item.isDirectory) {
      unawaited(_loadDirectory(item.path, clearHighlight: true));
      return;
    }

    if (FluffyArchiveService.isSupportedArchive(item.path)) {
      unawaited(_openArchive(item.path));
      return;
    }

    unawaited(openFile(context, item.name.guessFileType(), item.path));
  }

  Future<void> _handleItemMenuAction(FluffyFileItem item, String action) async {
    switch (action) {
      case 'send':
        await _sendPathsViaLocalSend([item.path]);
      case 'open':
        await openFile(context, item.name.guessFileType(), item.path);
      case 'browse_archive':
        await _openArchive(item.path);
      case 'extract':
        await _extractArchiveFileDirectly(item.path);
      case 'zip':
        await _compressSelectedToZip([item.path]);
      case 'copy':
        _stageClipboard([item.path], _ClipboardMode.copy);
      case 'move':
        _stageClipboard([item.path], _ClipboardMode.move);
      case 'rename':
        await _renamePath(item.path);
      case 'properties':
        await _showPropertiesSheet(item);
      case 'delete':
        await _deletePaths([item.path]);
    }
  }
}

class _FileBadge extends StatelessWidget {
  final String name;
  final bool isDirectory;
  final bool selected;
  final ColorScheme colorScheme;

  const _FileBadge({
    required this.name,
    required this.isDirectory,
    required this.selected,
    required this.colorScheme,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = colorScheme.brightness == Brightness.dark;
    late final Color bg;
    late final Color fg;
    late final IconData icon;

    if (selected) {
      bg = colorScheme.primary;
      fg = colorScheme.onPrimary;
      icon = Icons.check_rounded;
    } else if (isDirectory) {
      bg = colorScheme.primaryContainer;
      fg = colorScheme.onPrimaryContainer;
      icon = Icons.folder_rounded;
    } else if (FluffyArchiveService.isSupportedArchive(name)) {
      bg = isDark ? const Color(0xFF452B00) : const Color(0xFFFFF0D4);
      fg = isDark ? const Color(0xFFFFCA6B) : const Color(0xFFB45309);
      icon = Icons.folder_zip_rounded;
    } else {
      final lower = name.toLowerCase();
      if (lower.endsWith('.mp3') || lower.endsWith('.flac') || lower.endsWith('.wav') || lower.endsWith('.m4a') || lower.endsWith('.ogg')) {
        bg = isDark ? const Color(0xFF3A1D4D) : const Color(0xFFF3E8FF);
        fg = isDark ? const Color(0xFFD8B4FE) : const Color(0xFF7E22CE);
        icon = Icons.audio_file_rounded;
      } else if (lower.endsWith('.apk')) {
        bg = isDark ? const Color(0xFF0E3B2B) : const Color(0xFFDCFCE7);
        fg = isDark ? const Color(0xFF6EE7B7) : const Color(0xFF15803D);
        icon = Icons.android_rounded;
      } else if (lower.endsWith('.pdf')) {
        bg = isDark ? const Color(0xFF4A181F) : const Color(0xFFFFE4E6);
        fg = isDark ? const Color(0xFFFDA4AF) : const Color(0xFFBE123C);
        icon = Icons.picture_as_pdf_rounded;
      } else if (lower.endsWith('.jpg') || lower.endsWith('.jpeg') || lower.endsWith('.png') || lower.endsWith('.webp') || lower.endsWith('.gif')) {
        bg = isDark ? const Color(0xFF0B3547) : const Color(0xFFE0F2FE);
        fg = isDark ? const Color(0xFF7DD3FC) : const Color(0xFF0369A1);
        icon = Icons.image_rounded;
      } else if (lower.endsWith('.mp4') || lower.endsWith('.mkv') || lower.endsWith('.mov') || lower.endsWith('.webm')) {
        bg = isDark ? const Color(0xFF2B235A) : const Color(0xFFE0E7FF);
        fg = isDark ? const Color(0xFFA5B4FC) : const Color(0xFF4338CA);
        icon = Icons.movie_rounded;
      } else {
        bg = colorScheme.surfaceContainerHighest;
        fg = colorScheme.onSurfaceVariant;
        icon = name.guessFileType().icon;
      }
    }

    return Container(
      width: 42,
      height: 42,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(icon, size: 22, color: fg),
    );
  }
}

class _PropRow extends StatelessWidget {
  final String label;
  final String value;
  final VoidCallback? onCopy;

  const _PropRow({
    required this.label,
    required this.value,
    this.onCopy,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 2),
                SelectableText(
                  value,
                  style: theme.textTheme.bodyMedium,
                ),
              ],
            ),
          ),
          if (onCopy != null)
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Copy',
              icon: const Icon(Icons.copy_rounded, size: 17),
              onPressed: onCopy,
            ),
        ],
      ),
    );
  }
}
