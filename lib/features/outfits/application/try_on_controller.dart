import 'dart:convert';
import 'dart:typed_data';

import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/cloudbase/cloudbase_client.dart';
import '../../../core/providers.dart';
import '../../wardrobe/recognition/recognition_image.dart';

typedef TryOnModel = ({
  String id,
  String name,
  String url,
  String? localPath,
  bool supportsCustomAvatar,
  bool supportsAvatarEditing,
  int maxReferenceImages,
  String? renderVersion,
  bool supportsPrompt,
  bool supportsAdjustment,
});
typedef TryOnResult = ({String title, String path, String fingerprint});

final tryOnModelsProvider = FutureProvider.autoDispose<List<TryOnModel>>((
  ref,
) async {
  ref.watch(authSessionProvider.select((value) => value.value?.id));
  final token = await ref.read(authRepositoryProvider).currentAccessToken();
  if (token == null) throw StateError('请登录后试穿');
  final client = CloudBaseClient();
  try {
    final response = await _request(client, token, {'action': 'models'});
    return [
      for (final row in response['models'] as List)
        (
          id: row['id'] as String,
          name: row['name'] as String,
          url: row['url'] as String,
          localPath: null,
          supportsCustomAvatar: response['supportsCustomAvatar'] == true,
          supportsAvatarEditing: response['supportsAvatarEditing'] == true,
          maxReferenceImages: response['maxReferenceImages'] as int? ?? 2,
          renderVersion: response['renderVersion'] as String?,
          supportsPrompt: response['supportsPrompt'] == true,
          supportsAdjustment: response['supportsAdjustment'] == true,
        ),
    ];
  } finally {
    client.close();
  }
});

Future<Map<String, dynamic>> _request(
  CloudBaseClient client,
  String token,
  Map<String, Object?> data,
) => client.requestObject(
  'POST',
  '/v1/functions/wardrobeTryOn',
  accessToken: token,
  body: {...data, 'accessToken': token},
);

typedef PersonalAvatar = ({String name, String path});

final personalAvatarsProvider = FutureProvider<List<PersonalAvatar>>((
  ref,
) async {
  final saved = await ref
      .watch(databaseProvider)
      .readSyncState('try_on_avatars');
  return [
    for (final row in saved?['avatars'] as List? ?? const [])
      (name: row['name'] as String, path: row['path'] as String),
  ];
});

final tryOnProvider = AsyncNotifierProvider<TryOnController, List<TryOnResult>>(
  TryOnController.new,
);
final tryOnBusyProvider = Provider<bool>(
  (ref) => ref.watch(tryOnProvider).isLoading,
);

class TryOnController extends AsyncNotifier<List<TryOnResult>> {
  bool _running = false;

  @override
  Future<List<TryOnResult>> build() async {
    ref.watch(authSessionProvider.select((value) => value.value?.id));
    final saved = await ref
        .watch(databaseProvider)
        .readSyncState('try_on_history');
    return [
      for (final row in saved?['results'] as List? ?? const [])
        (
          title: row['title'] as String,
          path: row['path'] as String,
          fingerprint: row['fingerprint'] as String,
        ),
    ];
  }

  Future<Uint8List> createAvatar(String description) =>
      _generateAvatar({'action': 'createAvatar', 'description': description});

  Future<Uint8List> editAvatar({
    required Uint8List photo,
    required List<Uint8List> references,
    required String backgroundMode,
    required String background,
    required String clothing,
    required String description,
  }) => _generateAvatar(
    {
      'action': 'editAvatar',
      'backgroundMode': backgroundMode,
      'background': background,
      'clothing': clothing,
      'description': description,
    },
    photos: [photo, ...references],
  );

  Future<Uint8List> _generateAvatar(
    Map<String, Object?> request, {
    List<Uint8List> photos = const [],
  }) async {
    final owner = ref.read(authSessionProvider).value?.id;
    final media = ref.read(cloudMediaStoreProvider);
    final auth = ref.read(authRepositoryProvider);
    final token = await auth.currentAccessToken();
    bool active() =>
        ref.mounted && owner == ref.read(authSessionProvider).value?.id;
    if (token == null || owner == null || !active()) {
      throw StateError('请登录后生成模特');
    }
    final client = CloudBaseClient(
      requestTimeout: const Duration(seconds: 125),
    );
    try {
      final uploaded = <String>[];
      for (final photo in photos) {
        final prepared = await recognitionImage(photo);
        if (!active()) throw StateError('账号已切换');
        uploaded.add(
          await media.upload(
            'try-on.png',
            owner,
            token,
            preparedBytes: prepared,
          ),
        );
      }
      if (!active()) throw StateError('账号已切换');
      final response = await _request(client, token, {
        ...request,
        if (uploaded.isNotEmpty) 'avatarImage': uploaded.first,
        if (uploaded.length > 1) 'referenceImages': uploaded.sublist(1),
      });
      final output = await client.downloadBytes(
        Uri.parse(response['imageUrl'] as String),
      );
      if (!active()) throw StateError('账号已切换');
      return recognitionImage(output);
    } finally {
      client.close();
    }
  }

