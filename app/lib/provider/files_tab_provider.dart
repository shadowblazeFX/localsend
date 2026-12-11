import 'package:refena_flutter/refena_flutter.dart';

class FilesTabNavigationRequest {
  final String path;
  final String? highlightFileName;
  final int requestId;

  const FilesTabNavigationRequest({
    required this.path,
    this.highlightFileName,
    required this.requestId,
  });
}

final filesTabNavProvider = NotifierProvider<FilesTabNavNotifier, FilesTabNavigationRequest?>(
  (ref) => FilesTabNavNotifier(),
);

class FilesTabNavNotifier extends Notifier<FilesTabNavigationRequest?> {
  int _counter = 0;

  @override
  FilesTabNavigationRequest? init() => null;

  void openFolder(String path, {String? highlightFileName}) {
    _counter++;
    state = FilesTabNavigationRequest(
      path: path,
      highlightFileName: highlightFileName,
      requestId: _counter,
    );
  }
}
