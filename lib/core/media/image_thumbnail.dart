import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

Future<Uint8List> createImageThumbnail(Uint8List bytes) =>
    resizeImageBytes(bytes, 512);

Future<Uint8List> resizeImageBytes(Uint8List bytes, int maxEdge) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  final descriptor = await ui.ImageDescriptor.encoded(buffer);
  final scale = math.min(
    1.0,
    maxEdge / math.max(descriptor.width, descriptor.height),
  );
  final codec = await descriptor.instantiateCodec(
    targetWidth: (descriptor.width * scale).round().clamp(1, maxEdge),
    targetHeight: (descriptor.height * scale).round().clamp(1, maxEdge),
  );
  try {
    final image = (await codec.getNextFrame()).image;
    try {
      return (await image.toByteData(
        format: ui.ImageByteFormat.png,
      ))!.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  } finally {
    codec.dispose();
    descriptor.dispose();
    buffer.dispose();
  }
}
