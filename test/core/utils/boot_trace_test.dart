import 'package:flutter_test/flutter_test.dart';
import 'package:musicflow_client/core/utils/boot_trace.dart';
import 'package:musicflow_client/core/utils/logger.dart';

void main() {
  setUp(() {
    BootTrace.resetForTesting();
    Logger.clearBuffer();
    Logger.setLoggingEnabled(true);
  });

  tearDown(() {
    BootTrace.resetForTesting();
    Logger.setLoggingEnabled(false);
    Logger.clearBuffer();
  });

  test('start + markOnce 输出固定格式的 BOOT 行且同阶段去重', () {
    BootTrace.start();
    BootTrace.markOnce('first_frame');
    BootTrace.markOnce('first_frame');
    BootTrace.markOnce('auth_ready');

    final bootLines = Logger.exportLogs()
        .split('\n')
        .where((line) => line.contains('[BOOT]'))
        .toList();
    expect(bootLines.length, 3);
    expect(bootLines[0], contains('stage=main cost='));
    expect(bootLines[0], matches(RegExp(r'cost=\d+ms$')));
    expect(bootLines[1], contains('stage=first_frame cost='));
    expect(bootLines[2], contains('stage=auth_ready cost='));
  });

  test('mark 允许同阶段重复记录且懒启动不丢 stage', () {
    BootTrace.mark('custom');
    BootTrace.mark('custom');
    final bootLines = Logger.exportLogs()
        .split('\n')
        .where((line) => line.contains('[BOOT]'))
        .toList();
    expect(bootLines.length, 2);
    expect(bootLines.every((l) => l.contains('stage=custom cost=')), isTrue);
  });

  test('flushPending 在无暂存内容时是安全的空操作', () {
    BootTrace.flushPending();
    expect(Logger.exportLogs(), isNot(contains('[BOOT]')));
  });
}