  Future<PersonalAvatar> saveAvatar(String name, Uint8List bytes) async {
    final db = ref.read(databaseProvider);
    final store = ref.read(imageStoreProvider);
    final image = await recognitionImage(bytes);
    final path = await store.persistBytes(image);
    try {
      await db.runLocal(() async {
        final saved = await db.readSyncState('try_on_avatars');
        await db.writeSyncState('try_on_avatars', {
          'avatars': [
            ...saved?['avatars'] as List? ?? const [],
            {'name': name, 'path': path},
          ],
        });
      });
    } catch (_) {
      await store.delete(path);
      rethrow;
    }
    if (ref.mounted && identical(db, ref.read(databaseProvider))) {
      ref.invalidate(personalAvatarsProvider);
    }
    return (name: name, path: path);
  }

  Future<void> deleteAvatar(PersonalAvatar avatar) async {
    final db = ref.read(databaseProvider);
    final store = ref.read(imageStoreProvider);
    await db.runLocal(() async {
      final saved = await db.readSyncState('try_on_avatars');
      await db.writeSyncState('try_on_avatars', {
        'avatars': [
          for (final row in saved?['avatars'] as List? ?? const [])
            if (row['path'] != avatar.path) row,
        ],
      });
    });
    if (ref.mounted && identical(db, ref.read(databaseProvider))) {
      ref.invalidate(personalAvatarsProvider);
    }
    try {
      await store.delete(avatar.path);
    } catch (_) {}
  }

  Future<void> deleteResult(TryOnResult result) async {
    if (_running) throw StateError('请等当前试穿操作完成');
    _running = true;
    final db = ref.read(databaseProvider);
    final store = ref.read(imageStoreProvider);
    final owner = ref.read(authSessionProvider).value?.id;
    bool active() =>
        ref.mounted &&
        identical(db, ref.read(databaseProvider)) &&
        owner == ref.read(authSessionProvider).value?.id;
    try {
      final history = await future;
      if (!active()) throw StateError('账号已切换，请重新打开试衣间');
      final index = history.indexOf(result);
      if (index < 0) return;
      final next = [...history]..removeAt(index);
      await db.runLocal(
        () => db.writeSyncState('try_on_history', _encodeHistory(next)),
      );
      if (active()) state = AsyncData(next);
      if (!next.any((row) => row.path == result.path)) {
        try {
          await store.delete(result.path);
        } catch (_) {
          // The history has already been committed.
        }
      }
    } finally {
      _running = false;
    }
  }

  Map<String, Object?> _encodeHistory(List<TryOnResult> history) => {
    'results': [
      for (final row in history)
        {'title': row.title, 'path': row.path, 'fingerprint': row.fingerprint},
    ],
  };

  static String fingerprint(
    List<String> paths,
    TryOnModel model, {
    String prompt = '',
    String? previousPath,
  }) {
    final text = model.supportsPrompt ? prompt.trim() : '';
    return Uri(
      queryParameters: {
        'model': model.id,
        'version': model.localPath ?? model.url,
        'renderer': ?model.renderVersion,
        if (text.isNotEmpty)
          'prompt': sha256.convert(utf8.encode(text)).toString(),
        if (previousPath != null)
          'previous': sha256.convert(utf8.encode(previousPath)).toString(),
        'image': paths,
      },
    ).query;
  }

