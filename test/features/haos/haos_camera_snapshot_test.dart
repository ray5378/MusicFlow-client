import 'package:flutter_test/flutter_test.dart';

import 'package:musicflow_client/features/haos/api/haos_api.dart';
import 'package:musicflow_client/features/haos/widgets/haos_camera.dart';

void main() {
  test('快照轮询间隔对齐 HA 前端 hui-image.ts UPDATE_INTERVAL = 10000', () {
    expect(haosCameraSnapshotIntervalMs, 10000);
  });

  test('冷流未就绪或起流失败时轮询，实时流首帧到达即停', () {
    const base = <String, bool>{
      'videoReady': false,
      'visible': true,
      'connected': true,
      'editing': false,
      'preview': false,
    };
    expect(haosCameraSnapshotPollNeeded(
      videoReady: base['videoReady']!,
      visible: base['visible']!,
      connected: base['connected']!,
      editing: base['editing']!,
      preview: base['preview']!,
    ), isTrue);
    expect(haosCameraSnapshotPollNeeded(
      videoReady: true,
      visible: true,
      connected: true,
      editing: false,
      preview: false,
    ), isFalse);
  });

  test('不可见、HA 断连、编辑态、预览态均不轮询快照', () {
    bool poll({bool visible = true, bool connected = true, bool editing = false, bool preview = false}) =>
        haosCameraSnapshotPollNeeded(
          videoReady: false,
          visible: visible,
          connected: connected,
          editing: editing,
          preview: preview,
        );
    expect(poll(visible: false), isFalse);
    expect(poll(connected: false), isFalse);
    expect(poll(editing: true), isFalse);
    expect(poll(preview: true), isFalse);
  });

  test('cameraSnapshotPath 使用同源快照代理并支持 bust 绕过图片缓存', () {
    expect(
      HaosApi.cameraSnapshotPath('camera.men_kou_substream'),
      '/rest/api/v1/haos/camera/camera.men_kou_substream/snapshot',
    );
    expect(
      HaosApi.cameraSnapshotPath('camera.men_kou_substream', bust: 3),
      '/rest/api/v1/haos/camera/camera.men_kou_substream/snapshot?t=3',
    );
    expect(HaosApi.cameraSnapshotPath('camera.a b'), contains('a%20b'));
  });
}
