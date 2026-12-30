import 'package:flutter/material.dart';

import '../logic/mdi_registry.dart';

/// HAOS 图标：渲染 `mdi:<name>`（MDI 7.4 字体，运行时加载）。
///
/// 未加载完成或图标名不存在时用同名尺寸占位，避免布局抖动。
class HaosIcon extends StatefulWidget {
  const HaosIcon(this.name, {super.key, this.size = 24, this.color});

  final String name;
  final double size;
  final Color? color;

  @override
  State<HaosIcon> createState() => _HaosIconState();
}

class _HaosIconState extends State<HaosIcon> {
  @override
  void initState() {
    super.initState();
    MdiRegistry.ensureLoaded();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: MdiRegistry.version,
      builder: (context, _, _) {
        final glyph = MdiRegistry.glyphFor(widget.name);
        if (glyph == null) {
          return SizedBox(width: widget.size, height: widget.size);
        }
        return SizedBox(
          width: widget.size,
          height: widget.size,
          child: Text(
            glyph,
            textAlign: TextAlign.center,
            textDirection: TextDirection.ltr,
            maxLines: 1,
            overflow: TextOverflow.clip,
            style: TextStyle(
              fontFamily: MdiRegistry.fontFamily,
              fontSize: widget.size,
              height: 1,
              leadingDistribution: TextLeadingDistribution.even,
              color: widget.color ?? Theme.of(context).colorScheme.onSurface,
              decoration: TextDecoration.none,
              fontWeight: FontWeight.normal,
              fontStyle: FontStyle.normal,
            ),
          ),
        );
      },
    );
  }
}
