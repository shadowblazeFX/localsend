import 'dart:io';

import 'package:flutter/material.dart';
import 'package:localsend_app/util/native/channel/android_channel.dart' as android_channel;
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:localsend_app/widget/dialogs/cannot_open_file_dialog.dart';
import 'package:localsend_isolates/model/file_type.dart';
import 'package:localsend_isolates/util/content_uri_helper.dart';
import 'package:open_file/open_file.dart';
import 'package:permission_handler/permission_handler.dart';

/// Opens the selected file which is stored on the device.
Future<void> openFile(
  BuildContext context,
  FileType fileType,
  String filePath, {
  void Function()? onDeleteTap,
}) async {
  if ((fileType == FileType.apk || filePath.toLowerCase().endsWith('.apk')) && checkPlatform([TargetPlatform.android])) {
    await Permission.requestInstallPackages.request();
  }

  var effectivePath = filePath;
  if (effectivePath.startsWith('content://')) {
    final resolvedPath = ContentUriHelper.tryConvertToFilePath(effectivePath);
    if (resolvedPath != null && File(resolvedPath).existsSync()) {
      effectivePath = resolvedPath;
    } else {
      await android_channel.openContentUri(uri: effectivePath);
      return;
    }
  }

  final fileOpenResult = await OpenFile.open(effectivePath);
  if (fileOpenResult.type != ResultType.done && context.mounted) {
    await CannotOpenFileDialog.open(context, effectivePath, onDeleteTap);
  }
}
