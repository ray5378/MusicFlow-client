// MJPEG（multipart/x-mixed-replace）流解码：摄像头 HLS 起流失败时的画面兜底。
//
// 口径对齐：HA 官方文档（home-assistant.io/components/camera）「MJPEG 用于
// 摄像头无视频流或其他连接失败时」与 HA 前端 computeMJPEGStreamUrl 兜底；
// MF 侧走 /rest/api/v1/haos/camera/<id>/mjpeg 代理（透传 HA
// /api/camera_proxy_stream，见 backend cameraProxy.proxyMjpeg）。
//
// 帧切分不解析 multipart boundary 字符串，而是直接扫描 JPEG SOI(FF D8 FF)/
// EOI(FF D9) 标记：对任意分隔符、padding、缺 Content-Length 的服务端实现容错
// （ONVIF 摄像头的 multipart 实现差异很大）。EOI 理论上可能出现在熵编码数据
// 内，实际概率极低（业界通行做法均接受此近似）。

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

/// 单帧上限：4K MJPEG 帧约 1-2MB，缓冲超限说明流已损坏，防内存膨胀。
const int mjpegMaxBufferBytes = 24 * 1024 * 1024;

const List<int> _jpegSoi = <int>[0xFF, 0xD8, 0xFF];
const List<int> _jpegEoi = <int>[0xFF, 0xD9];

/// 在 [buf] 的 [start] 起找 [pattern] 首次出现位置，找不到返回 -1。
int _indexOf(List<int> buf, List<int> pattern, int start) {
  if (buf.length < pattern.length) return -1;
  final last = buf.length - pattern.length;
  for (int i = start < 0 ? 0 : start; i <= last; i++) {
    int j = 0;
    while (j < pattern.length && buf[i + j] == pattern[j]) {
      j++;
    }
    if (j == pattern.length) return i;
  }
  return -1;
}

/// 增量帧切分器：喂入任意切块，吐出完整 JPEG 帧（SOI..EOI 含两端）。
/// 标记可能跨块，每次扫描从上次位置前 3 字节回扫。
class MjpegFrameSplitter {
  final List<int> _buffer = <int>[];

  /// 喂入一块数据，返回切出的完整帧（可能有 0~N 帧）。
  List<Uint8List> push(List<int> chunk) {
    if (chunk.isEmpty) return const <Uint8List>[];
    _buffer.addAll(chunk);
    final frames = <Uint8List>[];
    while (frames.length < 8) {
      final frame = _extractNext();
      if (frame == null) break;
      frames.add(frame);
    }
    // 缓冲失控（流里根本没有成帧 JPEG）：整体丢弃防止内存膨胀，
    // 后续若出现合法 SOI 会重新起帧。
    if (_buffer.length > mjpegMaxBufferBytes) {
      _buffer.clear();
    }
    return frames;
  }

  Uint8List? _extractNext() {
    // 先扫 EOI 之前的 SOI：优先从「上一个 EOI 之后」找帧起点。简化实现：
    // 直接从缓冲头部找 SOI（缓冲头部到上一个 EOI 已被丢弃）。
    final soi = _indexOf(_buffer, _jpegSoi, 0);
    if (soi < 0) {
      // 无帧起点：保留尾部 8 字节防标记跨块被丢，其余可安全丢弃。
      if (_buffer.length > 8) {
        _buffer.removeRange(0, _buffer.length - 8);
      }
      return null;
    }
    final eoi = _indexOf(_buffer, _jpegEoi, soi + 3);
    if (eoi < 0) {
      // 帧未完整：丢弃 SOI 之前的垃圾前缀，保留 SOI 起的数据继续攒。
      if (soi > 0) {
        _buffer.removeRange(0, soi);
      }
      return null;
    }
    final frame = Uint8List.fromList(_buffer.sublist(soi, eoi + 2));
    _buffer.removeRange(0, eoi + 2);
    return frame;
  }
}

/// 从一帧 JPEG 字节解析宽高比（SOF0~SOF3 段），失败返回 null。
/// 用于 MJPEG 兜底时的画面宽高自适应（放大灯箱与卡片布局）。
double? mjpegAspect(Uint8List jpeg) {
  final b = jpeg;
  int i = 2; // 跳过 SOI
  while (i + 4 <= b.length) {
    if (b[i] != 0xFF) {
      i++;
      continue;
    }
    final marker = b[i + 1];
    if (marker == 0xD8 ||
        marker == 0x01 ||
        (marker >= 0xD0 && marker <= 0xD7)) {
      // 无长度段标记
      i += 2;
      continue;
    }
    if (i + 4 > b.length) break;
    final len = (b[i + 2] << 8) | b[i + 3];
    final isSof =
        (marker >= 0xC0 && marker <= 0xCF) &&
        marker != 0xC4 &&
        marker != 0xC8 &&
        marker != 0xCC;
    if (isSof) {
      if (i + 9 > b.length) return null;
      final height = (b[i + 5] << 8) | b[i + 6];
      final width = (b[i + 7] << 8) | b[i + 8];
      if (width > 0 && height > 0) return width / height;
      return null;
    }
    if (len < 2) return null;
    i += 2 + len;
  }
  return null;
}

