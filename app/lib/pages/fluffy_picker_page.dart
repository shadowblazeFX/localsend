import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:localsend_app/util/file_manager/fluffy_archive_service.dart';
import 'package:localsend_app/util/file_manager/fluffy_file_service.dart';
import 'package:localsend_app/util/file_type_ext.dart';
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:localsend_isolates/util/file_path_helper.dart';
import 'package:localsend_isolates/util/file_size_helper.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';

enum FluffyPickerMode {
  directory,
  files,
}

class FluffyPickerResult {
  final String? directoryPath;
  final List<String> filePaths;
  final bool resetToDefault;
  final bool fallbackToSystemPicker;

  const FluffyPickerResult({
    this.directoryPath,
    this.filePaths = const [],
    this.resetToDefault = false,
    this.fallbackToSystemPicker = false,
  });
}

/// Built-in Fluffy Folder & File Picker so LocalSend never needs an external file manager app.
class FluffyPickerPage extends StatefulWidget {
  final FluffyPickerMode mode;
  final String title;
  final String? initialPath;
  final bool requireWritable;
  final bool allowResetToDefault;
  final bool allowSystemFallback;

  const FluffyPickerPage({
    required this.mode,
    required this.title,
    this.initialPath,
    this.requireWritable = false,
    this.allowResetToDefault = false,
    this.allowSystemFallback = true,
    super.key,
  });

  static Future<FluffyPickerResult?> pickDirectory(
    BuildContext context, {
    String title = 'Choose Folder',
    String? initialPath,
    bool requireWritable = false,
    bool allowResetToDefault = false,
    bool allowSystemFallback = true,
  }) {
    return Navigator.of(context).push<FluffyPickerResult>(
      MaterialPageRoute(
        builder: (_) => FluffyPickerPage(
          mode: FluffyPickerMode.directory,
          title: title,
          initialPath: initialPath,
          requireWritable: requireWritable,
          allowResetToDefault: allowResetToDefault,
          allowSystemFallback: allowSystemFallback,
        ),
      ),
    );
  }

  static Future<FluffyPickerResult?> pickFiles(
    BuildContext context, {
    String title = 'Select Files',
    String? initialPath,
    bool allowSystemFallback = true,
  }) {
    return Navigator.of(context).push<FluffyPickerResult>(
      MaterialPageRoute(
        builder: (_) => FluffyPickerPage(
          mode: FluffyPickerMode.files,
          title: title,
          initialPath: initialPath,
          allowSystemFallback: allowSystemFallback,
        ),
      ),
    );
  }

  @override
  State<FluffyPickerPage> createState() => _FluffyPickerPageState();
}

class _FluffyPickerPageState extends State<FluffyPickerPage> {
  List<StorageShortcut> _shortcuts = const [];
  String _currentPath = '';
  List<FluffyFileItem> _items = const [];
  bool _loading = true;
  bool _needsAllFilesPermission = false;
  bool _showHidden = false;
  String? _error;
  String _filterQuery = '';
  bool _searchVisible = false;
  final TextEditingController _searchController = TextEditingController();
  final Set<String> _selectedFiles = <String>{};

  @override
  void initState() {
    super.initState();
    unawaited(_init());
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    await _checkPermissions();
    final shortcuts = await FluffyFileService.getStorageShortcuts();

    String startDir = '';
    if (widget.initialPath != null &&
        widget.initialPath!.isNotEmpty &&
        !widget.initialPath!.startsWith('content://') &&
        Directory(widget.initialPath!).existsSync()) {
      startDir = widget.initialPath!;
    } else {
      startDir = await FluffyFileService.getInitialDirectory();
    }

    if (!mounted) return;
    setState(() {
      _shortcuts = shortcuts;
      _currentPath = startDir;
    });
    await _loadDirectory(startDir);
  }

