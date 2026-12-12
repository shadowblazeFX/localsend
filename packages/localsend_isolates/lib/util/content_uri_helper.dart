class ContentUriHelper {
  /// Converts
  /// content://com.android.externalstorage.documents/tree/primary%3ADocuments
  /// to primary:Documents
  static String? getPathFromTreeUri(String uri) {
    final index = uri.indexOf('/tree/');
    if (index == -1) {
      return null;
    }

    return Uri.decodeComponent(uri.substring(index + 6));
  }

  /// Converts
  /// primary:Documents to Documents
  /// "primary:Documents/Some Folder" to "Some Folder"
  static String? getEntityNameFromPath(String path) {
    final parts = path.replaceAll(':', '/').split('/');
    for (int i = parts.length - 1; i >= 0; i--) {
      if (parts[i].isNotEmpty) {
        return parts[i];
      }
    }

    return null;
  }

  /// Converts
  /// content://com.android.externalstorage.documents/tree/primary%3ADocuments%2FOffice%20Lens/document/primary%3ADocuments%2FOffice%20Lens%2FTest.pdf
  /// to
  /// Office Lens/Test.pdf
  static String? guessRelativePathFromPickedFileContentUri({
    required String folderContentUri,
    required String basePath,
    required String folderName,
    required String uri,
  }) {
    final withoutFolder = uri.replaceFirst(folderContentUri, '');
    String fileUri = withoutFolder;
    if (withoutFolder.startsWith('/document/')) {
      fileUri = withoutFolder.substring(10);
    }

    final decoded = Uri.decodeComponent(fileUri);
    final withoutBasePath = decoded.replaceFirst(basePath, '');
    if (withoutBasePath.startsWith('/')) {
      return '$folderName$withoutBasePath';
    } else {
      return '$folderName/$withoutBasePath';
    }
  }

  /// Converts
  /// content://com.android.externalstorage.documents/tree/primary%3ALocalSend
  /// to
  /// content://com.android.externalstorage.documents/tree/primary%3ALocalSend/document/primary%3ALocalSend
  /// or
  /// content://com.android.externalstorage.documents/tree/primary%3ALocalSend/document/primary%3ALocalSend%2FsubFolder
  static String convertTreeUriToDocumentUri({
    required String treeUri,
    String? suffix,
  }) {
    final index = treeUri.indexOf('/tree/');
    final treePath = treeUri.substring(index + 6);

    if (suffix == null) {
      return '$treeUri/document/$treePath';
    } else {
      return '$treeUri/document/$treePath%2F${Uri.encodeComponent(suffix)}';
    }
  }

  /// Converts
  /// content://com.android.externalstorage.documents/tree/primary%3ALocalSend/subFolder
  /// to
  /// content://com.android.externalstorage.documents/tree/primary%3ALocalSend%2FsubFolder
  static String encodeTreeUri(String uri) {
    final treeIndex = uri.indexOf('/tree/');
    if (treeIndex == -1) {
      return uri;
    }

    final encodedPath = Uri.encodeComponent(Uri.decodeComponent(uri.substring(treeIndex + 6)));
    return uri.substring(0, treeIndex + 6) + encodedPath;
  }

  /// Attempts to resolve an Android ExternalStorageProvider content URI
  /// (e.g. content://com.android.externalstorage.documents/tree/primary%3ADownload
  /// or .../tree/1234-5678%3AMovies/document/1234-5678%3AMovies%2Fclip.mp4)
  /// into a direct filesystem path (/storage/emulated/0/... or /storage/1234-5678/...).
  /// Returns null if the URI is not from com.android.externalstorage.documents
  /// or cannot be safely resolved.
  static String? tryConvertToFilePath(String uri) {
    if (!uri.startsWith('content://com.android.externalstorage.documents/')) {
      return null;
    }
    final parsed = Uri.tryParse(uri);
    if (parsed == null) {
      return null;
    }
    final segments = parsed.pathSegments;
    String? docId;
    final docIndex = segments.indexOf('document');
    if (docIndex != -1 && docIndex + 1 < segments.length) {
      docId = segments[docIndex + 1];
    } else {
      final treeIndex = segments.indexOf('tree');
      if (treeIndex != -1 && treeIndex + 1 < segments.length) {
        docId = segments[treeIndex + 1];
      }
    }
    if (docId == null || docId.isEmpty) {
      return null;
    }
    final decoded = Uri.decodeComponent(docId);
    final colonIndex = decoded.indexOf(':');
    if (colonIndex == -1) {
      return null;
    }
    final volume = decoded.substring(0, colonIndex);
    final relative = decoded.substring(colonIndex + 1);
    if (volume.isEmpty || volume.contains('/') || volume == '..') {
      return null;
    }
    final relParts = relative.split('/').where((part) => part.isNotEmpty).toList();
    if (relParts.any((part) => part == '..' || part == '.')) {
      return null;
    }
    final String baseDir;
    if (volume.toLowerCase() == 'primary') {
      baseDir = '/storage/emulated/0';
    } else if (volume.toLowerCase() == 'home') {
      baseDir = '/storage/emulated/0/Documents';
    } else {
      baseDir = '/storage/$volume';
    }
    if (relParts.isEmpty) {
      return baseDir;
    }
    return '$baseDir/${relParts.join('/')}';
  }
}
