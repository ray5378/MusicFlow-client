// WebRTC 升级判定与 MJPEG 兜底解码的单元测试（本地 HttpServer 实测流解析）。
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:musicflow_client/features/haos/logic/camera_webrtc.dart';
import 'package:musicflow_client/features/haos/logic/mjpeg_decoder.dart';

/// 构造最小合法 JPEG 字节（SOI + SOF0 段 + EOI），可解析出宽高。
Uint8List fakeJpeg({int width = 640, int height = 480}) {
  final b = <int>[];
  b.addAll(<int>[0xFF, 0xD8]); // SOI
  b.addAll(<int>[0xFF, 0xC0, 0x00, 0x11, 0x08]); // SOF0, len=17, precision=8
  b.addAll(<int>[height >> 8, height & 0xFF, width >> 8, width & 0xFF]);
  b.addAll(<int>[0x03]); // 组件数
  b.addAll(<int>[0x01, 0x22, 0x00, 0x02, 0x11, 0x01, 0x03, 0x11, 0x01]);
  b.addAll(<int>[0xFF, 0xD9]); // EOI
  return Uint8List.fromList(b);
}

void main() {
  group('MjpegFrameSplitter', () {
    test('单块单帧', () {
      final frame = fakeJpeg();
      final frames = MjpegFrameSplitter().push(frame);
      expect(frames.length, 1);
      expect(frames[0], frame);
    });

    test('跨块切分（帧被任意切块边界打断）', () {
      final frame = fakeJpeg();
      final frames = <Uint8List>[];
      final splitter = MjpegFrameSplitter();
      for (int i = 0; i < frame.length; i += 3) {
        final end = (i + 3) > frame.length ? frame.length : i + 3;
        frames.addAll(splitter.push(Uint8List.sublistView(frame, i, end)));
      }
      expect(frames.length, 1);
      expect(frames[0], frame);
    });

    test('multipart 包装（boundary/头/padding 全部忽略）', () {
      final f1 = fakeJpeg(width: 320, height: 240);
      final f2 = fakeJpeg(width: 1280, height: 720);
      final body = <int>[
        ...'--mjpegboundary\r\nContent-Type: image/jpeg\r\n\r\n'.codeUnits,
        ...f1,
        ...'\r\n--mjpegboundary\r\nContent-Type: image/jpeg\r\n\r\n'.codeUnits,
        ...f2,
        ...'\r\n--mjpegboundary--\r\n'.codeUnits,
      ];
      final frames = MjpegFrameSplitter().push(Uint8List.fromList(body));
      expect(frames.length, 2);
      expect(frames[0], f1);
      expect(frames[1], f2);
    });

    test('帧未完整时不出帧，补齐后出帧', () {
      final frame = fakeJpeg();
      final splitter = MjpegFrameSplitter();
      expect(
        splitter.push(Uint8List.sublistView(frame, 0, frame.length - 2)),
        isEmpty,
      );
      final rest = splitter.push(Uint8List.fromList(<int>[0xFF, 0xD9]));
      expect(rest.length, 1);
      expect(rest[0], frame);
    });

    test('垃圾流（无 JPEG）不产生帧且不无限膨胀缓冲', () {
      final splitter = MjpegFrameSplitter();
      final garbage = Uint8List.fromList(List<int>.filled(64 * 1024, 0x41));
      for (int i = 0; i < 512; i++) {
        expect(splitter.push(garbage), isEmpty);
      }
      // 垃圾之后出现合法帧仍能起帧。
      final frames = splitter.push(fakeJpeg());
      expect(frames.length, 1);
    });
  });

  group('mjpegAspect', () {
    test('从 SOF0 解析宽高比', () {
      final a = mjpegAspect(fakeJpeg(width: 640, height: 480));
      expect(a, closeTo(640 / 480, 0.0001));
    });

    test('16:9', () {
      final a = mjpegAspect(fakeJpeg(width: 1280, height: 720));
      expect(a, closeTo(16 / 9, 0.0001));
    });

    test('非 JPEG 输入返回 null', () {
      expect(mjpegAspect(Uint8List.fromList(<int>[1, 2, 3, 4])), isNull);
    });
  });

  group('MjpegClient（本地 HttpServer 实测）', () {
    late HttpServer server;
    late Uint8List frame1;
    late Uint8List frame2;

    setUp(() async {
      frame1 = fakeJpeg(width: 320, height: 240);
      frame2 = fakeJpeg(width: 640, height: 480);
    });

    tearDown(() async {
      await server.close(force: true);
    });

    Future<Uri> startServer(
      Future<void> Function(HttpRequest req, HttpResponse res) handler,
    ) async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      unawaited(() async {
        try {
          await for (final req in server) {
            final res = req.response;
            await handler(req, res);
          }
        } catch (_) {}
      }());
      return Uri.parse('http://127.0.0.1:${server.port}/mjpeg');
    }

    test('正常 multipart 流出两帧', () async {
      final boundary = 'mfboundary';
      final url = await startServer((req, res) async {
        res.statusCode = 200;
        res.headers.set(
          HttpHeaders.contentTypeHeader,
          'multipart/x-mixed-replace; boundary=$boundary',
        );
        res.add('--$boundary\r\nContent-Type: image/jpeg\r\n\r\n'.codeUnits);
        res.add(frame1);
        await res.flush();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        res.add(
          '\r\n--$boundary\r\nContent-Type: image/jpeg\r\n\r\n'.codeUnits,
        );
        res.add(frame2);
        await res.flush();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await res.close();
      });
      final client = MjpegClient();
      final got = await client
          .connect(url.toString(), const <String, String>{})
          .take(2)
          .toList();
      expect(got.length, 2);
      expect(got[0], frame1);
      expect(got[1], frame2);
      client.close();
    });

    test('带鉴权头的 GET 请求头原样送达', () async {
      String? auth;
      final url = await startServer((req, res) async {
        auth = req.headers.value('authorization');
        res.statusCode = 200;
        res.headers.set(
          HttpHeaders.contentTypeHeader,
          'multipart/x-mixed-replace; boundary=b',
        );
        res.add('--b\r\n\r\n'.codeUnits);
        res.add(frame1);
        await res.close();
      });
      final client = MjpegClient();
      await client.connect(url.toString(), const <String, String>{
        'Authorization': 'Bearer test-token',
      }).first;
      client.close();
      expect(auth, 'Bearer test-token');
    });

    test('HTTP 422 报 MjpegException（HA 无流口径）', () async {
      final url = await startServer((req, res) async {
        res.statusCode = 422;
        res.write('no stream');
        await res.close();
      });
      final client = MjpegClient();
      await expectLater(
        client.connect(url.toString(), const <String, String>{}).first,
        throwsA(isA<MjpegException>()),
      );
      client.close();
    });

    test('首帧超时报错（服务端挂住不出帧）', () async {
      final url = await startServer((req, res) async {
        res.statusCode = 200;
        res.headers.set(
          HttpHeaders.contentTypeHeader,
          'multipart/x-mixed-replace; boundary=b',
        );
        await res.flush();
        // 不再发数据，挂住连接。
        await Future<void>.delayed(const Duration(seconds: 5));
        await res.close();
      });
      final client = MjpegClient();
      await expectLater(
        client
            .connect(
              url.toString(),
              const <String, String>{},
              firstFrameTimeout: const Duration(milliseconds: 300),
            )
            .first,
        throwsA(isA<MjpegException>()),
      );
      client.close();
    });
  });

  group('WebRTC 升级判定', () {
    test('首帧等待上限对齐 Web 端 12s', () {
      expect(haosCameraWebRtcFirstFrameTimeoutMs, 12000);
    });

    test('haosCameraSupportsWebRtc 门控', () {
      expect(haosCameraSupportsWebRtc(<String>['hls']), isFalse);
      expect(haosCameraSupportsWebRtc(<String>['hls', 'web_rtc']), isTrue);
      expect(haosCameraSupportsWebRtc(<String>['web_rtc']), isTrue);
      expect(haosCameraSupportsWebRtc(null), isFalse);
      expect(haosCameraSupportsWebRtc(<String>[]), isFalse);
    });
  });
}
