import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_test/flutter_test.dart';
import 'package:musicflow_client/core/services/update_checker.dart';

void main() {
  UpdateCheckResult build(List<ReleaseAsset> assets) => UpdateCheckResult(
        hasUpdate: false,
        currentVersion: '1.0.0',
        latestVersion: '1.0.0',
        assets: assets,
      );

  ReleaseAsset a(String name) => ReleaseAsset(name: name, downloadUrl: 'u', size: 1);

  test('linux/mac fallback picks .zip', () {
    final result = build([a('app-linux.zip'), a('app.dmg')]);
    final picked = pickPlatformUpdateAsset(result, platform: TargetPlatform.linux);
    expect(picked?.name, 'app-linux.zip');
  });

  test('macOS with no zip falls back to first asset (line 46)', () {
    final result = build([a('app.apk'), a('app.exe')]);
    final picked = pickPlatformUpdateAsset(result, platform: TargetPlatform.macOS);
    expect(picked?.name, 'app.apk');
  });

  test('compareVersions 忽略 -提交号 / +构建元数据后缀', () {
    expect(UpdateChecker.compareVersions('5.17.38-28b6c62', '5.17.38'), 0);
    expect(UpdateChecker.compareVersions('5.17.38', '5.17.38-28b6c62'), 0);
    expect(UpdateChecker.compareVersions('5.17.38-28b6c62', '5.17.39'), lessThan(0));
    expect(UpdateChecker.compareVersions('5.17.39-abc1234', '5.17.38-28b6c62'), greaterThan(0));
    expect(UpdateChecker.compareVersions('5.17.38+123', '5.17.38'), 0);
  });

  group('提交版本（main 自动构建）视为最新版本', () {
    test('pickLatestRelease 包含 pre-release，按发布时间取最新', () {
      final latest = UpdateChecker.pickLatestRelease(<dynamic>[
        <String, dynamic>{
          'tag_name': 'v5.17.38',
          'published_at': '2026-12-19T06:54:13Z',
        },
        <String, dynamic>{
          'tag_name': 'v5.17.38-28b6c62',
          'prerelease': true,
          'published_at': '2026-12-19T07:13:00Z',
        },
        <String, dynamic>{
          'tag_name': 'v5.17.37',
          'published_at': '2026-12-19T01:00:00Z',
        },
      ]);
      expect(latest?['tag_name'], 'v5.17.38-28b6c62');
    });

    test('pickLatestRelease 数字号优先，同号提交版本按发布时间取新', () {
      // 数字号更大者胜出，即使发布时间更早。
      final byNumber = UpdateChecker.pickLatestRelease(<dynamic>[
        <String, dynamic>{
          'tag_name': 'v5.17.39',
          'published_at': '2026-12-19T06:00:00Z',
        },
        <String, dynamic>{
          'tag_name': 'v5.17.38-fffffff',
          'published_at': '2026-12-19T08:00:00Z',
        },
      ]);
      expect(byNumber?['tag_name'], 'v5.17.39');

      // 同数字号：带提交号后缀的预发布晚于同号正式版，与发布时间无关。
      final suffixWins = UpdateChecker.pickLatestRelease(<dynamic>[
        <String, dynamic>{
          'tag_name': 'v5.17.38-28b6c62',
          'published_at': '2026-12-18T00:00:00Z',
        },
        <String, dynamic>{
          'tag_name': 'v5.17.38',
          'published_at': '2026-12-19T00:00:00Z',
        },
      ]);
      expect(suffixWins?['tag_name'], 'v5.17.38-28b6c62');

      // 同号两个提交版本：发布时间更晚的是最新 main 提交。
      final newerCommit = UpdateChecker.pickLatestRelease(<dynamic>[
        <String, dynamic>{
          'tag_name': 'v5.17.38-28b6c62',
          'published_at': '2026-12-19T07:13:00Z',
        },
        <String, dynamic>{
          'tag_name': 'v5.17.38-a1b2c3d',
          'published_at': '2026-12-19T08:20:00Z',
        },
      ]);
      expect(newerCommit?['tag_name'], 'v5.17.38-a1b2c3d');
    });

    test('pickLatestRelease 忽略草稿与缺 tag 条目', () {
      final latest = UpdateChecker.pickLatestRelease(<dynamic>[
        <String, dynamic>{
          'tag_name': 'v9.9.9',
          'draft': true,
          'published_at': '2026-12-20T00:00:00Z',
        },
        <String, dynamic>{
          'published_at': '2026-12-20T00:00:00Z',
        },
        <String, dynamic>{
          'tag_name': 'v5.17.38-28b6c62',
          'published_at': '2026-12-19T07:13:00Z',
        },
      ]);
      expect(latest?['tag_name'], 'v5.17.38-28b6c62');
      expect(UpdateChecker.pickLatestRelease(<dynamic>[]), isNull);
    });

    test('正式版 → 提交版本可升级；同号正式版不提示降级', () {
      expect(
        UpdateChecker.isNewerVersion(
          currentVersion: '5.17.38',
          latestVersion: '5.17.38-28b6c62',
        ),
        isTrue,
      );
      expect(
        UpdateChecker.isNewerVersion(
          currentVersion: '5.17.37',
          latestVersion: '5.17.38-28b6c62',
        ),
        isTrue,
        reason: '数字号不同按数字号比较',
      );
      expect(
        UpdateChecker.isNewerVersion(
          currentVersion: '5.17.38-28b6c62',
          latestVersion: '5.17.38',
        ),
        isFalse,
      );
      expect(
        UpdateChecker.isNewerVersion(
          currentVersion: '5.17.38-28b6c62',
          latestVersion: '5.17.38-28b6c62',
        ),
        isFalse,
      );
      expect(
        UpdateChecker.isNewerVersion(
          currentVersion: '5.17.38-28b6c62',
          latestVersion: '5.17.38-a1b2c3d',
        ),
        isTrue,
        reason: '旧提交版本可升级到更新的提交版本',
      );
      expect(
        UpdateChecker.isNewerVersion(
          currentVersion: '5.17.38-28b6c62',
          latestVersion: '5.17.39',
        ),
        isTrue,
      );
    });
  });
}