  Future<void> _checkPermissions() async {
    if (!checkPlatform([TargetPlatform.android])) return;
    try {
      final status = await Permission.manageExternalStorage.status;
      if (!mounted) return;
      setState(() {
        _needsAllFilesPermission = !status.isGranted;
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

  Future<void> _loadDirectory(String path) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final items = await FluffyFileService.listDirectory(
        path,
        sortField: FileSortField.name,
        ascending: true,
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
        _error = 'Cannot read this folder: $e';
      });
    }
  }

  bool get _canGoUp {
    if (_currentPath.isEmpty) return false;
    final parent = p.dirname(_currentPath);
    if (parent == _currentPath) return false;
    if (checkPlatform([TargetPlatform.android]) && _currentPath == '/storage/emulated/0') {
      return false;
    }
    return true;
  }

  Future<void> _navigateUp() async {
    if (!_canGoUp) return;
    await _loadDirectory(p.dirname(_currentPath));
  }

  Future<void> _createNewFolder() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('New Folder'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Folder name'),
          onSubmitted: (v) => Navigator.of(context).pop(v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.trim().isEmpty) return;

    try {
      final created = await FluffyFileService.createDirectory(_currentPath, name);
      await _loadDirectory(created.path);
    } catch (e) {
      _showSnack('Could not create folder: $e');
    }
  }

  Future<void> _confirmCurrentDirectory() async {
    if (_currentPath.isEmpty) return;

    if (widget.requireWritable) {
      final writable = await FluffyFileService.isDirectoryWritable(_currentPath);
      if (!writable && mounted) {
        if (checkPlatform([TargetPlatform.android])) {
          final shouldGrant = await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('Folder Not Writable'),
              content: Text(
                'Android requires "All Files Access" to save received files directly into:\n\n$_currentPath\n\nGrant All Files Access now?',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(true),
                  child: const Text('Grant Access'),
                ),
              ],
            ),
          );
          if (shouldGrant == true) {
            await _requestStoragePermission();
            final writableNow = await FluffyFileService.isDirectoryWritable(_currentPath);
            if (!writableNow) {
              _showSnack('This folder is still read-only. Try Downloads or grant All Files Access.');
              return;
            }
          } else {
            return;
          }
        } else {
          _showSnack('Cannot write to $_currentPath. Choose another folder.');
          return;
        }
      }
    }

    if (!mounted) return;
    Navigator.of(context).pop(FluffyPickerResult(directoryPath: _currentPath));
  }

  void _confirmSelectedFiles() {
    if (_selectedFiles.isEmpty) return;
    Navigator.of(context).pop(FluffyPickerResult(filePaths: _selectedFiles.toList()));
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  List<FluffyFileItem> get _visibleItems {
    Iterable<FluffyFileItem> source = _items;
    if (widget.mode == FluffyPickerMode.directory) {
      source = source.where((item) => item.isDirectory);
    }
    final q = _filterQuery.trim().toLowerCase();
    if (q.isNotEmpty) {
      source = source.where((item) => item.name.toLowerCase().contains(q));
    }
    return source.toList();
  }

  IconData _iconForItem(FluffyFileItem item) {
    if (item.isDirectory) return Icons.folder_rounded;
    if (FluffyArchiveService.isSupportedArchive(item.name)) return Icons.folder_zip_rounded;
    return item.name.guessFileType().icon;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final items = _visibleItems;

    return PopScope(
      canPop: !_canGoUp,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _canGoUp) {
          unawaited(_navigateUp());
        }
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Close',
            icon: const Icon(Icons.close_rounded),
            onPressed: () => Navigator.of(context).pop(),
          ),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(
                _currentPath,
                style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
          actions: [
            if (_canGoUp)
              IconButton(
                tooltip: 'Parent Folder',
                icon: const Icon(Icons.arrow_upward_rounded),
                onPressed: () => unawaited(_navigateUp()),
              ),
            IconButton(
              tooltip: 'Search',
              icon: Icon(_searchVisible ? Icons.search_off_rounded : Icons.search_rounded),
              onPressed: () {
                setState(() {
                  _searchVisible = !_searchVisible;
                  if (!_searchVisible) {
                    _searchController.clear();
                    _filterQuery = '';
                  }
                });
              },
            ),
            if (widget.mode == FluffyPickerMode.directory)
              IconButton(
                tooltip: 'New Folder',
                icon: const Icon(Icons.create_new_folder_outlined),
                onPressed: () => unawaited(_createNewFolder()),
              ),
            PopupMenuButton<String>(
              onSelected: (value) {
                if (value == 'hidden') {
                  setState(() => _showHidden = !_showHidden);
                  unawaited(_loadDirectory(_currentPath));
                } else if (value == 'reset') {
                  Navigator.of(context).pop(const FluffyPickerResult(resetToDefault: true));
                } else if (value == 'system') {
                  Navigator.of(context).pop(const FluffyPickerResult(fallbackToSystemPicker: true));
                }
              },
              itemBuilder: (context) => [
                CheckedPopupMenuItem(
                  value: 'hidden',
                  checked: _showHidden,
                  child: const Text('Show Hidden'),
                ),
                if (widget.allowResetToDefault)
                  const PopupMenuItem(
                    value: 'reset',
                    child: Text('Reset to Default Downloads'),
                  ),
                if (widget.allowSystemFallback)
                  const PopupMenuItem(
                    value: 'system',
                    child: Text('Use System File Picker'),
                  ),
              ],
            ),
          ],
        ),
        body: Column(
          children: [
            if (_needsAllFilesPermission)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Material(
                  color: colorScheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(12),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    child: Row(
                      children: [
                        Icon(Icons.folder_open_rounded, color: colorScheme.onSecondaryContainer),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'Grant All Files Access so Fluffy can browse and save to any folder.',
                            style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.onSecondaryContainer),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.tonal(
                          onPressed: () => unawaited(_requestStoragePermission()),
                          child: const Text('Grant'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            if (_searchVisible)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: TextField(
                  controller: _searchController,
                  autofocus: true,
                  decoration: const InputDecoration(
                    isDense: true,
                    prefixIcon: Icon(Icons.search_rounded),
                    hintText: 'Filter current folder...',
                  ),
                  onChanged: (v) => setState(() => _filterQuery = v),
                ),
              ),
            if (_shortcuts.isNotEmpty)
              SizedBox(
                height: 46,
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  scrollDirection: Axis.horizontal,
                  itemCount: _shortcuts.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final shortcut = _shortcuts[index];
                    final active = p.equals(_currentPath, shortcut.path);
                    return ChoiceChip(
                      avatar: Icon(
                        shortcut.isExternal ? Icons.sd_storage_rounded : Icons.folder_rounded,
                        size: 16,
                      ),
                      label: Text(shortcut.label),
                      selected: active,
                      onSelected: (_) => unawaited(_loadDirectory(shortcut.path)),
                    );
                  },
                ),
              ),
            const Divider(height: 1),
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
                                Icon(Icons.folder_off_rounded, size: 48, color: colorScheme.outline),
                                const SizedBox(height: 12),
                                Text(_error!, textAlign: TextAlign.center),
                                const SizedBox(height: 16),
                                Wrap(
                                  spacing: 12,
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
                      : items.isEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.folder_open_rounded, size: 48, color: colorScheme.outline),
                                    const SizedBox(height: 12),
                                    Text(
                                      widget.mode == FluffyPickerMode.directory
                                          ? 'No subfolders here. Tap "Use This Folder" below to select it.'
                                          : 'This folder is empty.',
                                      textAlign: TextAlign.center,
                                    ),
                                    if (_needsAllFilesPermission) ...[
                                      const SizedBox(height: 16),
                                      FilledButton.tonal(
                                        onPressed: () => unawaited(_requestStoragePermission()),
                                        child: const Text('Grant All Files Access'),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            )
                          : ListView.separated(
                              itemCount: items.length,
                              separatorBuilder: (_, _) => const Divider(height: 1, indent: 68),
                              itemBuilder: (context, index) {
                                final item = items[index];
                                final isSelected = !item.isDirectory && _selectedFiles.contains(item.path);
                                return ListTile(
                                  selected: isSelected,
                                  selectedTileColor: colorScheme.primaryContainer.withValues(alpha: 0.35),
                                  leading: CircleAvatar(
                                    backgroundColor: isSelected
                                        ? colorScheme.primary
                                        : (item.isDirectory
                                            ? colorScheme.primaryContainer
                                            : colorScheme.surfaceContainerHighest),
                                    child: Icon(
                                      isSelected ? Icons.check_rounded : _iconForItem(item),
                                      color: isSelected
                                          ? colorScheme.onPrimary
                                          : (item.isDirectory
                                              ? colorScheme.onPrimaryContainer
                                              : colorScheme.onSurfaceVariant),
                                    ),
                                  ),
                                  title: Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                                  subtitle: item.isDirectory
                                      ? const Text('Folder')
                                      : Text(item.size.asReadableFileSize),
                                  trailing: item.isDirectory ? const Icon(Icons.chevron_right_rounded) : null,
                                  onTap: () {
                                    if (item.isDirectory) {
                                      unawaited(_loadDirectory(item.path));
                                    } else {
                                      setState(() {
                                        if (_selectedFiles.contains(item.path)) {
                                          _selectedFiles.remove(item.path);
                                        } else {
                                          _selectedFiles.add(item.path);
                                        }
                                      });
                                    }
                                  },
                                );
                              },
                            ),
            ),
          ],
        ),
        bottomNavigationBar: SafeArea(
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            decoration: BoxDecoration(
              color: theme.scaffoldBackgroundColor,
              border: Border(top: BorderSide(color: colorScheme.outlineVariant)),
            ),
            child: widget.mode == FluffyPickerMode.directory
                ? Row(
                    children: [
                      if (widget.allowResetToDefault) ...[
                        OutlinedButton(
                          onPressed: () => Navigator.of(context).pop(const FluffyPickerResult(resetToDefault: true)),
                          child: const Text('Default'),
                        ),
                        const SizedBox(width: 10),
                      ],
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _currentPath.isEmpty ? null : () => unawaited(_confirmCurrentDirectory()),
                          icon: const Icon(Icons.check_rounded),
                          label: Text(
                            'Use "${p.basename(_currentPath).isEmpty ? _currentPath : p.basename(_currentPath)}"',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                  )
                : Row(
                    children: [
                      Expanded(
                        child: Text(
                          _selectedFiles.isEmpty
                              ? 'Tap files to select'
                              : '${_selectedFiles.length} file(s) selected',
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                      if (_selectedFiles.isNotEmpty) ...[
                        TextButton(
                          onPressed: () => setState(() => _selectedFiles.clear()),
                          child: const Text('Clear'),
                        ),
                        const SizedBox(width: 8),
                      ],
                      FilledButton.icon(
                        onPressed: _selectedFiles.isEmpty ? null : _confirmSelectedFiles,
                        icon: const Icon(Icons.check_rounded),
                        label: const Text('Select'),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}
