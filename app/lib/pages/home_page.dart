import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:localsend_app/config/init.dart';
import 'package:localsend_app/config/theme.dart';
import 'package:localsend_app/gen/strings.g.dart';
import 'package:localsend_app/pages/home_page_controller.dart';
import 'package:localsend_app/pages/tabs/files_tab.dart';
import 'package:localsend_app/pages/tabs/receive_tab.dart';
import 'package:localsend_app/pages/tabs/send_tab.dart';
import 'package:localsend_app/pages/tabs/settings_tab.dart';
import 'package:localsend_app/provider/selection/selected_sending_files_provider.dart';
import 'package:localsend_app/util/native/cross_file_converters.dart';
import 'package:localsend_app/widget/responsive_builder.dart';
import 'package:refena_flutter/refena_flutter.dart';

enum HomeTab {
  receive(Icons.dashboard_outlined, Icons.dashboard_rounded),
  send(Icons.send_outlined, Icons.send_rounded),
  files(Icons.folder_outlined, Icons.folder_rounded),
  settings(Icons.settings_outlined, Icons.settings_rounded)
  ;

  const HomeTab(this.icon, this.selectedIcon);

  final IconData icon;
  final IconData selectedIcon;

  String get label {
    switch (this) {
      case HomeTab.receive:
        return 'Home';
      case HomeTab.send:
        return t.sendTab.title;
      case HomeTab.files:
        return 'Files';
      case HomeTab.settings:
        return t.settingsTab.title;
    }
  }
}

class HomePage extends StatefulWidget {
  final HomeTab initialTab;

  /// It is important for the initializing step
  /// because the first init clears the cache
  final bool appStart;

  const HomePage({
    required this.initialTab,
    required this.appStart,
    super.key,
  });

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with Refena {
  bool _dragAndDropIndicator = false;

  @override
  void initState() {
    super.initState();

    ensureRef((ref) async {
      ref.redux(homePageControllerProvider).dispatch(ChangeTabAction(widget.initialTab));
      await postInit(context, ref, widget.appStart);
    });
  }

  @override
  Widget build(BuildContext context) {
    Translations.of(context); // rebuild on locale change
    final vm = context.watch(homePageControllerProvider);
    final isFullScreenFiles = vm.currentTab == HomeTab.files;
    final theme = Theme.of(context);
    final isLight = theme.brightness == Brightness.light;

    return DropTarget(
      onDragEntered: (_) {
        setState(() {
          _dragAndDropIndicator = true;
        });
      },
      onDragExited: (_) {
        setState(() {
          _dragAndDropIndicator = false;
        });
      },
      onDragDone: (event) async {
        final droppedDirectories = event.files.where((file) => Directory(file.path).existsSync()).toList();
        final droppedFiles = event.files.where((file) => !Directory(file.path).existsSync()).toList();

        for (final directory in droppedDirectories) {
          await ref.redux(selectedSendingFilesProvider).dispatchAsync(AddDirectoryAction(directory.path));
        }

        if (droppedFiles.isNotEmpty) {
          await ref
              .redux(selectedSendingFilesProvider)
              .dispatchAsync(
                AddFilesAction(
                  files: droppedFiles,
                  converter: CrossFileConverters.convertXFile,
                ),
              );
        }

        vm.changeTab(HomeTab.send);
      },
      child: ResponsiveBuilder(
        builder: (sizingInformation) {
          final showSideRail = !sizingInformation.isMobile && !isFullScreenFiles;
          final showBottomNav = sizingInformation.isMobile && !isFullScreenFiles;

          return Scaffold(
            body: Row(
              children: [
                if (showSideRail)
                  Container(
                    decoration: BoxDecoration(
                      color: theme.cardColor,
                      border: Border(
                        right: BorderSide(
                          color: isLight ? beamLightBorder : theme.colorScheme.outlineVariant,
                        ),
                      ),
                    ),
                    child: NavigationRail(
                      selectedIndex: vm.currentTab.index,
                      onDestinationSelected: (index) => vm.changeTab(HomeTab.values[index]),
                      extended: sizingInformation.isDesktop,
                      backgroundColor: Colors.transparent,
                      indicatorColor: isLight ? const Color(0xFFDBEAFE) : theme.colorScheme.primaryContainer,
                      leading: Padding(
                        padding: EdgeInsets.symmetric(
                          vertical: 18,
                          horizontal: sizingInformation.isDesktop ? 16 : 8,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 32,
                              height: 32,
                              decoration: BoxDecoration(
                                color: theme.colorScheme.primary,
                                borderRadius: BorderRadius.circular(9),
                              ),
                              child: const Icon(Icons.wifi_tethering_rounded, color: Colors.white, size: 18),
                            ),
                            if (sizingInformation.isDesktop) ...[
                              const SizedBox(width: 10),
                              Text(
                                'BEAM',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.8,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      destinations: HomeTab.values.map((tab) {
                        return NavigationRailDestination(
                          icon: Icon(tab.icon),
                          selectedIcon: Icon(tab.selectedIcon, color: theme.colorScheme.primary),
                          label: Text(tab.label),
                        );
                      }).toList(),
                    ),
                  ),
                Expanded(
                  child: SafeArea(
                    left: sizingInformation.isMobile || isFullScreenFiles,
                    child: Stack(
                      children: [
                        PageView(
                          controller: vm.controller,
                          physics: const NeverScrollableScrollPhysics(),
                          children: const [
                            ReceiveTab(),
                            SendTab(),
                            FilesTab(),
                            SettingsTab(),
                          ],
                        ),
                        if (_dragAndDropIndicator)
                          Container(
                            width: double.infinity,
                            color: theme.scaffoldBackgroundColor,
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(Icons.file_download_outlined, size: 96, color: theme.colorScheme.primary),
                                const SizedBox(height: 20),
                                Text(t.sendTab.placeItems, style: theme.textTheme.titleLarge),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            bottomNavigationBar: showBottomNav
                ? Container(
                    decoration: BoxDecoration(
                      border: Border(
                        top: BorderSide(
                          color: isLight ? beamLightBorder : theme.colorScheme.outlineVariant,
                        ),
                      ),
                    ),
                    child: NavigationBar(
                      selectedIndex: vm.currentTab.index,
                      onDestinationSelected: (index) => vm.changeTab(HomeTab.values[index]),
                      destinations: HomeTab.values.map((tab) {
                        return NavigationDestination(
                          icon: Icon(tab.icon),
                          selectedIcon: Icon(tab.selectedIcon),
                          label: tab.label,
                        );
                      }).toList(),
                    ),
                  )
                : null,
          );
        },
      ),
    );
  }
}
