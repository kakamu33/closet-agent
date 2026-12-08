import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers.dart';
import '../../../core/widgets/item_image.dart';
import '../../../core/widgets/zoomable_photo.dart';
import '../domain/outfit.dart';

enum _Placement { upper, lower, dress, shoes, outerwear, accessory }

typedef _Garment = ({String? id, String name, String? path});

/// The same composition is used in the conversation, details and thumbnails.
class OutfitCanvas extends ConsumerWidget {
  const OutfitCanvas({
    super.key,
    required this.entries,
    this.radius = 8,
    this.showLabels = false,
    this.onReplace,
  });

  final List<OutfitEntry> entries;
  final double radius;
  final bool showLabels;
  final ValueChanged<String>? onReplace;

  static _Placement _placement(String name, String categories) {
    final text = '$name $categories'.toLowerCase();
    if (RegExp(r'鞋|靴|sneaker|boot|loafer').hasMatch(text)) {
      return _Placement.shoes;
    }
    if (RegExp(r'连衣裙|吊带裙|连体|dress').hasMatch(text)) {
      return _Placement.dress;
    }
    if (RegExp(r'包|帽|首饰|围巾|腰带|配饰|袜|项链|耳环').hasMatch(text)) {
      return _Placement.accessory;
    }
    if (RegExp(r'下装|半身裙|半裙|短裙|长裙|裤|skirt|pants|jeans').hasMatch(text)) {
      return _Placement.lower;
    }
    if (RegExp(r'外套|外搭|开衫|夹克|风衣|羽绒服|冲锋衣|外衣|jacket|coat').hasMatch(text)) {
      return _Placement.outerwear;
    }
    return _Placement.upper;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = {
      for (final item in ref.watch(wardrobeItemsProvider).value ?? [])
        item.id: item,
    };
    final tags = {
      for (final tag in ref.watch(wardrobeTagsProvider).value ?? [])
        tag.id: tag.name,
    };
    final groups = <_Placement, List<_Garment>>{};
    for (final entry in entries) {
      final item = items[entry.itemId];
      final path = item?.imagePath ?? entry.imagePath;
      if (!showLabels && (path == null || path.trim().isEmpty)) continue;
      final name = item?.name ?? entry.name;
      final categories =
          item?.tagIds.map((id) => tags[id] ?? '').join(' ') ?? '';
      (groups[_placement(name, categories)] ??= []).add((
        id: item?.id,
        name: name.trim().isEmpty ? '单品待同步或已移除' : name,
        path: path,
      ));
    }
    if (groups.isEmpty) {
      return ItemImage(
        radius: radius,
        backgroundColor: const Color(0xFFF0EEEA),
      );
    }

    List<_Garment> group(_Placement placement) => groups[placement] ?? [];
    final dresses = group(_Placement.dress);
    final uppers = group(_Placement.upper);
    final lowers = group(_Placement.lower);
    final shoes = group(_Placement.shoes);
    final accessories = group(_Placement.accessory);
    final outerwear = group(_Placement.outerwear);
    // An outer layer is the main top when there is no other top or dress.
    final outerwearIsTop =
        dresses.isEmpty && uppers.isEmpty && lowers.isNotEmpty;
    final mainTops = outerwearIsTop ? outerwear : uppers;
    final companions = [
      if (dresses.isNotEmpty) ...uppers,
      if (!outerwearIsTop) ...outerwear,
    ];
    final hasCore =
        dresses.isNotEmpty || uppers.isNotEmpty || lowers.isNotEmpty;
    final useRail =
        hasCore && (companions.isNotEmpty || accessories.isNotEmpty);

    Widget row(
      List<_Garment> garments, {
      bool labelAbove = false,
      bool compactLabel = false,
      double widthFactor = 1,
    }) => FractionallySizedBox(
      widthFactor: widthFactor,
      heightFactor: 1,
      child: Row(
        children: [
          for (final garment in garments)
            Expanded(
              child: _GarmentTile(
                garment: garment,
                showLabel: showLabels,
                labelAbove: labelAbove,
                compactLabel: compactLabel,
                onTap: garment.id != null && onReplace != null
                    ? () => onReplace!(garment.id!)
                    : null,
              ),
            ),
        ],
      ),
    );

    final body = Column(
      children: [
        if (dresses.isNotEmpty)
          Expanded(
            flex: 8,
            child: FractionallySizedBox(
              heightFactor: companions.isNotEmpty && lowers.isEmpty
                  ? (shoes.isEmpty ? .74 : .88)
                  : .96,
              child: row(dresses, widthFactor: useRail ? .88 : .80),
            ),
          ),
        if (dresses.isEmpty && mainTops.isNotEmpty)
          Expanded(
            flex: 5,
            child: row(mainTops, widthFactor: useRail ? .90 : .72),
          ),
        if (lowers.isNotEmpty)
          Expanded(
            flex: 6,
            child: row(lowers, widthFactor: useRail ? .86 : .66),
          ),
        if (!hasCore && outerwear.isNotEmpty)
          Expanded(flex: 5, child: row(outerwear, labelAbove: true)),
        if (shoes.isNotEmpty)
          Expanded(flex: hasCore ? 3 : 5, child: row(shoes, widthFactor: .66)),
        if (!useRail && accessories.isNotEmpty)
          Expanded(flex: 3, child: row(accessories, widthFactor: .67)),
      ],
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: ColoredBox(
        color: Colors.white,
        child: Padding(
          padding: EdgeInsets.all(showLabels ? 9 : 4),
          child: Row(
            children: [
              if (useRail)
                Expanded(
                  flex: companions.isEmpty ? 3 : 10,
                  child: Column(
                    children: [
                      if (companions.isNotEmpty)
                        Expanded(
                          flex: dresses.isNotEmpty ? 7 : 6,
                          child: row(companions, labelAbove: true),
                        )
                      else
                        const Spacer(flex: 5),
                      if (accessories.isNotEmpty)
                        Expanded(
                          flex: 3,
                          child: row(
                            accessories,
                            labelAbove: true,
                            compactLabel: true,
                          ),
                        ),
                      Spacer(flex: companions.isEmpty ? 3 : 2),
                    ],
                  ),
                ),
              Expanded(flex: 11, child: body),
              if (useRail && companions.isEmpty) const Spacer(flex: 2),
            ],
          ),
        ),
      ),
    );
  }
}

