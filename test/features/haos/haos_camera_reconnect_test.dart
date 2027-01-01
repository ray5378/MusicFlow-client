import 'package:flutter_test/flutter_test.dart';

import 'package:musicflow_client/features/haos/widgets/haos_camera.dart';

void main() {
  group('haosCameraRetryDelayMs', () {
    test('指数退避 3/6/12/24/30s，超出档位维持 30s 慢探活', () {
      expect(haosCameraRetryDelayMs(0), 3000);
      expect(haosCameraRetryDelayMs(1), 6000);
      expect(haosCameraRetryDelayMs(2), 12000);
      expect(haosCameraRetryDelayMs(3), 24000);
      expect(haosCameraRetryDelayMs(4), 30000);
      expect(haosCameraRetryDelayMs(9), 30000);
      expect(haosCameraRetryDelayMs(-1), 3000);
    });

    test('jitter 限定 ±0.2，用于多卡错峰', () {
      expect(haosCameraRetryDelayMs(0, jitter: 0.2), 3600);
      expect(haosCameraRetryDelayMs(0, jitter: -0.2), 2400);
      expect(haosCameraRetryDelayMs(2, jitter: 0.5), 14400);
      expect(haosCameraRetryDelayMs(2, jitter: -0.5), 9600);
    });
  });

  group('haosCameraAuthRetryImmediate', () {
    test('401 只立即刷令牌一次，之后转入退避防 0ms 循环', () {
      expect(haosCameraAuthRetryImmediate(true, false), isTrue);
      expect(haosCameraAuthRetryImmediate(true, true), isFalse);
      expect(haosCameraAuthRetryImmediate(false, false), isFalse);
    });
  });
}
