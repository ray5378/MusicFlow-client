import 'package:flutter/material.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/features/library/pages/style_page.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';

/// 探索页「风格」入口:挂在搜索入口下方(不新增分类导航项),
/// 点击进入「风格」页(流派 + 关键词,对齐 Web `/genres`)。
class HomeStyleEntry extends StatelessWidget {
  const HomeStyleEntry({super.key});

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final colors = context.musicFlowColors;
    final spacing = context.musicFlowSpacing;
    // 与搜索条同一套约束(Align topCenter + maxWidth 1400):宽窗口下入口左缘
    // 与下方分区标题栏对齐,不被约束盒拉到窗口最左。
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1400),
        child: SizedBox(
          width: double.infinity,
          child: Padding(
            key: const ValueKey<String>('home-style-entry'),
            padding: EdgeInsets.fromLTRB(
              context.musicFlowPageHorizontalPadding - 5,
              0,
              context.musicFlowPageHorizontalPadding - 5,
              spacing.xs,
            ),
            child: Align(
              alignment: Alignment.centerLeft,
              child: MusicFlowPressable(
                semanticLabel: loc.style_title,
                onPressed: () {
                  Navigator.of(context).push<void>(
                    MusicFlowPageRoute<void>(
                      context: context,
                      builder: (context) => const StylePage(),
                    ),
                  );
                },
                borderRadius: context.musicFlowRadii.pill,
                child: Container(
                  height: 40,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius: context.musicFlowRadii.pill,
                    border: Border.all(
                      color: colors.controlBoundary,
                      width: 0.5,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(AppIcons.equalizer, size: 18, color: colors.accent),
                      SizedBox(width: spacing.xs),
                      Text(
                        loc.style_title,
                        style: context.musicFlowTypography.label.copyWith(
                          color: colors.ink,
                        ),
                      ),
                      SizedBox(width: spacing.xxs),
                      Icon(
                        AppIcons.chevronRight,
                        size: 16,
                        color: colors.muted,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
