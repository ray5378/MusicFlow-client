import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:musicflow_client/features/haos/logic/camera_media3.dart';

const MethodChannel _channel = MethodChannel('com.musicflow.app/haos_camera');

/// 模拟原生→Dart 事件（原生侧经同一 MethodChannel 推回）。
Future<void> _sendEvent(Map<Object?, Object?> payload) async {
  final message = _channel.codec.encodeMethodCall(MethodCall('event', payload));
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(_channel.name, message, (ByteData? _) {});
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // 每个用例独立注册 mock，避免跨用例串扰；playerId 全局唯一防 _live 冲突。
  final calls = <MethodCall>[];
  Object? Function(MethodCall)? responder;
  var playerIdSeq = 100;

  setUp(() {
    calls.clear();
    responder = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);
      final r = responder?.call(call);
      return r;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  test('create 透传 url/headers/muted 并返回 playerId+textureId', () async {
    responder = (call) =>
        call.method == 'create' ? <Object?, Object?>{'playerId': 7, 'textureId': 42} : null;
    final p = await HaosCameraMedia3Player.create(
      url: 'http://mf/hls/master.m3u8',
      headers: const <String, String>{'Authorization': 'Bearer jwt-x'},
      muted: true,
    );
    expect(p.playerId, 7);
    expect(p.textureId, 42);
    expect(calls.single.method, 'create');
    final args = Map<Object?, Object?>.from(calls.single.arguments as Map);
    expect(args['url'], 'http://mf/hls/master.m3u8');
    expect(
      Map<Object?, Object?>.from(args['headers'] as Map),
      <String, String>{'Authorization': 'Bearer jwt-x'},
    );
    expect(args['muted'], isTrue);
    await p.dispose();
  });

  test('首帧/尺寸/错误事件按 playerId 分发，尺寸换算纵横比数据原样透传', () async {
    responder = (call) =>
        call.method == 'create' ? <Object?, Object?>{'playerId': 11, 'textureId': 43} : null;
    final p = await HaosCameraMedia3Player.create(
      url: 'u1',
      headers: const <String, String>{},
      muted: true,
    );
    var firstFrames = 0;
    var videoSizes = <String>[];
    var errors = <String>[];
    p.onFirstFrame = () => firstFrames += 1;
    p.onVideoSize = (int w, int h) => videoSizes.add('$w:$h');
    p.onError = (int code, String msg) => errors.add('$code:$msg');

    await _sendEvent(<Object?, Object?>{'playerId': 11, 'type': 'firstFrame'});
    await _sendEvent(<Object?, Object?>{
      'playerId': 11,
      'type': 'videoSize',
      'width': 1920,
      'height': 1080,
    });
    await _sendEvent(<Object?, Object?>{
      'playerId': 11,
      'type': 'error',
      'errorCode': 2004,
      'message': 'HevcDecoderNotFound',
    });
    expect(firstFrames, 1);
    expect(videoSizes, <String>['1920:1080']);
    expect(errors, <String>['2004:HevcDecoderNotFound']);
    await p.dispose();
  });

  test('已 dispose 的迟到事件被丢弃（不崩、不串扰）', () async {
    responder = (call) =>
        call.method == 'create' ? <Object?, Object?>{'playerId': 12, 'textureId': 44} : null;
    final p = await HaosCameraMedia3Player.create(
      url: 'u2',
      headers: const <String, String>{},
      muted: true,
    );
    var firstFrames = 0;
    p.onFirstFrame = () => firstFrames += 1;
    await p.dispose();
    await _sendEvent(<Object?, Object?>{'playerId': 12, 'type': 'firstFrame'});
    expect(firstFrames, 0);
  });

  test('dispose 幂等：重复释放只走一次原生通道', () async {
    responder = (call) =>
        call.method == 'create' ? <Object?, Object?>{'playerId': 13, 'textureId': 45} : null;
    final p = await HaosCameraMedia3Player.create(
      url: 'u3',
      headers: const <String, String>{},
      muted: true,
    );
    await p.dispose();
    await p.dispose();
    expect(
      calls.where((MethodCall c) => c.method == 'dispose').length,
      1,
    );
  });

  test('dispose 吞掉 PlatformException（清理失败不阻塞卡片回收）', () async {
    responder = (call) =>
        call.method == 'create' ? <Object?, Object?>{'playerId': 14, 'textureId': 46} : null;
    final p = await HaosCameraMedia3Player.create(
      url: 'u4',
      headers: const <String, String>{},
      muted: true,
    );
    responder = (call) {
      if (call.method == 'dispose') {
        throw PlatformException(code: 'CAMERA_ENGINE_FAILED', message: 'gone');
      }
      return null;
    };
    await p.dispose();
  });

  test('setUrl/setMuted 携带 playerId 与参数', () async {
    responder = (call) =>
        call.method == 'create' ? <Object?, Object?>{'playerId': 15, 'textureId': 47} : null;
    final p = await HaosCameraMedia3Player.create(
      url: 'u5',
      headers: const <String, String>{},
      muted: true,
    );
    await p.setUrl(
      url: 'u5-refreshed',
      headers: const <String, String>{'Authorization': 'Bearer jwt-y'},
      muted: false,
    );
    await p.setMuted(false);
    final setUrlArgs = Map<Object?, Object?>.from(
      calls.where((MethodCall c) => c.method == 'setUrl').single.arguments as Map,
    );
    expect(setUrlArgs['playerId'], 15);
    expect(setUrlArgs['url'], 'u5-refreshed');
    expect(
      Map<Object?, Object?>.from(setUrlArgs['headers'] as Map),
      <String, String>{'Authorization': 'Bearer jwt-y'},
    );
    final setMutedArgs = Map<Object?, Object?>.from(
      calls.where((MethodCall c) => c.method == 'setMuted').single.arguments as Map,
    );
    expect(setMutedArgs['playerId'], 15);
    expect(setMutedArgs['muted'], isFalse);
    await p.dispose();
  });
}