class _GarmentTile extends ConsumerWidget {
  const _GarmentTile({
    required this.garment,
    required this.showLabel,
    required this.labelAbove,
    required this.compactLabel,
    this.onTap,
  });

  final _Garment garment;
  final bool showLabel;
  final bool labelAbove;
  final bool compactLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = garment.path;
    final photo = path == null || path.trim().isEmpty
        ? null
        : ref.watch(_canvasPhotoProvider(path)).value;
    final image = photo == null
        ? ItemImage(
            path: path,
            fit: BoxFit.contain,
            backgroundColor: Colors.white,
          )
        : AspectRatio(
            aspectRatio: photo.bounds.width / photo.bounds.height,
            child: CustomPaint(painter: _CanvasPhotoPainter(photo)),
          );
    final shortName = compactLabel
        ? RegExp(r'腰带|围巾|项链|耳环|手链|帽|包|袜').firstMatch(garment.name)?.group(0)
        : null;
    final label = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            shortName ?? garment.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Color(0xFF776B61), fontSize: 11),
          ),
        ),
        if (onTap != null) ...[
          const SizedBox(width: 3),
          const Icon(Icons.swap_horiz, size: 13, color: Color(0xFF9A897B)),
        ],
      ],
    );
    const line = SizedBox(
      height: 8,
      width: 1,
      child: ColoredBox(color: Color(0xFFDCD3CA)),
    );
    final content = Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showLabel && labelAbove) ...[label, line],
          Flexible(child: image),
          if (showLabel && !labelAbove) ...[line, label],
        ],
      ),
    );

    return Padding(
      padding: EdgeInsets.all(showLabel ? 3 : 1),
      child: !showLabel
          ? content
          : Tooltip(
              message: onTap == null ? garment.name : '换一件 · ${garment.name}',
              child: onTap == null
                  ? content
                  : Semantics(
                      button: true,
                      child: InkWell(onTap: onTap, child: content),
                    ),
            ),
    );
  }
}

typedef _CanvasPhoto = ({ui.Image image, Rect bounds});

