import 'package:file_picker/file_picker.dart';
import 'package:file_selector/file_selector.dart' as file_selector;
import 'package:flutter/foundation.dart';
import 'package:localsend_app/pages/fluffy_picker_page.dart';
import 'package:localsend_app/provider/device_info_provider.dart';
import 'package:localsend_app/util/native/channel/android_channel.dart' as android_channel;
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:refena_flutter/refena_flutter.dart';
import 'package:routerino/routerino.dart';

/// Opens the built-in Fluffy folder picker (no external file app required).
/// Returns null if the user cancels the selection.
Future<String?> pickDirectoryPath({
  String? initialPath,
  bool requireWritable = false,
  String title = 'Choose Folder',
}) async {
  final context = Routerino.context;
  if (context.mounted && checkPlatform([TargetPlatform.android, TargetPlatform.linux, TargetPlatform.windows, TargetPlatform.macOS])) {
    final result = await FluffyPickerPage.pickDirectory(
      context,
      title: title,
      initialPath: initialPath,
      requireWritable: requireWritable,
    );
    if (result == null) {
      return null;
    }
    if (!result.fallbackToSystemPicker) {
      return result.directoryPath;
    }
  }

  return pickDirectoryPathSystem();
}

/// Opens the OS/system directory picker as an explicit fallback.
Future<String?> pickDirectoryPathSystem() async {
  if (defaultTargetPlatform == TargetPlatform.android &&
      (RefenaScope.defaultRef.read(deviceRawInfoProvider).androidSdkInt ?? 0) >= android_channel.contentUriMinSdk) {
    return await android_channel.pickDirectoryPathAndroid();
  }

  if (checkPlatform([TargetPlatform.android, TargetPlatform.iOS])) {
    return await FilePicker.getDirectoryPath();
  } else {
    return await file_selector.getDirectoryPath();
  }
}
