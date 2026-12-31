import 'package:drift/drift.dart';

import 'package:musicflow_client/data/sources/database/connection/connection.dart';
import 'package:musicflow_client/data/sources/database/tables/music_libraries_table.dart';
import 'package:musicflow_client/data/sources/database/tables/server_addresses_table.dart';
import 'package:musicflow_client/data/sources/database/tables/lyrics_provider_configs_table.dart';
import 'package:musicflow_client/data/sources/database/tables/cover_provider_configs_table.dart';
import 'package:musicflow_client/data/sources/database/tables/recommend_cache_table.dart';

part 'app_database.g.dart';

@DriftDatabase(
  tables: [
    MusicLibraries,
    ServerAddresses,
    LyricsProviderConfigs,
    CoverProviderConfigs,
    RecommendCaches,
  ],
)
class AppDatabase extends _$AppDatabase {
  /// [executor] 仅测试注入用：传入时直接以它打开连接（内存库/临时文件库），
  /// 绕过默认的 `openConnection()`。
  ///
  /// 为什么必须注入而不能依赖测试里 mock path_provider：Windows 上
  /// path_provider 走 FFI 实现（不走 MethodChannel），纯 Dart 测试的
  /// `setMockMethodCallHandler` 拦不到 —— mock 失效会让测试静默读写
  /// **用户真实的 Documents/db.sqlite**（用例间数据互串 + 跨进程残留）。
  /// 所有测试一律显式传 [NativeDatabase.memory] / 临时文件 executor。
  AppDatabase({QueryExecutor? executor}) : super(executor ?? openConnection());

  @override
  int get schemaVersion => 7;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await _insertDefaultProviderConfigs();
    },
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        await m.createTable(lyricsProviderConfigs);
        await m.createTable(coverProviderConfigs);
        await _insertDefaultProviderConfigs();
      }
      if (from < 5) {
        // 下载功能已整体移除：清理历史遗留的 download_tasks 表及其列。
        await customStatement('DROP TABLE IF EXISTS download_tasks');
      }
      if (from < 6) {
        // v6：新增推荐类首页数据缓存表（home cards / recommend /
        // local-recommend 的 KV-JSON 缓存）。
        await m.createTable(recommendCaches);
      }
      if (from < 7) {
        // v7：彻底移除 API Key 认证。
        // 1) 旧库 auth_type='apiKey'（或历史小写 'apikey'）归一为 'token'，
        //    避免 MusicLibraryAuthType.values.byName 抛错；此类库仅剩密码为空，
        //    用户需在编辑页重填密码后重新连接。
        // 2) 重建 music_libraries 表以移除 api_key 列（凭据早前已迁至系统钥匙串，
        //    该列写入路径恒为 NULL）。
        // 兼容极老的裸库(仅 user_version、表尚未建立)：表不存在时跳过数据归一化，
        // 后续迁移步骤仍会建表；此时无历史 apiKey 数据需要清理。
        final hasLibrariesTable = await customSelect(
          "SELECT 1 FROM sqlite_master WHERE type='table' AND name='music_libraries' LIMIT 1",
        ).get();
        if (hasLibrariesTable.isNotEmpty) {
          await customStatement(
            "UPDATE music_libraries SET auth_type = 'token' "
            "WHERE lower(auth_type) = 'apikey'",
          );
          await m.alterTable(TableMigration(musicLibraries));
        }
      }
    },
  );

  Future<void> _insertDefaultProviderConfigs() async {
    final lyricsDefaults = [
      LyricsProviderConfigsCompanion.insert(
        id: 'lyrics_subsonic',
        sourceId: 'subsonic',
        priority: 0,
      ),
      LyricsProviderConfigsCompanion.insert(
        id: 'lyrics_lrclib',
        sourceId: 'lrclib',
        priority: 1,
      ),
      LyricsProviderConfigsCompanion.insert(
        id: 'lyrics_netease',
        sourceId: 'netease',
        priority: 2,
      ),
    ];

    for (final config in lyricsDefaults) {
      await into(lyricsProviderConfigs).insertOnConflictUpdate(config);
    }

    final coverDefaults = [
      CoverProviderConfigsCompanion.insert(
        id: 'cover_subsonic',
        sourceId: 'subsonic',
        priority: 0,
      ),
      CoverProviderConfigsCompanion.insert(
        id: 'cover_musicbrainz',
        sourceId: 'musicbrainz',
        priority: 1,
      ),
      CoverProviderConfigsCompanion.insert(
        id: 'cover_fanart',
        sourceId: 'fanart',
        priority: 2,
      ),
    ];

    for (final config in coverDefaults) {
      await into(coverProviderConfigs).insertOnConflictUpdate(config);
    }
  }
}
