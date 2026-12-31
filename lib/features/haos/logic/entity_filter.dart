// HAOS 实体选择器过滤逻辑（纯函数，镜像 Web 端 entityFilter.ts）。
import '../models/haos_models.dart';

const String unassignedArea = '__unassigned__';

class HaosEntityFilterOptions {
  const HaosEntityFilterOptions({
    this.query = '',
    this.domain = '',
    this.area = '',
    this.showHiddenDisabled = false,
  });

  final String query;
  final String domain;
  final String area;
  final bool showHiddenDisabled;
}

bool isEntitySelectable(HaEntity entity, bool showHiddenDisabled) {
  if (showHiddenDisabled) return true;
  return !entity.hidden && !entity.disabled;
}

List<HaEntity> filterEntities(
  List<HaEntity> entities,
  List<HaArea> areas,
  HaosEntityFilterOptions options,
) {
  final q = options.query.trim().toLowerCase();
  final areaNameById = <String, String>{
    for (final a in areas) a.areaId: a.name,
  };
  return entities.where((e) {
    if (!isEntitySelectable(e, options.showHiddenDisabled)) return false;
    if (options.domain.isNotEmpty && e.domain != options.domain) return false;
    if (options.area.isNotEmpty) {
      if (options.area == unassignedArea) {
        if ((e.areaId ?? '').isNotEmpty) return false;
      } else if (e.areaId != options.area) {
        return false;
      }
    }
    if (q.isEmpty) return true;
    final areaName =
        (e.areaName ??
                ((e.areaId ?? '').isNotEmpty
                    ? areaNameById[e.areaId] ?? ''
                    : ''))
            .toLowerCase();
    return e.name.toLowerCase().contains(q) ||
        e.entityId.toLowerCase().contains(q) ||
        areaName.contains(q);
  }).toList();
}

/// 当前可选实体中实际存在的域（按字母排序）。
List<String> listAvailableDomains(
  List<HaEntity> entities,
  bool showHiddenDisabled,
) {
  final set = <String>{};
  for (final e in entities) {
    if (isEntitySelectable(e, showHiddenDisabled)) set.add(e.domain);
  }
  final list = set.toList()..sort();
  return list;
}

/// 只保留在实体集合中出现的区域（按名称排序）。
List<HaArea> listAvailableAreas(List<HaEntity> entities, List<HaArea> areas) {
  final used = <String>{};
  for (final e in entities) {
    if ((e.areaId ?? '').isNotEmpty) used.add(e.areaId!);
  }
  final list = areas.where((a) => used.contains(a.areaId)).toList()
    ..sort((a, b) => a.name.compareTo(b.name));
  return list;
}
