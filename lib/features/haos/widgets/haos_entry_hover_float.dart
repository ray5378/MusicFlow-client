import 'package:flutter/material.dart';

import 'package:musicflow_client/core/design/components/music_flow_hover_float.dart';
import 'package:musicflow_client/widgets/song_list_item.dart';

/// HAOS 入口按钮的悬停规格：鼠标移入时整块上浮 + 底部立体阴影 + 底色高亮，
/// 与歌单卡片/歌曲行共用 [MusicFlowHoverFloat] 的动画体系（同一套缓动与时长）。
///
/// - 行形态（侧边栏/抽屉/设置条目）：[sheen] 保持 false，对齐歌曲行
///   （整行不扫光，只有浮起 + 阴影 + 底色）；
/// - 卡片形态（顶部分类导航的 HAOS 方卡）：[sheen] 置 true，对齐歌单卡片
///   （浮起 + 阴影 + 一次斜向扫光）。
///
/// 悬停底色复用歌曲行的同色系高亮（accent 8% 叠 raised），让 HAOS 入口与
/// 客户端其他可悬停元素在同一套主题色里反馈；选中态已有主题色底，悬停时
/// 不再换底色、只保留浮起与阴影（对齐「正在播放」歌曲行的处理）。
class HaosEntryHoverFloat extends StatelessWidget {
  const HaosEntryHoverFloat({
    super.key,
    required this.child,
    this.borderRadius,
    this.sheen = false,
    this.selected = false,
  });

  final Widget child;
  final BorderRadius? borderRadius;
  final bool sheen;

  /// 条目当前处于选中态：悬停沿用原底色（不叠高亮底色），仅浮起 + 阴影。
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return MusicFlowHoverFloat(
      borderRadius: borderRadius,
      hoverColor: selected ? null : musicFlowSongRowHoverFill(context),
      // 选中态行本身透明（无底色盖住阴影），默认大黑阴影会从行底下透出来把整行
      // 压成一块黑斑（HAOS 侧边栏条目悬停发黑）。对齐歌曲行「正在播放」的处理：
      // 阴影只画圆角外侧，行内保持干净。
      shadowOutsideOnly: selected,
      sheen: sheen,
      builder: (context, hovered) => child,
    );
  }
}
