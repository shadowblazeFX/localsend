import 'dart:io';

import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:localsend_app/config/theme.dart';
import 'package:localsend_app/gen/strings.g.dart';
import 'package:localsend_app/model/state/server/server_state.dart';
import 'package:localsend_app/pages/home_page.dart';
import 'package:localsend_app/pages/home_page_controller.dart';
import 'package:localsend_app/pages/progress_page.dart';
import 'package:localsend_app/pages/receive_history_page.dart';
import 'package:localsend_app/pages/web_share_page.dart';
import 'package:localsend_app/provider/file_transfer_provider.dart';
import 'package:localsend_app/provider/files_tab_provider.dart';
import 'package:localsend_app/provider/local_ip_provider.dart';
import 'package:localsend_app/provider/network/nearby_devices_provider.dart';
import 'package:localsend_app/provider/network/scan_facade.dart';
import 'package:localsend_app/provider/network/send_provider.dart';
import 'package:localsend_app/provider/network/server/server_provider.dart';
import 'package:localsend_app/provider/receive_history_provider.dart';
import 'package:localsend_app/provider/selection/selected_sending_files_provider.dart';
import 'package:localsend_app/provider/settings_provider.dart';
import 'package:localsend_app/util/device_type_ext.dart';
import 'package:localsend_app/util/file_manager/fluffy_file_service.dart';
import 'package:localsend_app/util/file_type_ext.dart';
import 'package:localsend_app/util/ip_helper.dart';
import 'package:localsend_app/util/native/file_picker.dart';
import 'package:localsend_app/util/native/open_file.dart';
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:localsend_app/widget/responsive_builder.dart';
import 'package:localsend_isolates/model/device.dart';
import 'package:localsend_isolates/model/session_status.dart';
import 'package:localsend_isolates/util/file_size_helper.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';
import 'package:refena_flutter/addons.dart';
import 'package:refena_flutter/refena_flutter.dart';
import 'package:routerino/routerino.dart';

class _QuickCategory {
  final String title;
  final String shortLabel;
  final String subtitle;
  final IconData icon;
  final Color accent;
  final String Function() resolvePath;

  const _QuickCategory({
    required this.title,
    required this.shortLabel,
    required this.subtitle,
    required this.icon,
    required this.accent,
    required this.resolvePath,
  });
}

class ReceiveTab extends StatefulWidget {
  const ReceiveTab();

  @override
  State<ReceiveTab> createState() => _ReceiveTabState();
}

class _ReceiveTabState extends State<ReceiveTab> with Refena {
  @override
  void initState() {
    super.initState();
    ensureRef((ref) async {
      // Lightweight background discovery so 1-tap nearby devices are ready immediately.
      if (ref.read(nearbyDevicesProvider).devices.isEmpty) {
        await ref.global.dispatchAsync(StartSmartScan());
      }
    });
  }

