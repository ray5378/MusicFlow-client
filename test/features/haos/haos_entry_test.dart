import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:musicflow_client/data/sources/local_storage.dart';
import 'package:musicflow_client/providers/ui/haos_entry_provider.dart';
import 'package:musicflow_client/providers/ui/nav_order_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('LocalStorage haos entry flag defaults off and round-trips', () async {
    expect(await LocalStorage.getHaosEntryEnabled(), isFalse);
    await LocalStorage.setHaosEntryEnabled(true);
    expect(await LocalStorage.getHaosEntryEnabled(), isTrue);
    await LocalStorage.setHaosEntryEnabled(false);
    expect(await LocalStorage.getHaosEntryEnabled(), isFalse);
  });

  test(
    'HaosEntryNotifier reads persisted value and persists toggles',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'haos_entry_enabled': true,
      });
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final loaded = await container.read(haosEntryEnabledProvider.future);
      expect(loaded, isTrue);
      await container.read(haosEntryEnabledProvider.notifier).setEnabled(false);
      expect(container.read(haosEntryEnabledProvider).valueOrNull, isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('haos_entry_enabled'), isFalse);
    },
  );

  test(
    'reorderCategoryVisible keeps hidden HAOS slot and reorders visible',
    () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await container.read(navOrderProvider.future);
      final notifier = container.read(navOrderProvider.notifier);

      // HAOS 关闭：可见列表为 9 项，把 explore(0) 移到 Reorderable newIndex=3
      // （语义为插到原索引 3 之前，即落位到可见索引 2）。
      await notifier.reorderCategoryVisible(0, 3, showHaos: false);
      final after = container.read(navOrderProvider).valueOrNull!.category;
      expect(after, <String>[
        CategoryNavIds.favorites,
        CategoryNavIds.playlists,
        CategoryNavIds.explore,
        CategoryNavIds.study,
        CategoryNavIds.songs,
        CategoryNavIds.artists,
        CategoryNavIds.albums,
        CategoryNavIds.style,
        CategoryNavIds.cached,
        CategoryNavIds.haos,
      ]);

      // HAOS 打开：按完整列表拖拽，haos 仍在末尾。
      await notifier.reorderCategoryVisible(0, 2, showHaos: true);
      final moved = container.read(navOrderProvider).valueOrNull!.category;
      expect(moved.first, CategoryNavIds.playlists);
      expect(moved.indexOf(CategoryNavIds.haos), 9);
    },
  );

  test('reorderSidebarVisible keeps hidden HAOS slot', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await container.read(navOrderProvider.future);
    final notifier = container.read(navOrderProvider.notifier);
    await notifier.reorderSidebarVisible(0, 2, showHaos: false);
    final after = container.read(navOrderProvider).valueOrNull!.sidebar;
    expect(after, <String>[
      SidebarNavIds.music,
      SidebarNavIds.playlists,
      SidebarNavIds.artists,
      SidebarNavIds.albums,
      SidebarNavIds.style,
      SidebarNavIds.liked,
      SidebarNavIds.study,
      SidebarNavIds.cached,
      SidebarNavIds.haos,
    ]);
  });
}
