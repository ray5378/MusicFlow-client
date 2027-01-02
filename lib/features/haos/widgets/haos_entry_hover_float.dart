import 'package:flutter/material.dart';

import 'package:musicflow_client/core/design/components/music_flow_hover_float.dart';
import 'package:musicflow_client/widgets/song_list_item.dart';

/// 入口条目的统一悬停容器：同一列里的所有同级条目共用这一套规格。
///
/// - 行形态（侧边栏 / 抽屉 / 设置条目，[sheen] 为 false）：
///   悬停时整块上浮 5px + 歌单卡片同款立体阴影（底部柔和扩散）。
///   底色**不在这里铺**——交给行内 `MusicFlowPressable` 的 InkWell 8% 主题色
///   悬停叠色，这样和列里所有其它条目**完全同色同动画**，不会因为外层再叠
///   一层 8% 而把粉色压暗。阴影只画在圆角外侧，不会透到半透明底色下面。
/// - 卡片形态（顶部分类导航的 HAOS 方卡，[sheen] 为 true）：
///   保持歌单卡片规格：上浮 5px + 立体阴影 + 扫光 + 歌曲行同款高亮底色；
///   选中态沿用原底，不换底色（对齐「正在播放」歌曲行的处理）。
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

  /// 卡片形态下条目当前处于选中态：悬停沿用原底色（不叠高亮底色），仅浮起 + 阴影。
  /// 行形态统一由内部 Pressable 的 InkWell 叠色，不受此参数影响。
  final bool selected;

  @override
  Widget build(BuildContext context) {
    if (sheen) {
      return MusicFlowHoverFloat(
        borderRadius: borderRadius,
        hoverColor: selected ? null : musicFlowSongRowHoverFill(context),
        // 选中态行本身透明（无底色盖住阴影），默认大黑阴影会从行底下透出来把整行
        // 压成一块黑斑（HAOS 侧边栏条目悬停发黑）。对齐歌曲行「正在播放」的处理：
        // 阴影只画圆角外侧，行内保持干净。
        shadowOutsideOnly: selected,
        sheen: true,
        builder: (context, hovered) => child,
      );
    }

    // 行形态：上浮 5px + 歌单卡片同款立体阴影；底色由行内 Pressable 的 InkWell
    // 8% 统一绘制（和列里所有其它条目一致），外层不铺第二层底色。
    // 阴影只画圆角外侧：既有完整的底部托举感，又不会透进 8% 半透明底色压暗。
    return MusicFlowHoverFloat(
      borderRadius: borderRadius,
      hoverColor: null,
      shadowOutsideOnly: true,
      sheen: false,
      builder: (context, hovered) => child,
    );
  }
}
