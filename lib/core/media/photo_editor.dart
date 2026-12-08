import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers.dart';
import '../widgets/item_image.dart';

/// Keep off-screen image providers alive until a batch read completes.
Future<Uint8List> loadPhotoBytes(WidgetRef ref, String path) async {
  final subscription = ref.listenManual(imageBytesProvider(path), (_, _) {});
  try {
    return await ref.read(imageBytesProvider(path).future);
  } finally {
    subscription.close();
  }
}

/// Only a confirmed edit produces a new private file. The caller decides when
/// to attach it to a record, keeping cancellation independent of sync.
Future<String?> editClothingPhoto(
  BuildContext context,
  WidgetRef ref,
  String path,
) async {
  final owner = ref.read(authSessionProvider).value?.id;
  final store = ref.read(imageStoreProvider);
  final bytes = await loadPhotoBytes(ref, path);
  if (!context.mounted || ref.read(authSessionProvider).value?.id != owner) {
    return null;
  }
  final result = await Navigator.push<Uint8List>(
    context,
    MaterialPageRoute(builder: (_) => PhotoEditor(bytes: bytes)),
  );
  if (result == null ||
      !context.mounted ||
      ref.read(authSessionProvider).value?.id != owner) {
    return null;
  }
  final saved = await store.persistBytes(result);
  if (!context.mounted || ref.read(authSessionProvider).value?.id != owner) {
    await store.delete(saved);
    return null;
  }
  return saved;
}

Future<ui.Image> decodePhoto(Uint8List bytes) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  final descriptor = await ui.ImageDescriptor.encoded(buffer);
  final scale = math.min(
    1.0,
    4096 / math.max(descriptor.width, descriptor.height),
  );
  final codec = await descriptor.instantiateCodec(
    targetWidth: (descriptor.width * scale).round(),
    targetHeight: (descriptor.height * scale).round(),
  );
  try {
    return (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
    descriptor.dispose();
    buffer.dispose();
  }
}

Future<Uint8List> transformPhotoBytes(
  Uint8List bytes, {
  int turns = 0,
  bool flipX = false,
  bool flipY = false,
}) async {
  final source = await decodePhoto(bytes);
  try {
    final result = await transformPhoto(
      source,
      turns: turns,
      flipX: flipX,
      flipY: flipY,
    );
    try {
      return (await result.toByteData(
        format: ui.ImageByteFormat.png,
      ))!.buffer.asUint8List();
    } finally {
      result.dispose();
    }
  } finally {
    source.dispose();
  }
}

/// Pixel transforms are baked into PNG output, including transparent pixels.
/// Cropping uses normalized bounds in the transformed image's coordinate space.
Future<ui.Image> transformPhoto(
  ui.Image source, {
  int turns = 0,
  bool flipX = false,
  bool flipY = false,
  Rect crop = const Rect.fromLTWH(0, 0, 1, 1),
}) async {
  final odd = turns.isOdd;
  final width = odd ? source.height : source.width;
  final height = odd ? source.width : source.height;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.translate(width / 2, height / 2);
  canvas.scale(flipX ? -1 : 1, flipY ? -1 : 1);
  canvas.rotate(turns * math.pi / 2);
  canvas.drawImage(
    source,
    Offset(-source.width / 2, -source.height / 2),
    Paint(),
  );
  final picture = recorder.endRecording();
  final transformed = await picture.toImage(width, height);
  picture.dispose();
  final clipped = Rect.fromLTRB(
    (crop.left * width).roundToDouble().clamp(0, width - 1).toDouble(),
    (crop.top * height).roundToDouble().clamp(0, height - 1).toDouble(),
    (crop.right * width).roundToDouble().clamp(1, width).toDouble(),
    (crop.bottom * height).roundToDouble().clamp(1, height).toDouble(),
  );
  final out = ui.PictureRecorder();
  Canvas(out).drawImageRect(
    transformed,
    clipped,
    Rect.fromLTWH(0, 0, clipped.width, clipped.height),
    Paint(),
  );
  final output = out.endRecording();
  final result = await output.toImage(
    clipped.width.toInt(),
    clipped.height.toInt(),
  );
  output.dispose();
  transformed.dispose();
  return result;
}

