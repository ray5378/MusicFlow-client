import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/features/discover/pages/search_page.dart';
import 'package:musicflow_client/features/library/pages/album_list_page.dart';
import 'package:musicflow_client/features/library/pages/artist_list_page.dart';
import 'package:musicflow_client/features/library/pages/playlist_search_page.dart';
import 'package:musicflow_client/features/library/pages/song_list_page.dart';
import 'package:musicflow_client/features/library/pages/starred_page.dart';
import 'package:musicflow_client/features/library/pages/style_page.dart';
import 'package:musicflow_client/features/haos/pages/haos_page.dart';
import 'package:musicflow_client/features/haos/widgets/haos_brand_icon.dart';
import 'package:musicflow_client/features/haos/widgets/haos_entry_hover_float.dart';
import 'package:musicflow_client/features/settings/pages/offline_cached_songs_page.dart';
import 'package:musicflow_client/features/study/pages/study_home_page.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';
import 'package:musicflow_client/providers/ui/haos_entry_provider.dart';
import 'package:musicflow_client/providers/ui/nav_order_provider.dart';

/// 顶部分类导航条（可左右滑动，长按任意项可拖拽排序）。
///
/// 顺序持久化在本地（按平台各自保存），默认顺序：
/// 探索、喜欢、歌单、学习、歌曲、艺术家、专辑、已缓存。
class CategoryNavBar extends ConsumerWidget {
  const CategoryNavBar({super.key});

  static const double _itemWidth = 64;
  static const double _itemHeight = 64;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loc = AppLocalizations.of(context);
    final showHaos = haosEntryVisible(ref);
    final storedOrder = ref.watch(navOrderProvider).valueOrNull?.category ??
        CategoryNavIds.defaults;
    // HAOS 入口默认不出现：本地开关关闭时从可见列表隐藏（顺序仍按 id 持久化）。
    final order = showHaos
        ? storedOrder
        : storedOrder
            .where((id) => id != CategoryNavIds.haos)
            .toList(growable: false);
    final items = _items(loc);

