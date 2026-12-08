import 'package:flutter/material.dart';

import '../../../core/widgets/item_image.dart';
import '../domain/outfit.dart';
import 'outfit_canvas.dart';

class OutfitThumbnail extends StatelessWidget {
  const OutfitThumbnail({
    super.key,
    required this.outfit,
    required this.width,
    required this.height,
  });

  final Outfit outfit;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    height: height,
    child: outfit.photos.isNotEmpty
        ? ItemImage(
            path: outfit.photos.first,
            radius: 8,
            backgroundColor: Colors.white,
          )
        : OutfitCanvas(entries: outfit.entries),
  );
}
