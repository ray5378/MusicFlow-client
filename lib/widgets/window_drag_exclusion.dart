import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Windows 顶部拖拽条（[WindowsWindowChrome]）的命中测试放行注册表。
///
/// 背景：无标题栏模式下，窗口最顶上 40px 是一条盖在所有页面/弹窗之上的
/// 透明拖拽层（见 `windows_title_bar.dart`）。它会把落在该区域内的页面
/// 按钮（如 HAOS 顶栏返回键、侧边栏菜单键）的悬停/点击全部吃掉，鼠标
/// 从上方/左右移入按钮时显示「移动」光标且点不动。
///
/// 解决办法：所有可点击控件（[MusicFlowPressable]）挂载时把自身
/// RenderBox 注册到这里；拖拽层命中测试时若指针落在任一已注册区域内，
/// 直接放弃命中（返回 false），把事件让给下面真正的页面控件。
class WindowDragExclusionRegistry {
  WindowDragExclusionRegistry._();

  static final Set<RenderBox> _boxes = <RenderBox>{};

  static void register(RenderBox box) => _boxes.add(box);

  static void unregister(RenderBox box) => _boxes.remove(box);

  /// 全局坐标 [globalPosition] 是否落在任一已注册的交互区域内。
  static bool contains(Offset globalPosition) {
    if (_boxes.isEmpty) return false;
    for (final box in _boxes.toList(growable: false)) {
      if (!box.attached || !box.hasSize) continue;
      final origin = box.localToGlobal(Offset.zero);
      if (globalPosition.dx >= origin.dx &&
          globalPosition.dx < origin.dx + box.size.width &&
          globalPosition.dy >= origin.dy &&
          globalPosition.dy < origin.dy + box.size.height) {
        return true;
      }
    }
    return false;
  }
}

/// 把一个交互控件登记为「窗口顶部拖拽区放行区域」。
///
/// 通常无需手动包裹：`MusicFlowPressable` 已内置；仅当某个顶栏控件不是
/// 用 `MusicFlowPressable` 实现时才需要自行包一层。
class WindowDragExclude extends SingleChildRenderObjectWidget {
  const WindowDragExclude({super.key, required Widget super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderWindowDragExclude();
}

class _RenderWindowDragExclude extends RenderProxyBox {
  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    WindowDragExclusionRegistry.register(this);
  }

  @override
  void detach() {
    WindowDragExclusionRegistry.unregister(this);
    super.detach();
  }
}