    return Semantics(
      label: loc.discover_category_nav,
      child: SizedBox(
        height: _itemHeight + context.musicFlowSpacing.xs * 2,
        child: ReorderableListView.builder(
          scrollDirection: Axis.horizontal,
          buildDefaultDragHandles: false,
          // 放开视口裁剪：HAOS 入口悬停浮起的底部立体阴影允许画出条目边界，
          // 不被列表视口硬切（其余条目常态无溢出绘制，不受影响）。
          clipBehavior: Clip.none,
          // 条目很少(≤8)，一次性把屏外项也建出来：保持与旧版 Row 一致的
          // 可见性/语义树（读屏与 finder 都能拿到全部入口）。
          cacheExtent: 1200,
          padding: EdgeInsets.symmetric(
            horizontal: context.musicFlowPageHorizontalPadding - 5,
            vertical: context.musicFlowSpacing.xs,
          ),
          itemCount: order.length,
          onReorder: (oldIndex, newIndex) {
            unawaited(
              ref
                  .read(navOrderProvider.notifier)
                  .reorderCategoryVisible(
                    oldIndex,
                    newIndex,
                    showHaos: showHaos,
                  ),
            );
          },
          itemBuilder: (context, index) {
            final id = order[index];
            final item = items[id];
            if (item == null) {
              // 罕见：持久化数据含未知 id（normalize 已过滤，这里兜底）。
              return SizedBox(key: ValueKey<String>('category-nav-$id'));
            }
            return ReorderableDelayedDragStartListener(
              key: ValueKey<String>('category-nav-$id'),
              index: index,
              child: Padding(
                padding: EdgeInsets.only(right: context.musicFlowSpacing.md),
                child: _CategoryNavItem(
                  label: item.label,
                  icon: item.icon,
                  iconWidget: item.iconWidget,
                  onPressed: () {
                    Navigator.of(context).push<void>(
                      MusicFlowPageRoute<void>(
                        context: context,
                        builder: (context) => item.page,
                      ),
                    );
                  },
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  /// id → (文案, 图标, 页面)。顺序由 [navOrderProvider] 决定。
  static Map<String, ({String label, IconData icon, Widget page, Widget? iconWidget})> _items(
    AppLocalizations loc,
  ) {
    return <String, ({String label, IconData icon, Widget page, Widget? iconWidget})>{
      CategoryNavIds.explore: (
        label: loc.discover_explore,
        icon: AppIcons.search,
        page: const SearchPage(),
        iconWidget: null,
      ),
      CategoryNavIds.favorites: (
        label: loc.discover_category_favorites,
        icon: AppIcons.heart,
        page: const StarredPage(),
        iconWidget: null,
      ),
      CategoryNavIds.playlists: (
        label: loc.discover_category_playlists,
        icon: AppIcons.playlist,
        page: const PlaylistSearchPage(),
        iconWidget: null,
      ),
      CategoryNavIds.study: (
        label: loc.study_title,
        icon: AppIcons.study,
        page: const StudyHomePage(),
        iconWidget: null,
      ),
      CategoryNavIds.songs: (
        label: loc.discover_category_songs,
        icon: AppIcons.music,
        page: const SongListPage(),
        iconWidget: null,
      ),
      CategoryNavIds.artists: (
        label: loc.discover_category_artists,
        icon: AppIcons.profile,
        page: const ArtistListPage(),
        iconWidget: null,
      ),
      CategoryNavIds.albums: (
        label: loc.discover_category_albums,
        icon: AppIcons.album,
        page: const AlbumListPage(),
        iconWidget: null,
      ),
      CategoryNavIds.style: (
        label: loc.style_title,
        icon: AppIcons.equalizer,
        page: const StylePage(),
        iconWidget: null,
      ),
      CategoryNavIds.cached: (
        label: loc.offline_cache_cached_songs_title,
        icon: AppIcons.offline,
        page: const OfflineCachedSongsPage(),
        iconWidget: null,
      ),
      CategoryNavIds.haos: (
        label: loc.widgets_haos,
        icon: AppIcons.router,
        page: const HaosPage(),
        // HAOS 入口使用 Home Assistant 官方品牌 logo（矢量绘制）。
        iconWidget: const HaosBrandIcon(size: 26),
      ),
    };
  }
}

class _CategoryNavItem extends StatelessWidget {
  const _CategoryNavItem({
    required this.label,
    required this.icon,
    required this.onPressed,
    this.iconWidget,
  });

  final String label;
  final IconData icon;
  final VoidCallback onPressed;

  /// 可选的 Widget 图标：非空时替代 [icon]（HAOS 官方品牌 logo）。
  final Widget? iconWidget;

  @override
  Widget build(BuildContext context) {
    final radius = context.musicFlowRadii.surface;
    return Semantics(
      button: true,
      label: label,
      // HAOS 入口悬停对齐歌单卡片：浮起 + 立体阴影 + 扫光 + 底色高亮。
      child: HaosEntryHoverFloat(
        borderRadius: radius,
        sheen: true,
        child: MusicFlowPressable(
          onPressed: onPressed,
          minimumSize: const Size(CategoryNavBar._itemWidth, 64),
          borderRadius: radius,
          child: SizedBox(
            width: CategoryNavBar._itemWidth,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                SizedBox.square(
                  dimension: 26,
                  // Widget 图标（HAOS 品牌logo）与 Icon 同色：经 IconTheme 下发。
                  child: IconTheme(
                    data: IconThemeData(
                      color: context.musicFlowColors.accent,
                      size: 26,
                    ),
                    child: Center(
                      child:
                          iconWidget ??
                          Icon(
                            icon,
                            size: 26,
                            color: context.musicFlowColors.accent,
                          ),
                    ),
                  ),
                ),
                SizedBox(height: context.musicFlowSpacing.xxs),
                Text(
                  label,
                  style: context.musicFlowTypography.metadata,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
