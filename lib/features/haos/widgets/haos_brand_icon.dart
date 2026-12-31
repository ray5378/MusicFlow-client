import 'package:flutter/material.dart';

import 'haos_icon.dart';

/// Home Assistant 官方品牌 logo 图标。
///
/// 使用项目内置 MDI 7.4 字体中的 `mdi:home-assistant` 字形渲染——该字形即
/// Home Assistant 官方品牌标记（屋形 + 电路节点）。走 [HaosIcon]（运行时
/// FontLoader + Text 字形）而不是 IconData：HAOS 各入口（宽屏侧栏条目、
/// 抽屉、首页分类栏、设置行）的图标槽位无法承载运行时字体的动态 IconData
/// （release 构建 icon tree-shaking 不允许），而 Widget 槽位可以；且不依赖
/// flutter_svg / 自绘路径，安卓 / Windows / Web 表现一致。
///
/// 默认填充 Home Assistant 品牌蓝 `#41BDF5`；调用方可用 [color] 覆盖
/// （例如跟随侧栏选中态前景色）。字体未加载完成时 [HaosIcon] 以同尺寸
/// 占位，避免布局抖动。
class HaosBrandIcon extends StatelessWidget {
  const HaosBrandIcon({super.key, this.size = 24, this.color});

  /// Home Assistant 品牌蓝。
  static const Color brandBlue = Color(0xFF41BDF5);

  /// 官方品牌 logo 对应的 MDI 图标名。
  static const String brandIconRef = 'mdi:home-assistant';

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return HaosIcon(brandIconRef, size: size, color: color ?? brandBlue);
  }
}