  List<_QuickCategory> _categories() {
    final isAndroid = checkPlatform([TargetPlatform.android]);
    final home = Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'] ?? '/';

    String pickExisting(List<String> candidates, String fallback) {
      for (final path in candidates) {
        if (Directory(path).existsSync()) return path;
      }
      return fallback;
    }

    if (isAndroid) {
      return [
        _QuickCategory(
          title: 'Videos & Movies',
          shortLabel: 'Videos',
          subtitle: 'Movies & recordings',
          icon: Icons.movie_outlined,
          accent: const Color(0xFF7C3AED),
          resolvePath: () => pickExisting(['/storage/emulated/0/Movies', '/storage/emulated/0/DCIM'], '/storage/emulated/0'),
        ),
        _QuickCategory(
          title: 'Photos & Albums',
          shortLabel: 'Photos',
          subtitle: 'Camera & pictures',
          icon: Icons.photo_outlined,
          accent: const Color(0xFF2563EB),
          resolvePath: () => pickExisting(['/storage/emulated/0/DCIM', '/storage/emulated/0/Pictures'], '/storage/emulated/0'),
        ),
        _QuickCategory(
          title: 'Audio & Podcasts',
          shortLabel: 'Audio',
          subtitle: 'Music & voice notes',
          icon: Icons.music_note_outlined,
          accent: const Color(0xFF0891B2),
          resolvePath: () => pickExisting(['/storage/emulated/0/Music', '/storage/emulated/0/Podcasts'], '/storage/emulated/0'),
        ),
        _QuickCategory(
          title: 'Downloads',
          shortLabel: 'Downloads',
          subtitle: 'Received & saved files',
          icon: Icons.download_outlined,
          accent: const Color(0xFF059669),
          resolvePath: () => pickExisting(['/storage/emulated/0/Download'], '/storage/emulated/0'),
        ),
        _QuickCategory(
          title: 'Documents',
          shortLabel: 'Docs',
          subtitle: 'PDFs, docs & archives',
          icon: Icons.description_outlined,
          accent: const Color(0xFFD97706),
          resolvePath: () => pickExisting(['/storage/emulated/0/Documents'], '/storage/emulated/0'),
        ),
        _QuickCategory(
          title: 'All Storage',
          shortLabel: 'All Files',
          subtitle: 'Internal & SD / USB',
          icon: Icons.storage_outlined,
          accent: const Color(0xFF475569),
          resolvePath: () => '/storage/emulated/0',
        ),
      ];
    }

    return [
      _QuickCategory(
        title: 'Downloads',
        shortLabel: 'Downloads',
        subtitle: 'Received & saved',
        icon: Icons.download_outlined,
        accent: const Color(0xFF059669),
        resolvePath: () => pickExisting(['$home/Downloads'], home),
      ),
      _QuickCategory(
        title: 'Videos',
        shortLabel: 'Videos',
        subtitle: 'Movies & clips',
        icon: Icons.movie_outlined,
        accent: const Color(0xFF7C3AED),
        resolvePath: () => pickExisting(['$home/Videos', '$home/Movies'], home),
      ),
      _QuickCategory(
        title: 'Photos',
        shortLabel: 'Photos',
        subtitle: 'Images & albums',
        icon: Icons.photo_outlined,
        accent: const Color(0xFF2563EB),
        resolvePath: () => pickExisting(['$home/Pictures'], home),
      ),
      _QuickCategory(
        title: 'Documents',
        shortLabel: 'Docs',
        subtitle: 'Files & archives',
        icon: Icons.description_outlined,
        accent: const Color(0xFFD97706),
        resolvePath: () => pickExisting(['$home/Documents'], home),
      ),
      _QuickCategory(
        title: 'All Storage',
        shortLabel: 'All Files',
        subtitle: 'Full-screen explorer',
        icon: Icons.storage_outlined,
        accent: const Color(0xFF475569),
        resolvePath: () => home,
      ),
    ];
  }

  Future<void> _openFullScreenFolder(String folderPath) async {
    final target = Directory(folderPath).existsSync()
        ? folderPath
        : await FluffyFileService.getInitialDirectory();
    if (!mounted) return;
    ref.notifier(filesTabNavProvider).openFolder(target);
    ref.redux(homePageControllerProvider).dispatch(ChangeTabAction(HomeTab.files));
  }

  Future<void> _quickSendFiles() async {
    await ref.global.dispatchAsync(
      PickFileAction(
        option: FilePickerOption.file,
        context: context,
      ),
    );
    if (!mounted) return;
    final files = ref.read(selectedSendingFilesProvider);
    if (files.isEmpty) return;

    final nearby = ref.read(nearbyDevicesProvider).allDevices.values.toList();
    if (nearby.length == 1) {
      // Fastest path: exactly one nearby device discovered -> start immediately!
      await ref
          .notifier(sendProvider)
          .startSession(
            target: nearby.first,
            files: files,
            background: false,
          );
      return;
    }
    ref.redux(homePageControllerProvider).dispatch(ChangeTabAction(HomeTab.send));
  }

