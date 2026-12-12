import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:localsend_app/config/theme.dart';
import 'package:localsend_app/gen/strings.g.dart';
import 'package:localsend_app/model/send_mode.dart';
import 'package:localsend_app/pages/device_details_page.dart';
import 'package:localsend_app/pages/selected_files_page.dart';
import 'package:localsend_app/pages/tabs/send_tab_vm.dart';
import 'package:localsend_app/provider/file_transfer_provider.dart';
import 'package:localsend_app/provider/network/nearby_devices_provider.dart';
import 'package:localsend_app/provider/network/scan_facade.dart';
import 'package:localsend_app/provider/network/send_provider.dart';
import 'package:localsend_app/provider/selection/selected_sending_files_provider.dart';
import 'package:localsend_app/provider/settings_provider.dart';
import 'package:localsend_app/util/favorites.dart';
import 'package:localsend_app/util/native/file_picker.dart';
import 'package:localsend_app/widget/custom_icon_button.dart';
import 'package:localsend_app/widget/dialogs/add_file_dialog.dart';
import 'package:localsend_app/widget/file_thumbnail.dart';
import 'package:localsend_app/widget/list_tile/device_list_tile.dart';
import 'package:localsend_app/widget/responsive_list_view.dart';
import 'package:localsend_isolates/model/device.dart';
import 'package:localsend_isolates/model/session_status.dart';
import 'package:localsend_isolates/util/file_size_helper.dart';
import 'package:refena_flutter/refena_flutter.dart';
import 'package:routerino/routerino.dart';

const _horizontalPadding = 16.0;
final pickerOptions = FilePickerOption.getOptionsForPlatform();

class SendTab extends StatelessWidget {
  const SendTab();

