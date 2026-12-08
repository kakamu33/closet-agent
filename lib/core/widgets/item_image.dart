import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../dependencies.dart';
import '../sync/sync_providers.dart';
import '../../features/auth/application/auth_controller.dart';

final imageBytesProvider = FutureProvider.autoDispose.family<Uint8List, String>(
  (ref, path) async {
    ref.watch(authSessionProvider.select((session) => session.value?.id));
    final media = ref.watch(cloudMediaStoreProvider);
    var token = '';
    if (path.startsWith('storage://')) {
      try {
        return await media.read(path, '');
      } catch (_) {
        /* Cache miss: authenticate below. */
      }
      try {
        token =
            await ref.read(authRepositoryProvider).currentAccessToken() ?? '';
      } catch (_) {
        /* An offline cached image does not need a fresh token. */
      }
    }
    return media.read(path, token);
  },
);

final thumbnailBytesProvider = FutureProvider.autoDispose
    .family<Uint8List, String>((ref, path) async {
      final media = ref.watch(cloudMediaStoreProvider);
      ref.watch(authSessionProvider.select((s) => s.value?.id));
      try {
        return await media.readThumbnail(path, '');
      } catch (_) {}
      final token =
          await ref.read(authRepositoryProvider).currentAccessToken() ?? '';
      return media.readThumbnail(path, token);
    });

class ItemImage extends ConsumerWidget {
  const ItemImage({
    super.key,
    this.path,
    this.size,
    this.width,
    this.height,
    this.radius = 18,
    this.fit = BoxFit.cover,
    this.padding = EdgeInsets.zero,
    this.backgroundColor = const Color(0xFFEAE5DD),
    this.original = false,
  });
  final String? path;
  final double? size;
  final double? width;
  final double? height;
  final double radius;
  final BoxFit fit;
  final EdgeInsets padding;
  final Color backgroundColor;
  final bool original;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final requestedWidth = width ?? size ?? 240;
    final logicalWidth = requestedWidth.isFinite
        ? requestedWidth
        : MediaQuery.sizeOf(context).width;
    final decodeWidth =
        ((logicalWidth * MediaQuery.devicePixelRatioOf(context)).round()).clamp(
          64,
          1024,
        );
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Container(
        color: backgroundColor,
        padding: padding,
        width: width ?? size,
        height: height ?? size,
        child: path == null
            ? _placeholder(Icons.checkroom)
            : ref
                  .watch(
                    !original && path!.startsWith('storage://')
                        ? thumbnailBytesProvider(path!)
                        : imageBytesProvider(path!),
                  )
                  .when(
                    data: (bytes) => Image.memory(
                      bytes,
                      fit: fit,
                      cacheWidth: decodeWidth,
                      errorBuilder: (_, _, _) =>
                          _placeholder(Icons.broken_image_outlined),
                    ),
                    loading: () => _placeholder(Icons.image_outlined),
                    error: (_, _) => _placeholder(Icons.broken_image_outlined),
                  ),
      ),
    );
  }

  Widget _placeholder(IconData icon) => ColoredBox(
    color: backgroundColor,
    child: Icon(icon, color: Colors.brown.shade300, size: 34),
  );
}