class PhotoEditor extends StatefulWidget {
  const PhotoEditor({super.key, required this.bytes});
  final Uint8List bytes;
  @override
  State<PhotoEditor> createState() => _PhotoEditorState();
}

class _PhotoEditorState extends State<PhotoEditor> {
  ui.Image? _source;
  ui.Image? _preview;
  int _turns = 0;
  bool _flipX = false, _flipY = false, _busy = true;
  Rect _crop = const Rect.fromLTWH(0, 0, 1, 1);
  Offset? _start;
  double? _ratio;
  String? _error;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final source = await decodePhoto(widget.bytes);
      if (!mounted) {
        source.dispose();
        return;
      }
      _source = source;
      await _refresh();
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = '无法读取这张图片，请重新选择照片';
          _busy = false;
        });
      }
    }
  }

  @override
  void dispose() {
    _source?.dispose();
    _preview?.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    setState(() => _busy = true);
    final next = await transformPhoto(
      _source!,
      turns: _turns,
      flipX: _flipX,
      flipY: _flipY,
    );
    if (!mounted) {
      next.dispose();
      return;
    }
    _preview?.dispose();
    setState(() {
      _preview = next;
      _crop = const Rect.fromLTWH(0, 0, 1, 1);
      _ratio = null;
      _busy = false;
    });
  }

  void _setRatio(double? ratio) {
    final image = _preview!;
    final normalized = ratio == null ? 1.0 : ratio * image.height / image.width;
    final w = math.min(1.0, normalized), h = math.min(1.0, 1 / normalized);
    setState(() {
      _ratio = ratio;
      _crop = Rect.fromLTWH((1 - w) / 2, (1 - h) / 2, w, h);
    });
  }

  Future<void> _done() async {
    setState(() => _busy = true);
    try {
      final output = await transformPhoto(_preview!, crop: _crop);
      final data = await output.toByteData(format: ui.ImageByteFormat.png);
      output.dispose();
      if (mounted && data != null) {
        Navigator.pop(context, data.buffer.asUint8List());
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '图片处理失败，请重试';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFF252522),
    appBar: AppBar(
      backgroundColor: const Color(0xFF252522),
      foregroundColor: Colors.white,
      title: const Text('编辑图片', style: TextStyle(fontSize: 17)),
      actions: [
        TextButton(
          onPressed: _busy || _preview == null ? null : _done,
          child: const Text('完成', style: TextStyle(color: Color(0xFFE5CFAB))),
        ),
      ],
    ),
    body: SafeArea(
      child: Column(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Center(
                child: _preview == null
                    ? (_error == null
                          ? const CircularProgressIndicator()
                          : Text(
                              _error!,
                              style: const TextStyle(color: Colors.white),
                            ))
                    : LayoutBuilder(
                        builder: (context, c) {
                          final image = _preview!;
                          final size = applyBoxFit(
                            BoxFit.contain,
                            Size(
                              image.width.toDouble(),
                              image.height.toDouble(),
                            ),
                            c.biggest,
                          ).destination;
                          return SizedBox(
                            width: size.width,
                            height: size.height,
                            child: GestureDetector(
                              onPanStart: _busy
                                  ? null
                                  : (d) => _start = Offset(
                                      (d.localPosition.dx / size.width).clamp(
                                        0,
                                        1,
                                      ),
                                      (d.localPosition.dy / size.height).clamp(
                                        0,
                                        1,
                                      ),
                                    ),
                              onPanUpdate: _busy
                                  ? null
                                  : (d) {
                                      if (_start == null) return;
                                      var x = (d.localPosition.dx / size.width)
                                          .clamp(0.0, 1.0);
                                      var y = (d.localPosition.dy / size.height)
                                          .clamp(0.0, 1.0);
                                      if (_ratio != null) {
                                        final r =
                                            _ratio! *
                                            image.height /
                                            image.width;
                                        final width = math.min(
                                          (x - _start!.dx).abs(),
                                          (y - _start!.dy).abs() * r,
                                        );
                                        x =
                                            _start!.dx +
                                            (x < _start!.dx ? -width : width);
                                        y =
                                            _start!.dy +
                                            (y < _start!.dy
                                                ? -width / r
                                                : width / r);
                                      }
                                      final rect = Rect.fromPoints(
                                        _start!,
                                        Offset(x, y),
                                      );
                                      if (rect.width * image.width >= 16 &&
                                          rect.height * image.height >= 16) {
                                        setState(() => _crop = rect);
                                      }
                                    },
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  RawImage(image: image, fit: BoxFit.contain),
                                  CustomPaint(painter: _CropOverlay(_crop)),
                                  if (_busy)
                                    const Center(
                                      child: CircularProgressIndicator(
                                        color: Colors.white,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 24),
            child: Text(
              '拖动画出裁剪区域 · 完成后保存为新图片',
              style: TextStyle(color: Color(0xFFBDBBB3), fontSize: 12),
            ),
          ),
          if (_preview != null) ...[
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              child: Row(
                children: [
                  for (final option in <(String, double?)>[
                    ('自由', null),
                    ('原比例', _preview!.width / _preview!.height),
                    ('1:1', 1),
                    ('3:4', .75),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(option.$1),
                        selected: _ratio == option.$2,
                        onSelected: _busy ? null : (_) => _setRatio(option.$2),
                        showCheckmark: false,
                      ),
                    ),
                ],
              ),
            ),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              children: [
                _tool('左转', Icons.rotate_left, () {
                  _turns--;
                  _refresh();
                }),
                _tool('右转', Icons.rotate_right, () {
                  _turns++;
                  _refresh();
                }),
                _tool('水平翻转', Icons.flip, () {
                  _flipX = !_flipX;
                  _refresh();
                }),
                _tool('垂直翻转', Icons.flip_camera_android_outlined, () {
                  _flipY = !_flipY;
                  _refresh();
                }),
                _tool('重置', Icons.restart_alt, () {
                  _turns = 0;
                  _flipX = false;
                  _flipY = false;
                  _refresh();
                }),
              ],
            ),
          ],
          const SizedBox(height: 16),
        ],
      ),
    ),
  );
  Widget _tool(String label, IconData icon, VoidCallback action) =>
      TextButton.icon(
        style: TextButton.styleFrom(foregroundColor: const Color(0xFFE8E3D9)),
        onPressed: _busy ? null : action,
        icon: Icon(icon, size: 20),
        label: Text(label, style: const TextStyle(fontSize: 12)),
      );
}

class _CropOverlay extends CustomPainter {
  const _CropOverlay(this.crop);
  final Rect crop;
  @override
  void paint(Canvas canvas, Size size) {
    final r = Rect.fromLTRB(
      crop.left * size.width,
      crop.top * size.height,
      crop.right * size.width,
      crop.bottom * size.height,
    );
    canvas.drawPath(
      Path.combine(
        PathOperation.difference,
        Path()..addRect(Offset.zero & size),
        Path()..addRect(r),
      ),
      Paint()..color = const Color(0x99000000),
    );
    canvas.drawRect(
      r,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
    for (var i = 1; i < 3; i++) {
      final p = Paint()
        ..color = const Color(0x88FFFFFF)
        ..strokeWidth = .5;
      canvas.drawLine(
        Offset(r.left + r.width * i / 3, r.top),
        Offset(r.left + r.width * i / 3, r.bottom),
        p,
      );
      canvas.drawLine(
        Offset(r.left, r.top + r.height * i / 3),
        Offset(r.right, r.top + r.height * i / 3),
        p,
      );
    }
  }

  @override
  bool shouldRepaint(_CropOverlay oldDelegate) => oldDelegate.crop != crop;
}
