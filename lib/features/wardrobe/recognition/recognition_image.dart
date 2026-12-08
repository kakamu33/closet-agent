import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

final recognitionImagePreparerProvider =
    Provider<Future<Uint8List> Function(Uint8List)>((ref) => recognitionImage);

/// Analysis derivative only; never replaces the user's full-resolution photo.
Future<Uint8List> recognitionImage(Uint8List bytes) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  final descriptor = await ui.ImageDescriptor.encoded(buffer);
  final scale = math.min(
    1.0,
    1024 / math.max(descriptor.width, descriptor.height),
  );
  final codec = await descriptor.instantiateCodec(
    targetWidth: (descriptor.width * scale).round(),
    targetHeight: (descriptor.height * scale).round(),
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
