import 'dart:typed_data';
import 'dart:ui' as ui;

/// Converts BMP image data to PNG image data using Flutter's built-in codec.
Future<Uint8List> convertBmpToPng(Uint8List bmp) async {
  final codec = await ui.instantiateImageCodec(bmp);
  try {
    final frame = await codec.getNextFrame();
    try {
      final data = await frame.image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) {
        throw Exception('Failed to convert BMP to PNG');
      }
      return data.buffer.asUint8List();
    } finally {
      frame.image.dispose();
    }
  } finally {
    codec.dispose();
  }
}