  @override
  Widget build(BuildContext context) {
    return ViewModelBuilder(
      provider: (ref) => sendTabVmProvider,
      init: (context) async => context.global.dispatchAsync(SendTabInitAction(context)), // ignore: discarded_futures
      builder: (context, vm) {
        final ref = context.ref;
        final theme = Theme.of(context);
        final cs = theme.colorScheme;
        final isLight = theme.brightness == Brightness.light;
        final scanning = ref.watch(nearbyDevicesProvider.select((s) => s.runningIps.isNotEmpty));

        return ResponsiveListView(
          padding: EdgeInsets.zero,
          children: [
            const SizedBox(height: 14),

            // Queued files compact summary card (if user already selected files)
            if (vm.selectedFiles.isNotEmpty)
              Card(
                margin: const EdgeInsets.fromLTRB(_horizontalPadding, 0, _horizontalPadding, 14),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 10, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            '${vm.selectedFiles.length} selected · ${vm.selectedFiles.fold(0, (prev, curr) => prev + curr.size).asReadableFileSize}',
                            style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          const Spacer(),
                          TextButton(
                            onPressed: () async => context.push(() => const SelectedFilesPage()),
                            child: Text(t.general.edit),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            onPressed: () => ref.redux(selectedSendingFilesProvider).dispatch(ClearSelectionAction()),
                            icon: Icon(Icons.close_rounded, size: 18, color: cs.onSurfaceVariant),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      SizedBox(
                        height: defaultThumbnailSize,
                        child: ListView.builder(
                          scrollDirection: Axis.horizontal,
                          itemCount: vm.selectedFiles.length,
                          itemBuilder: (_, index) => Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: SmartFileThumbnail.fromCrossFile(vm.selectedFiles[index]),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          onPressed: () async {
                            await AddFileDialog.open(context: context, options: pickerOptions);
                          },
                          icon: const Icon(Icons.add_rounded, size: 18),
                          label: Text(t.general.add),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

            // Compact 1-Row Fast Picker Strip (no huge multi-row button bloat)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: _horizontalPadding),
              child: SizedBox(
                height: 40,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: pickerOptions.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (_, index) {
                    final option = pickerOptions[index];
                    return OutlinedButton.icon(
                      onPressed: () async => ref.global.dispatchAsync(
                        PickFileAction(option: option, context: context),
                      ),
                      icon: Icon(option.icon, size: 16, color: cs.primary),
                      label: Text(option.label, style: const TextStyle(fontSize: 13)),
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
            ),

            const SizedBox(height: 16),

            // Nearby Devices Header (Front & Center for 1-tap instant send!)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: _horizontalPadding),
              child: Row(
                children: [
                  Text(
                    t.sendTab.nearbyDevices,
                    style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(width: 8),
                  if (scanning)
                    SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2, color: cs.primary),
                    ),
                  const Spacer(),
                  CustomIconButton(
                    onPressed: () async {
                      await ref.global.dispatchAsync(StartSmartScan());
                    },
                    child: const Icon(Icons.refresh_rounded, size: 20),
                  ),
                  CustomIconButton(
                    onPressed: () async => vm.onTapAddress(context),
                    child: const Icon(Icons.dialpad_rounded, size: 20),
                  ),
                  CustomIconButton(
                    onPressed: () async => vm.onTapFavorite(context),
                    child: const Icon(Icons.favorite_outline_rounded, size: 20),
                  ),
                  PopupMenuButton<SendMode>(
                    tooltip: t.sendTab.sendMode,
                    icon: Icon(
                      switch (vm.sendMode) {
                        SendMode.single => Icons.looks_one_outlined,
                        SendMode.multiple => Icons.dynamic_feed_outlined,
                        SendMode.link => Icons.link_rounded,
                      },
                      size: 20,
                    ),
                    onSelected: (mode) async => vm.onTapSendMode(context, mode),
                    itemBuilder: (_) => SendMode.values
                        .map(
                          (m) => PopupMenuItem(
                            value: m,
                            child: Text(m.humanName),
                          ),
                        )
                        .toList(),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 8),

            // Nearby Devices List (Tap any device -> instant pick & send!)
            if (vm.nearbyDevices.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: _horizontalPadding),
                child: Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
                    child: Column(
                      children: [
                        Icon(Icons.devices_rounded, size: 36, color: cs.onSurfaceVariant),
                        const SizedBox(height: 10),
                        Text(
                          'Looking for nearby devices on Wi-Fi...',
                          style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Tap any discovered device to send immediately without extra clicks.',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                        ),
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          onPressed: () async => ref.global.dispatchAsync(StartSmartScan()),
                          icon: const Icon(Icons.refresh_rounded, size: 17),
                          label: const Text('Scan again'),
                        ),
                      ],
                    ),
                  ),
                ),
              )
            else
              ...vm.nearbyDevices.map((device) {
                final favoriteEntry = vm.favoriteDevices.findDevice(device);
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10, left: _horizontalPadding, right: _horizontalPadding),
                  child: Consumer(
                    builder: (context, ref) {
                      final session = ref.watch(sendProvider).values.firstWhereOrNull((s) => s.target.ip == device.ip);
                      final String? info;
                      if (session != null) {
                        info = switch (session.status) {
                          SessionStatus.waiting => t.sendPage.waiting,
                          SessionStatus.sending => () {
                            final transfer = ref.watch(fileTransferProvider);
                            final ids = session.files.keys;
                            final total = ids.isEmpty ? 1 : ids.length;
                            final sum = ids.fold<double>(
                              0,
                              (acc, id) => acc + transfer.getProgress(sessionId: session.sessionId, fileId: id),
                            );
                            return '${((sum / total) * 100).round()}%';
                          }(),
                          SessionStatus.finished => t.general.finished,
                          SessionStatus.finishedWithErrors => t.progressPage.total.title.finishedError,
                          SessionStatus.declined => t.sendPage.rejected,
                          SessionStatus.canceledBySender => t.progressPage.total.title.canceledSender,
                          SessionStatus.canceledByReceiver => t.progressPage.total.title.canceledReceiver,
                          SessionStatus.tooManyAttempts => t.sendPage.tooManyAttempts,
                          SessionStatus.recipientBusy => t.sendPage.busy,
                        };
                      } else {
                        info = null;
                      }

                      return DeviceListTile(
                        device: device,
                        isFavorite: favoriteEntry != null,
                        nameOverride: favoriteEntry?.alias,
                        info: info,
                        onFavoriteTap: () async {
                          await ref.notifier(settingsProvider).setFavorite(device: device, alias: favoriteEntry == null ? device.alias : null);
                        },
                        onTap: () async {
                          if (vm.sendMode == SendMode.multiple) {
                            await vm.onTapDeviceMultiSend(context, device);
                          } else {
                            await vm.onTapDevice(context, device);
                          }
                        },
                        onInfoTap: () async {
                          await context.push(() => DeviceDetailsPage(device: device));
                        },
                      );
                    },
                  ),
                );
              }),

            const SizedBox(height: 24),
          ],
        );
      },
    );
  }
}