final _canvasPhotoProvider = FutureProvider.autoDispose
    .family<_CanvasPhoto, String>((ref, path) async {
      var disposed = false;
      ui.Image? ownedImage;
      ref.onDispose(() {
        disposed = true;
        ownedImage?.dispose();
      });
      final bytes = await ref.watch(
        path.startsWith('storage://')
            ? thumbnailBytesProvider(path).future
            : imageBytesProvider(path).future,
      );
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      late final ui.Image image;
      try {
        final descriptor = await ui.ImageDescriptor.encoded(buffer);
        try {
          final codec = await descriptor.instantiateCodec(
            targetWidth: descriptor.width >= descriptor.height
                ? math.min(360, descriptor.width)
                : null,
            targetHeight: descriptor.height > descriptor.width
                ? math.min(360, descriptor.height)
                : null,
          );
          try {
            image = (await codec.getNextFrame()).image;
          } finally {
            codec.dispose();
          }
        } finally {
          descriptor.dispose();
        }
      } finally {
        buffer.dispose();
      }

      try {
        final pixels = await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        );
        if (disposed) throw StateError('Canvas photo no longer visible');
        final full = Rect.fromLTWH(
          0,
          0,
          image.width.toDouble(),
          image.height.toDouble(),
        );
        final bounds = pixels == null
            ? full
            : _foregroundBounds(
                pixels.buffer.asUint8List(),
                image.width,
                image.height,
                full,
              );
        ownedImage = image;
        return (image: image, bounds: bounds);
      } catch (_) {
        image.dispose();
        rethrow;
      }
    });

Rect _foregroundBounds(List<int> pixels, int width, int height, Rect full) {
  bool isWhite(int i) =>
      pixels[i] >= 248 && pixels[i + 1] >= 248 && pixels[i + 2] >= 248;
  bool clear(int i) => pixels[i + 3] < 20 || isWhite(i);

  var clearEdge = 0;
  var edgeSamples = 0;
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      if (x != 0 && y != 0 && x != width - 1 && y != height - 1) continue;
      edgeSamples++;
      if (clear((y * width + x) * 4)) clearEdge++;
    }
  }
  final whiteBackground = clearEdge >= edgeSamples * .90;
  var left = width;
  var right = -1;
  var top = height;
  var bottom = -1;
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final i = (y * width + x) * 4;
      if (pixels[i + 3] < 20 || (whiteBackground && isWhite(i))) continue;
      left = math.min(left, x);
      right = math.max(right, x);
      top = math.min(top, y);
      bottom = math.max(bottom, y);
    }
  }
  if (right - left < width * .08 || bottom - top < height * .08) return full;
  final margin = math.max(2.0, math.min(width, height) * .025);
  return Rect.fromLTRB(
    left.toDouble(),
    top.toDouble(),
    (right + 1).toDouble(),
    (bottom + 1).toDouble(),
  ).inflate(margin).intersect(full);
}

class _CanvasPhotoPainter extends CustomPainter {
  const _CanvasPhotoPainter(this.photo);
  final _CanvasPhoto photo;

  @override
  void paint(Canvas canvas, Size size) {
    final fitted = applyBoxFit(BoxFit.contain, photo.bounds.size, size);
    canvas.drawImageRect(
      photo.image,
      photo.bounds,
      Alignment.center.inscribe(fitted.destination, Offset.zero & size),
      Paint()..filterQuality = FilterQuality.medium,
    );
  }

  @override
  bool shouldRepaint(_CanvasPhotoPainter oldDelegate) =>
      oldDelegate.photo != photo;
}

Widget outfitCanvasPreview(List<OutfitEntry> entries) => Center(
  child: AspectRatio(aspectRatio: 1, child: OutfitCanvas(entries: entries)),
);

class ZoomableOutfitCanvas extends StatelessWidget {
  const ZoomableOutfitCanvas({
    super.key,
    required this.entries,
    required this.height,
    this.radius = 14,
  });

  final List<OutfitEntry> entries;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context) => ZoomablePhoto(
    label: '搭配画布',
    preview: outfitCanvasPreview(entries),
    child: SizedBox(
      height: height,
      child: OutfitCanvas(entries: entries, radius: radius),
    ),
  );
}
