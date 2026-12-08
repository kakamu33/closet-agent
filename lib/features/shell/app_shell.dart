import '../../core/media/image_tasks_banner.dart';
import '../../core/sync/background_maintenance.dart';
import '../../core/widgets/app_notice.dart';
import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/providers.dart';
import '../wardrobe/recognition/recognition_controller.dart';
import '../wardrobe/recognition/recognition_coordinator.dart';
import '../wardrobe/batch/batch_import_screen.dart';
import '../wardrobe/presentation/item_form_screen.dart';
import 'package:flutter/material.dart';

import '../outfits/presentation/outfits_screen.dart';
import '../settings/presentation/settings_screen.dart';
import '../wardrobe/presentation/wardrobe_screen.dart';

final shellTabIndex = ValueNotifier<int>(0);

class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  var _index = 0;
  final _visited = <int>{0};
  Timer? _bootstrap;
  var _backgroundReady = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _bootstrap = Timer(const Duration(milliseconds: 400), () {
        if (mounted) setState(() => _backgroundReady = true);
      });
    });
  }

  @override
  void dispose() {
    _bootstrap?.cancel();
    super.dispose();
  }

  final _pages = const [WardrobeScreen(), OutfitsScreen(), SettingsScreen()];

  @override
  Widget build(BuildContext context) {
    if (_backgroundReady && ref.watch(authSessionProvider).value != null) {
      ref.watch(recognitionCoordinatorProvider);
      ref.watch(backgroundMaintenanceProvider);
      ref.listen(recognitionProvider, (previous, next) {
        if (completedRecognitionScopes(next.value ?? {}).isEmpty) return;
        final db = ref.read(databaseProvider);
        unawaited(
          () async {
            final notices = await ref
                .read(recognitionProvider.notifier)
                .takeCompletionNotices();
            if (!mounted || !identical(db, ref.read(databaseProvider))) return;
            for (final notice in notices) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted || !identical(db, ref.read(databaseProvider))) {
                  return;
                }
                final failed = notice['failed'] as int;
                final batch = notice['scope'] == 'batch';
                ScaffoldMessenger.of(context)
                  ..removeCurrentSnackBar()
                  ..showSnackBar(
                    AppNotice(
                      message: failed > 0
                          ? '识别已结束，${notice['success']} 件已补充，$failed 件失败可重试'
                          : batch
                          ? '本批衣物识别完成，草稿已保留'
                          : '识别完成，草稿已保留',
                      action: SnackBarAction(
                        label: '查看',
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => batch
                                ? const BatchImportScreen()
                                : const ItemFormScreen(),
                          ),
                        ),
                      ),
                    ),
                  );
              });
            }
          }().catchError((Object _) {}),
        );
      });
    }
    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: [
          for (var i = 0; i < _pages.length; i++)
            _visited.contains(i) ? _pages[i] : const SizedBox.shrink(),
        ],
      ),
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const ImageTasksBanner(),
          NavigationBar(
            selectedIndex: _index,
            onDestinationSelected: (value) => setState(() {
              _visited.add(value);
              _index = value;
              shellTabIndex.value = value;
            }),
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.checkroom_outlined),
                selectedIcon: Icon(Icons.checkroom_outlined),
                label: '衣橱',
              ),
              NavigationDestination(
                icon: Icon(Icons.auto_awesome_mosaic_outlined),
                selectedIcon: Icon(Icons.auto_awesome_mosaic_outlined),
                label: '搭配',
              ),
              NavigationDestination(
                icon: Icon(Icons.person_outline),
                selectedIcon: Icon(Icons.person_outline),
                label: '个人',
              ),
            ],
          ),
        ],
      ),
    );
  }
}