  Future<TryOnResult?> generate({
    required String title,
    required TryOnModel model,
    required List<String> paths,
    required bool regenerate,
    String prompt = '',
    String? previousPath,
  }) async {
    if (_running) return null;
    if (paths.isEmpty || paths.length > 6) {
      throw StateError('请选择 1 至 6 件有照片的衣物');
    }
    _running = true;
    final db = ref.read(databaseProvider);
    final owner = ref.read(authSessionProvider).value?.id;
    final auth = ref.read(authRepositoryProvider);
    final media = ref.read(cloudMediaStoreProvider);
    final store = ref.read(imageStoreProvider);
    final client = CloudBaseClient(
      requestTimeout: const Duration(seconds: 125),
    );
    bool active() =>
        ref.mounted &&
        identical(db, ref.read(databaseProvider)) &&
        owner == ref.read(authSessionProvider).value?.id;
    try {
      final history = await future;
      if (owner == null || !active()) throw StateError('请登录后试穿');
      final instructions = model.supportsPrompt ? prompt.trim() : '';
      if (previousPath != null &&
          (!model.supportsAdjustment || instructions.isEmpty)) {
        throw StateError('请填写调整要求');
      }
      final key = fingerprint(
        paths,
        model,
        prompt: instructions,
        previousPath: previousPath,
      );
      final previous = history
          .where((row) => row.fingerprint == key)
          .firstOrNull;
      if (!regenerate && previous != null) return previous;
      final token = await auth.currentAccessToken();
      if (token == null || !active()) {
        throw StateError('请登录后试穿');
      }
      state = const AsyncLoading();
      try {
        final prepared = <List<int>>[];
        for (final path in paths) {
          prepared.add(await recognitionImage(await media.read(path, token)));
        }
        final references = <String>[];
        if (paths.length <= model.maxReferenceImages) {
          for (final photo in prepared) {
            references.add(
              await media.upload(
                'try-on.png',
                owner,
                token,
                preparedBytes: Uint8List.fromList(photo),
              ),
            );
          }
        } else {
          references.add(
            await media.upload(
              'try-on.png',
              owner,
              token,
              preparedBytes: await _contactSheet(prepared),
            ),
          );
        }
        if (!active()) throw StateError('账号已切换');
        final previousImage = previousPath == null
            ? null
            : await media.upload(
                'try-on.png',
                owner,
                token,
                preparedBytes: await recognitionImage(
                  await media.read(previousPath, token),
                ),
              );
        if (!active()) throw StateError('账号已切换');
        final avatarPath = model.localPath;
        final avatarImage = avatarPath == null
            ? null
            : await media.upload(
                'try-on.png',
                owner,
                token,
                preparedBytes: await media.read(avatarPath, token),
              );
        if (!active()) throw StateError('账号已切换');
        final response = await _request(client, token, {
          'action': 'generate',
          if (avatarImage == null) 'modelId': model.id,
          'avatarImage': ?avatarImage,
          'images': references,
          'garmentCount': paths.length,
          if (instructions.isNotEmpty) 'prompt': instructions,
          'previousImage': ?previousImage,
        });
        final output = await client.downloadBytes(
          Uri.parse(response['imageUrl'] as String),
        );
        await recognitionImage(output);
        if (!active()) throw StateError('账号已切换');
        final path = await store.persistBytes(output);
        final result = (title: title, path: path, fingerprint: key);
        final next = [result, ...history].take(30).toList();
        try {
          await db.runLocal(
            () => db.writeSyncState('try_on_history', _encodeHistory(next)),
          );
        } catch (_) {
          await store.delete(path);
          rethrow;
        }
        if (active()) state = AsyncData(next);
        for (final old in history.skip(29)) {
          if (!next.any((row) => row.path == old.path)) {
            try {
              await store.delete(old.path);
            } catch (_) {}
          }
        }
        return active() ? result : null;
      } catch (_) {
        if (active()) state = AsyncData(history);
        rethrow;
      }
    } finally {
      client.close();
      _running = false;
    }
  }
}

Future<Uint8List> _contactSheet(List<List<int>> photos) async {
  const cell = 440.0;
  final columns = photos.length > 4 ? 3 : 2;
  final rows = (photos.length / columns).ceil();
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  final size = ui.Size(columns * cell, rows * cell);
  canvas.drawRect(
    ui.Offset.zero & size,
    ui.Paint()..color = const ui.Color(0xFFFFFFFF),
  );
  final decoded = <ui.Image>[];
  try {
    for (var index = 0; index < photos.length; index++) {
      final codec = await ui.instantiateImageCodec(
        Uint8List.fromList(photos[index]),
      );
      try {
        final photo = (await codec.getNextFrame()).image;
        decoded.add(photo);
        const margin = 16.0;
        final scale =
            (cell - margin * 2) /
            (photo.width > photo.height ? photo.width : photo.height);
        final width = photo.width * scale;
        final height = photo.height * scale;
        canvas.drawImageRect(
          photo,
          ui.Rect.fromLTWH(
            0,
            0,
            photo.width.toDouble(),
            photo.height.toDouble(),
          ),
          ui.Rect.fromLTWH(
            (index % columns) * cell + (cell - width) / 2,
            (index ~/ columns) * cell + (cell - height) / 2,
            width,
            height,
          ),
          ui.Paint()..filterQuality = ui.FilterQuality.medium,
        );
      } finally {
        codec.dispose();
      }
    }
    final picture = recorder.endRecording();
    try {
      final result = await picture.toImage(
        size.width.round(),
        size.height.round(),
      );
      try {
        return (await result.toByteData(
          format: ui.ImageByteFormat.png,
        ))!.buffer.asUint8List();
      } finally {
        result.dispose();
      }
    } finally {
      picture.dispose();
    }
  } finally {
    if (recorder.isRecording) recorder.endRecording().dispose();
    for (final photo in decoded) {
      photo.dispose();
    }
  }
}