class MjpegException implements Exception {
  MjpegException(this.message);
  final String message;
  @override
  String toString() => 'MjpegException($message)';
}

/// MJPEG 兜底流客户端：GET 代理端点，把 multipart/x-mixed-replace 切成帧。
///
/// 首帧超时由 [firstFrameTimeout]（默认 10s）判定；连接建立后持续无帧超过
/// [stallTimeout] 也会报错，避免 HA 断流后 UI 永久黑屏。超时与非 200 均以
/// [MjpegException] 出现在流上。
class MjpegClient {
  MjpegClient({HttpClient? httpClient}) : _externalClient = httpClient;

  final HttpClient? _externalClient;
  HttpClient? _client;
  Timer? _stallTimer;
  bool _closed = false;

  /// 连接并返回帧流（单订阅）。
  Stream<Uint8List> connect(
    String url,
    Map<String, String> headers, {
    Duration firstFrameTimeout = const Duration(seconds: 10),
    Duration stallTimeout = const Duration(seconds: 15),
  }) {
    late final StreamController<Uint8List> controller;
    HttpClientRequest? request;
    HttpClientResponse? response;
    StreamSubscription<List<int>>? respSub;
    Timer? stallTimer;
    bool gotFrame = false;
    bool disposed = false;

    void cleanup() {
      if (disposed) return;
      disposed = true;
      stallTimer?.cancel();
      _stallTimer = null;
      respSub?.cancel();
      if (_externalClient == null) {
        _client?.close(force: true);
        _client = null;
      }
      if (!controller.isClosed) {
        controller.close();
      }
    }

    void armStall() {
      stallTimer?.cancel();
      _stallTimer = stallTimer = Timer(
        gotFrame ? stallTimeout : firstFrameTimeout,
        () {
          if (disposed) return;
          controller.addError(
            MjpegException(
              gotFrame
                  ? 'mjpeg stream stalled ${stallTimeout.inMilliseconds}ms'
                  : 'mjpeg first frame timeout '
                        '${firstFrameTimeout.inMilliseconds}ms',
            ),
          );
          cleanup();
        },
      );
    }

    controller = StreamController<Uint8List>(
      onListen: () async {
        if (_closed) {
          cleanup();
          return;
        }
        try {
          final client =
              _externalClient ??
              (HttpClient()..connectionTimeout = const Duration(seconds: 10));
          if (_externalClient == null) _client = client;
          request = await client.getUrl(Uri.parse(url));
          headers.forEach((k, v) => request!.headers.add(k, v));
          response = await request!.close();
          if (response!.statusCode != 200) {
            controller.addError(
              MjpegException('mjpeg http ${response!.statusCode}'),
            );
            cleanup();
            return;
          }
          armStall();
          final splitter = MjpegFrameSplitter();
          // HttpClientResponse 是 Stream<List<int>>，收帧后交给切分器。
          respSub = response!.listen(
            (List<int> chunk) {
              if (disposed) return;
              for (final frame in splitter.push(chunk)) {
                gotFrame = true;
                armStall();
                controller.add(frame);
              }
            },
            onError: (Object e) {
              if (disposed) return;
              controller.addError(e);
              cleanup();
            },
            onDone: () {
              if (disposed) return;
              controller.addError(
                MjpegException('mjpeg stream ended unexpectedly'),
              );
              cleanup();
            },
            cancelOnError: true,
          );
        } catch (e) {
          if (!disposed) {
            controller.addError(e is MjpegException ? e : MjpegException('$e'));
            cleanup();
          }
        }
      },
      onPause: () => respSub?.pause(),
      onResume: () => respSub?.resume(),
      onCancel: () {
        cleanup();
      },
    );
    return controller.stream;
  }

  /// 立即断开连接并停止出帧。可多次调用。
  void close() {
    if (_closed) return;
    _closed = true;
    _stallTimer?.cancel();
    _stallTimer = null;
    if (_externalClient == null) {
      _client?.close(force: true);
      _client = null;
    }
  }
}