  Future<void> _quickSendToDevice(Device device) async {
    var files = ref.read(selectedSendingFilesProvider);
    if (files.isEmpty) {
      await ref.global.dispatchAsync(
        PickFileAction(
          option: FilePickerOption.file,
          context: context,
        ),
      );
      if (!mounted) return;
      files = ref.read(selectedSendingFilesProvider);
    }
    if (files.isEmpty || !mounted) return;
    await ref
        .notifier(sendProvider)
        .startSession(
          target: device,
          files: files,
          background: false,
        );
  }

  Future<void> _showNetworkInfoSheet(BuildContext context, ServerState? serverState, List<String> localIps) async {
    final theme = Theme.of(context);
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Device & Network Info', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            _InfoRow(label: t.receiveTab.infoBox.alias, value: serverState?.alias ?? '-'),
            _InfoRow(
              label: t.receiveTab.infoBox.ip,
              value: localIps.isEmpty ? t.general.unknown : localIps.join(', '),
            ),
            _InfoRow(label: t.receiveTab.infoBox.port, value: serverState?.port.toString() ?? '-'),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () async {
                  Navigator.pop(ctx);
                  await context.global.dispatchAsync(NavigateAction.push(const WebSharePage()));
                },
                icon: const Icon(Icons.language_rounded, size: 18),
                label: Text(t.receiveTab.link),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final alias = context.watch(settingsProvider.select((s) => s.alias));
    final serverState = context.watch(serverProvider);
    final localIps = context.watch(localIpProvider.select((s) => s.localIps));
    final nearbyDevices = context.watch(nearbyDevicesProvider).allDevices.values.toList();
    final history = context.watch(receiveHistoryProvider);
    final sendSessions = context.watch(sendProvider);
    final transferNotifier = context.watch(fileTransferProvider);

    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isLight = theme.brightness == Brightness.light;
    final primaryIp = localIps.isNotEmpty ? localIps.first : null;
    final visualCode = serverState == null
        ? t.general.offline
        : (localIps.isEmpty ? 'Ready' : localIps.map((ip) => '#${ip.visualId}').toSet().join('  '));
    final qrPayload = (serverState != null && primaryIp != null)
        ? '${serverState.https ? 'https' : 'http'}://$primaryIp:${serverState.port}'
        : null;

    // Detect active incoming or outgoing transfer for the clean linear progress card.
    final activeReceive = serverState?.session;
    final activeSend = sendSessions.values
        .where((s) => s.status == SessionStatus.sending || s.status == SessionStatus.waiting)
        .firstOrNull;

    String? activeTitle;
    double activeProgress = 0;
    String? activeSessionId;
    if (activeReceive != null && activeReceive.status == SessionStatus.sending) {
      final ids = activeReceive.files.keys;
      final total = ids.isEmpty ? 1 : ids.length;
      final sum = ids.fold<double>(0, (acc, id) => acc + transferNotifier.getProgress(sessionId: activeReceive.sessionId, fileId: id));
      activeProgress = (sum / total).clamp(0.0, 1.0);
      activeTitle = 'Incoming: ${activeReceive.files.length} file${activeReceive.files.length == 1 ? '' : 's'} · ${(activeProgress * 100).round()}%';
      activeSessionId = activeReceive.sessionId;
    } else if (activeSend != null) {
      final ids = activeSend.files.keys;
      final total = ids.isEmpty ? 1 : ids.length;
      final sum = ids.fold<double>(0, (acc, id) => acc + transferNotifier.getProgress(sessionId: activeSend.sessionId, fileId: id));
      activeProgress = (sum / total).clamp(0.0, 1.0);
      activeTitle = 'Sending to ${activeSend.target.alias}: ${activeSend.files.length} file${activeSend.files.length == 1 ? '' : 's'} · ${(activeProgress * 100).round()}%';
      activeSessionId = activeSend.sessionId;
    }

    final categories = _categories();

    return ResponsiveBuilder(
      builder: (sizing) {
        final isWide = !sizing.isMobile;
        final horizontalPad = isWide ? 24.0 : 16.0;

        return ListView(
          padding: EdgeInsets.fromLTRB(horizontalPad, 14, horizontalPad, 24),
          children: [
            // Top Minimal Brand Bar
            Row(
              children: [
                if (sizing.isMobile) ...[
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: cs.primary,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.wifi_tethering_rounded, color: Colors.white, size: 17),
                  ),
                  const SizedBox(width: 9),
                  Text(
                    'BEAM',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.7,
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Flexible(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: isLight ? const Color(0xFFEFF4FB) : cs.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: serverState != null ? const Color(0xFF10B981) : Colors.grey,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            serverState?.alias ?? alias,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const Spacer(),
                IconButton(
                  tooltip: t.receiveHistoryPage.title,
                  visualDensity: VisualDensity.compact,
                  onPressed: () async {
                    await context.push(() => const ReceiveHistoryPage());
                  },
                  icon: const Icon(Icons.history_rounded, size: 21),
                ),
                IconButton(
                  tooltip: 'Network Info',
                  visualDensity: VisualDensity.compact,
                  onPressed: () async => _showNetworkInfoSheet(context, serverState, localIps),
                  icon: const Icon(Icons.info_outline_rounded, size: 21),
                ),
              ],
            ),

            const SizedBox(height: 14),

            // Quick Connect Card (Direct QR + Bold Connect Code)
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: EdgeInsets.all(isWide ? 20 : 14),
                child: Row(
                  children: [
                    if (qrPayload != null)
                      Container(
                        width: isWide ? 84 : 64,
                        height: isWide ? 84 : 64,
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: beamLightBorder),
                        ),
                        child: PrettyQrView.data(
                          errorCorrectLevel: QrErrorCorrectLevel.M,
                          data: qrPayload,
                          decoration: const PrettyQrDecoration(
                            shape: PrettyQrSmoothSymbol(
                              roundFactor: 0,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        ),
                      )
                    else
                      Container(
                        width: isWide ? 84 : 64,
                        height: isWide ? 84 : 64,
                        decoration: BoxDecoration(
                          color: cs.primaryContainer.withValues(alpha: 0.4),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(Icons.wifi_off_rounded, color: cs.primary, size: 28),
                      ),
                    SizedBox(width: isWide ? 20 : 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Quick Connect',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: cs.onSurfaceVariant,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            visualCode,
                            style: (isWide ? theme.textTheme.headlineMedium : theme.textTheme.titleLarge)?.copyWith(
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.0,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            primaryIp != null
                                ? 'Ready on Wi-Fi · $primaryIp'
                                : 'Connect to the same Wi-Fi to transfer',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: t.receiveTab.link,
                      onPressed: () async {
                        await context.global.dispatchAsync(NavigateAction.push(const WebSharePage()));
                      },
                      icon: Icon(Icons.qr_code_2_rounded, color: cs.primary),
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 12),

            // Primary Fast-Share Action + 1-Tap Nearby Devices Strip
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () async => _quickSendFiles(),
                    icon: const Icon(Icons.send_rounded, size: 18),
                    label: const Text('Send Files', style: TextStyle(fontWeight: FontWeight.w600)),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                OutlinedButton.icon(
                  onPressed: () async {
                    final dir = await FluffyFileService.getInitialDirectory();
                    await _openFullScreenFolder(dir);
                  },
                  icon: const Icon(Icons.folder_open_rounded, size: 18),
                  label: const Text('Full Files'),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ],
            ),

            // 1-Tap Instant Send to Discovered Nearby Devices (No Extra Clicks!)
            if (nearbyDevices.isNotEmpty) ...[
              const SizedBox(height: 12),
              SizedBox(
                height: 44,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: nearbyDevices.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (_, index) {
                    final device = nearbyDevices[index];
                    return ActionChip(
                      avatar: Icon(device.deviceType.icon, size: 16, color: cs.primary),
                      label: Text(
                        'Send to ${device.alias}',
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                      ),
                      backgroundColor: isLight ? Colors.white : cs.surfaceContainerHigh,
                      side: BorderSide(color: cs.primary.withValues(alpha: 0.35)),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      onPressed: () async => _quickSendToDevice(device),
                    );
                  },
                ),
              ),
            ],

            // Clean Linear Active Transfer State (shown during transfers)
            if (activeTitle != null) ...[
              const SizedBox(height: 14),
              Card(
                margin: EdgeInsets.zero,
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: activeSessionId == null
                      ? null
                      : () async {
                          await context.push(
                            () => ProgressPage(
                              showAppBar: true,
                              closeSessionOnClose: false,
                              sessionId: activeSessionId!,
                            ),
                          );
                        },
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              'Active Transfer',
                              style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700),
                            ),
                            const Spacer(),
                            Text(
                              activeTitle,
                              style: theme.textTheme.labelSmall?.copyWith(color: cs.primary, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: LinearProgressIndicator(
                            value: activeProgress > 0 ? activeProgress : null,
                            minHeight: 7,
                            backgroundColor: isLight ? const Color(0xFFE5EAF1) : cs.surfaceContainerHighest,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],

            const SizedBox(height: 18),

            // File Manager Section Header
            Row(
              children: [
                Text(
                  'File Manager',
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
                const Spacer(),
                TextButton(
                  onPressed: () async {
                    final dir = await FluffyFileService.getInitialDirectory();
                    await _openFullScreenFolder(dir);
                  },
                  child: const Text('Open full screen'),
                ),
              ],
            ),
            const SizedBox(height: 6),

            // Responsive File Manager Categories (3-col Grid on TV/Wide, Clean Strip on Mobile)
            if (isWide)
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                  childAspectRatio: 2.5,
                ),
                itemCount: categories.length,
                itemBuilder: (_, index) {
                  final cat = categories[index];
                  return Card(
                    margin: EdgeInsets.zero,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () async => _openFullScreenFolder(cat.resolvePath()),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        child: Row(
                          children: [
                            Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                color: cat.accent.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Icon(cat.icon, color: cat.accent, size: 20),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    cat.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                                  ),
                                  Text(
                                    cat.subtitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              )
            else
              SizedBox(
                height: 40,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: categories.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (_, index) {
                    final cat = categories[index];
                    return OutlinedButton.icon(
                      onPressed: () async => _openFullScreenFolder(cat.resolvePath()),
                      icon: Icon(cat.icon, size: 16, color: cat.accent),
                      label: Text(cat.shortLabel, style: const TextStyle(fontSize: 13)),
                      style: OutlinedButton.styleFrom(
                        backgroundColor: isLight ? Colors.white : cs.surfaceContainerHigh,
                        side: BorderSide(color: isLight ? beamLightBorder : cs.outlineVariant),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                      ),
                    );
                  },
                ),
              ),

            // Recent Activity Card (just like Concept 02 Beam Mobile)
            if (history.isNotEmpty) ...[
              const SizedBox(height: 18),
              Row(
                children: [
                  Text(
                    'Recent Activity',
                    style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () async {
                      await context.push(() => const ReceiveHistoryPage());
                    },
                    child: const Text('Show all'),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Card(
                margin: EdgeInsets.zero,
                child: Column(
                  children: [
                    for (int i = 0; i < (history.length > 3 ? 3 : history.length); i++) ...[
                      if (i > 0) Divider(height: 1, color: isLight ? beamLightBorder : cs.outlineVariant),
                      ListTile(
                        dense: true,
                        leading: Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: cs.primary.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: Icon(history[i].fileType.icon, size: 18, color: cs.primary),
                        ),
                        title: Text(
                          history[i].fileName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w500, fontSize: 13.5),
                        ),
                        subtitle: Text(
                          'Done · ${history[i].fileSize.asReadableFileSize}',
                          style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                        ),
                        trailing: const Icon(Icons.check_circle_rounded, color: Color(0xFF10B981), size: 20),
                        onTap: history[i].path == null
                            ? null
                            : () async {
                                await openFile(context, history[i].fileType, history[i].path!);
                              },
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;

  const _InfoRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          SizedBox(
            width: 84,
            child: Text(label, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ),
          Expanded(
            child: SelectableText(value, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }
}
