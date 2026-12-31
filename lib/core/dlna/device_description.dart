import 'dart:async';
import 'dart:convert' show utf8;
import 'dart:io';
import 'package:musicflow_client/core/utils/logger.dart';
import 'package:musicflow_client/core/l10n/localizations.dart';
import 'package:musicflow_client/core/dlna/dlna_models.dart';

/// 设备描述 XML 解析器
/// 从 description.xml 提取设备信息和服务 URL
class DeviceDescriptionParser {
  /// 从 location URL 获取设备信息
  static Future<DlnaDevice?> fetch(String location) async {
    final client = HttpClient();
    try {
      final uri = Uri.parse(location);
      client.connectionTimeout = const Duration(seconds: 5);

      final request = await client.getUrl(uri);
      final response = await request.close();
      // 读 body 单独加超时：connectionTimeout 只覆盖 TCP 握手，
      // "接受连接但不回 body"的老设备（如 2017 MUZO 固件）会让 join() 永久挂起。
      // 解码按响应声明的 charset：UPnP 1.0 规范 description.xml 默认 UTF-8；
      // 不能直接用 SystemEncoding —— Windows 上它是系统代码页（GBK），
      // 会把 UTF-8 的设备名解成乱码（Linux/macOS 是 UTF-8 掩盖了问题）。
      // 老设备声明非 UTF 字符集（如 GB2312）时仍回退 SystemEncoding 兜底。
      final charset =
          response.headers.contentType?.charset?.toLowerCase().replaceAll('-', '');
      final bodyBytes = await response
          .expand((chunk) => chunk)
          .toList()
          .timeout(const Duration(seconds: 5));
      final xml = (charset == null || charset == 'utf8'
              ? utf8
              : const SystemEncoding())
          .decode(bodyBytes);

      final device = _parseXml(xml, location);
      Logger.debugWithTag('SSDP-DESC', 'fetch $location -> ${device != null ? 'ok(${device.name})' : 'parse failed (no AVTransport / no UDN)'}');
      return device;
    } catch (e) {
      Logger.errorWithTag('SSDP-DESC', 'fetch failed $location: $e');
      return null;
    } finally {
      // 无条件关闭：close 不能只放成功路径，否则异常路径泄漏 HttpClient。
      client.close(force: true);
    }
  }

  /// 解析 description.xml 内容
  static DlnaDevice? _parseXml(String xml, String location) {
    // 提取 friendlyName
    final friendlyName = _extractTag(xml, 'friendlyName') ?? l10nNowCurrent().core_unknown_device;

    // 提取 UDN
    final udn = _extractTag(xml, 'UDN') ?? '';
    final id = udn.replaceFirst(RegExp(r'^uuid:', caseSensitive: false), '');
    if (id.isEmpty) return null;

    // 提取 manufacturer 和 model
    final manufacturer = _extractTag(xml, 'manufacturer');
    final model = _extractTag(xml, 'modelName');

    // 解析服务列表，找到 AVTransport / RenderingControl
    String? avTransportUrl;
    String? renderingControlUrl;

    final serviceRegex = RegExp(
      r'<service\b[^>]*>([\s\S]*?)<\/service>',
      caseSensitive: false,
    );

    for (final match in serviceRegex.allMatches(xml)) {
      final block = match.group(1)!;
      final serviceType = _extractTag(block, 'serviceType') ?? '';
      final controlUrl = _extractTag(block, 'controlURL') ?? '';

      if (controlUrl.isEmpty) continue;

      if (RegExp(r'AVTransport', caseSensitive: false).hasMatch(serviceType)) {
        avTransportUrl = _toAbsolute(controlUrl, location);
      } else if (RegExp(r'RenderingControl', caseSensitive: false)
          .hasMatch(serviceType)) {
        renderingControlUrl = _toAbsolute(controlUrl, location);
      }
    }

    // 没有 AVTransport 的设备无法投屏
    if (avTransportUrl == null) return null;

    return DlnaDevice(
      id: id,
      name: friendlyName,
      location: location,
      manufacturer: manufacturer,
      model: model,
      avTransportUrl: avTransportUrl,
      renderingControlUrl: renderingControlUrl,
      lastSeen: DateTime.now(),
      available: true,
    );
  }

  /// 提取 XML 标签内容
  static String? _extractTag(String xml, String tag) {
    final regex = RegExp(
      '<$tag[^>]*>([^<]*)</$tag>',
      caseSensitive: false,
    );
    final match = regex.firstMatch(xml);
    return match?.group(1)?.trim();
  }

  /// 将 description.xml 中（可能为相对路径的）服务 URL 解析为绝对 URL。
  /// Dart 的 `Uri.resolve(reference)` 以**接收者**为 base、参数为 reference 解析，
  /// 因此必须 `location.resolve(controlUrl)`——若写反（`controlUrl.resolve(location)`），
  /// 因 location 是绝对地址，结果永远是 location 本身（description.xml），
  /// 导致 SOAP 控制全发错路径（能发现设备但投屏失败）。
  static String _toAbsolute(String url, String base) {
    try {
      return Uri.parse(base).resolve(url).toString();
    } catch (_) {
      return url;
    }
  }
}
