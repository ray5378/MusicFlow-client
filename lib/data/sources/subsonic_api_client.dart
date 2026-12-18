import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:musicflow_client/core/constants/api_constants.dart';
import 'package:musicflow_client/core/dlna/cast_http.dart';
import 'package:musicflow_client/core/network/fallback_interceptor.dart';
import 'package:musicflow_client/core/utils/server_url_security.dart';
import 'package:musicflow_client/core/utils/subsonic_auth.dart';
import 'package:musicflow_client/core/utils/logger.dart';
import 'package:musicflow_client/data/models/music_library.dart';
import 'package:musicflow_client/data/sources/local_storage.dart';

/// Subsonic API Client
/// Updated to support MusicLibrary model and injected Dio.
class SubsonicApiClient {
  final Dio _dio;
  MusicLibrary? _library;

  // 稳定凭证:若每次 _addAuthParamsMap 都重新生成随机 salt,getCoverArtUrl 每次
  // 返回的 URL 都会不同,Image.network 会因 URL 变化反复重新加载 → 播放时封面闪烁。
  // 因此在同一次登录会话内复用同一组 salt/token,切换账号时再重新生成。
  String? _tokenSalt;
  String? _tokenDigest;

  SubsonicApiClient({required Dio dio}) : _dio = dio {
    // Remove any existing auth interceptor (may reference a stale client instance)
    // then add a new one pointing to this client.
    _dio.interceptors.removeWhere((i) => i is _SubsonicAuthInterceptor);
    _dio.interceptors.add(_SubsonicAuthInterceptor(this));
  }

  /// Set the current music library configuration
  void setLibrary(MusicLibrary? library) {
    _library = library;
    _tokenSalt = null;
    _tokenDigest = null;
    // Note: Base URL is handled by AddressPool/Dio options updates in Provider.
    // Here we just store library for Auth params.
  }

  MusicLibrary? get library => _library;

  /// [b41 收口] 响应负载安全取 Map：服务端脏数据（非 Map 负载）属数据错误，
  /// 抛 Exception 走普通失败分支；不能用裸 as（抛 TypeError 属 Error，
  /// 会被 [b41e1] 的 Error 穿透逻辑 rethrow，破坏「响应类型错误→返回失败」契约
  /// 与 handoff 主通道回落链路，见 handoff_e2e_test / b30b ping 用例）。
  static Map<String, dynamic> _asResponseMap(Object? rawData) {
    if (rawData is Map<String, dynamic>) return rawData;
    throw Exception('Unexpected response payload: ${rawData.runtimeType}');
  }

  /// 本安装的临时端 ID(懒加载一次后缓存,供每个请求带上 `x-mf-client-id`)。
  /// 服务端用它区分同一账号下的多个播放端;客户端本身不需要、也看不到它。
  ///
  /// **best-effort**:取不到(平台存储不可用,如纯单测环境)返回 null —— 调用方
  /// 就不带这个头,服务端自然退回单端旧格式,绝不能因此让请求失败。
  String? _clientIdCache;
  Future<String?> clientId() async {
    if (_clientIdCache != null) return _clientIdCache;
    try {
      return _clientIdCache = await LocalStorage.getClientId();
    } catch (e) {
      // [b41 收口订正] clientId 是 best-effort 遥测头：存储不可用（含无 binding
      // 测试环境抛的 binding Error）一律降级为 null，不做 Error 穿透 —— 否则
      // 鉴权拦截器每个请求都会被炸掉（见 handoff_e2e_test 回归）。与上方
      // 5 处主链路 catch 的「Error 穿透」语义不同，此处刻意全吞。
      Logger.debugWithTag('SUBSONIC', 'clientId unavailable: $e');
      return null;
    }
  }

  // [D-031] 缺陷：缺 subsonic-response 键时静默 return（此处注释自问自答「Or throw?」），
  //   服务端返回裸 JSON 时不报错，只在上层炸出无语义的 TypeError（见 D-032）。
  //   建议：明确契约 —— 缺键抛 SubsonicException，或把 get/post 返回类型改为可空。
  //   守卫用例：test/data/sources/remote/b30b_subsonic_api_client_cov_test.dart
  //   「get 缺 subsonic-response 键 → 抛 TypeError（钉住现状）」（修完需翻断言）。
  /// Check response status (Subsonic specific)
  void _checkResponse(Map<String, dynamic> data) {
    if (!data.containsKey('subsonic-response')) {
      // Some servers might return plain JSON if error?
      // throw Exception('Invalid response: missing subsonic-response');
      return; // Or throw?
    }
    final response = data['subsonic-response'];
    if (response == null) return;

    final status = response['status'];
    if (status != 'ok') {
      final error = response['error'];
      final message = error?['message'] ?? 'Unknown error';
      final code = error?['code'] ?? 0;
      throw SubsonicException(message, code);
    }
  }

  /// Ping
  Future<PingResult> ping() async {
    try {
      final response = await _dio.get(ApiConstants.ping);
      final data = _asResponseMap(response.data);
      _checkResponse(data);

      final subsonicResponse = data['subsonic-response'];

      return PingResult(
        success: true,
        isOpenSubsonic: subsonicResponse['openSubsonic'] == true,
        serverType: subsonicResponse['type'] as String?,
        serverVersion: subsonicResponse['serverVersion'] as String?,
      );
    } on DioException catch (e) {
      Logger.error('Ping failed', e);
      return PingResult(success: false, errorMessage: e.message);
    } catch (e) {
      if (e is Error) rethrow; // [b41e1] Error 穿透：TypeError 等编程错误不再吞成失败
      Logger.error('Ping failed', e);
      return PingResult(success: false, errorMessage: e.toString());
    }
  }

  /// Get OpenSubsonic Extensions
  Future<List<String>> getOpenSubsonicExtensions() async {
    try {
      final response = await _dio.get(ApiConstants.getOpenSubsonicExtensions);
      final data = _asResponseMap(response.data);
      _checkResponse(data);

      final subsonicResponse = data['subsonic-response'];
      final extensions = subsonicResponse['openSubsonicExtensions'] as List?;

      if (extensions == null) return [];

      return extensions
          .map(_asResponseMap)
          .map((e) => e['name'] as String)
          .toList();
    } catch (e) {
      if (e is Error) rethrow; // [b41e1] Error 穿透：编程错误不再吞成空列表
      Logger.warn('Failed to get OpenSubsonic extensions', e);
      return [];
    }
  }

  // [D-032] 缺陷：返回类型非空 Map<String,dynamic>，但 _checkResponse 静默放行后
  //   return data['subsonic-response'] 会实际返回 null ⇒ async 非空校验触发 TypeError，
  //   调用方拿到 TypeError 而非 SubsonicException，无法区分「坏响应」与「业务异常」。
  //   建议：缺键抛 SubsonicException，或返回类型改 Map<String,dynamic>?。
  //   守卫用例：b30b_subsonic_api_client_cov_test.dart 同名用例（钉住 TypeError 现状）。
  /// Generic GET
  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    bool allowFallbackRetry = true,
  }) async {
    final response = await _dio.get(
      path,
      queryParameters: queryParameters,
      options: Options(
        extra: <String, dynamic>{
          FallbackInterceptor.allowRetryExtraKey: allowFallbackRetry,
        },
      ),
    );
    final data = _asResponseMap(response.data);
    _checkResponse(data);
    return data['subsonic-response'];
  }

  /// Raw GET for non-Subsonic endpoints (e.g. /rest/api/v1/...).
  /// Returns the decoded JSON body directly (no subsonic-response unwrap,
  /// no status check), but still carries the auth interceptor.
  ///
  /// [receiveTimeout] 覆盖全局 30s（队列快照动辄 MB 级，弱网下必须放行）；
  /// 不传则沿用 Dio 全局配置。
  Future<dynamic> getRaw(
    String path, {
    Map<String, dynamic>? queryParameters,
    Duration? receiveTimeout,
  }) async {
    final response = await _dio.get(
      path,
      queryParameters: queryParameters,
      options: _rawOptions(receiveTimeout),
    );
    return response.data;
  }

  /// Raw GET returning the response body as text **without** JSON decoding.
  ///
  /// 供大分页接口（如歌单曲目）把 `jsonDecode + 模型解析` 合并进同一个后台
  /// isolate（PF-6）：避免 Dio 先解码成 Map 再跨 isolate 拷贝一次。
  /// 其余调用方继续用 [getRaw] 拿已解码 JSON。
  Future<String> getRawText(
    String path, {
    Map<String, dynamic>? queryParameters,
    Duration? receiveTimeout,
  }) async {
    final response = await _dio.get(
      path,
      queryParameters: queryParameters,
      options: _rawOptions(
        receiveTimeout,
      ).copyWith(responseType: ResponseType.plain),
    );
    final data = response.data;
    if (data is String) return data;
    if (data == null) return '';
    return jsonEncode(data);
  }

  /// Raw POST for non-Subsonic endpoints (e.g. /rest/api/v1/online/.../recommend/import).
  /// Sends [data] as JSON and returns the decoded JSON body directly.
  ///
  /// [receiveTimeout] 覆盖全局 30s：大队列 queue/play 的响应要等设备
  /// Stop→SetAVTransportURI→Play 完成，再叠加 MB 级 body 上传，30s 不够。
  Future<dynamic> postRaw(
    String path, {
    Map<String, dynamic>? queryParameters,
    dynamic data,
    Duration? receiveTimeout,
  }) async {
    final response = await _dio.post(
      path,
      queryParameters: queryParameters,
      data: data,
      options: _rawOptions(receiveTimeout).copyWith(
        contentType: 'application/json',
      ),
    );
    return response.data;
  }

  Options _rawOptions(Duration? receiveTimeout) => receiveTimeout == null
      ? Options()
      : Options(
          receiveTimeout: receiveTimeout,
          // 大 body 上传同样要放行，否则 sendTimeout 会先于 Future.timeout 触发。
          sendTimeout: receiveTimeout,
        );

  /// Raw PUT for non-Subsonic endpoints (e.g. /rest/api/v1/study/progress).
  /// Sends [data] as JSON and returns the decoded JSON body directly.
  Future<dynamic> putRaw(
    String path, {
    Map<String, dynamic>? queryParameters,
    dynamic data,
    Duration? receiveTimeout,
  }) async {
    final response = await _dio.put(
      path,
      queryParameters: queryParameters,
      data: data,
      options: _rawOptions(receiveTimeout).copyWith(
        contentType: 'application/json',
      ),
    );
    return response.data;
  }

  /// Raw DELETE for non-Subsonic endpoints (e.g. /rest/api/v1/...).
  /// Returns the decoded JSON body directly (no subsonic-response unwrap).
  Future<dynamic> deleteRaw(
    String path, {
    Map<String, dynamic>? queryParameters,
  }) async {
    final response = await _dio.delete(path, queryParameters: queryParameters);
    return response.data;
  }

  /// Generic POST
  Future<Map<String, dynamic>> post(
    String path, {
    Map<String, dynamic>? queryParameters,
    dynamic data,
    bool allowFallbackRetry = true,
  }) async {
    final response = await _dio.post(
      path,
      queryParameters: queryParameters,
      data: data,
      options: Options(
        extra: <String, dynamic>{
          FallbackInterceptor.allowRetryExtraKey: allowFallbackRetry,
        },
      ),
    );
    final responseData = _asResponseMap(response.data);
    _checkResponse(responseData);
    return responseData['subsonic-response'];
  }

  /// Get Dio instance
  Dio get dio => _dio;

  /// Generate Cover Art URL
  String getCoverArtUrl(String coverArtId, {int? size}) {
    if (_library == null) return '';
    // Use current dio baseUrl
    final baseUrl = _dio.options.baseUrl;
    if (baseUrl.isEmpty) return '';

    final params = <String, String>{};
    _addAuthParamsMap(params);

    params['id'] = coverArtId;
    if (size != null) {
      params['size'] = size.toString();
    }

    // 必须用 joinServerUrl：baseUrl 带尾斜杠时直接相加会产生 '//rest/getCoverArt',
    // 服务端对此返回 200 + SPA index.html,图片解码静默失败 → 封面全不显示。
    final uri = Uri.parse(joinServerUrl(baseUrl, ApiConstants.getCoverArt));
    final urlWithParams = uri.replace(queryParameters: params);
    return urlWithParams.toString();
  }

  /// Generate Stream URL
  ///
  /// [prefetch] 为 true 时带 `prefetch=1`:服务端按**低优先级预取**处理
  /// (转码池无空位立即 429,不排队、不占真实播放的最后一格,不写播放统计)。
  /// 只用于「下一首预取」这类可以静默失败的请求,正常播放绝不能带。
  String getStreamUrl(
    String songId, {
    int? maxBitRate,
    String? format,
    int? timeOffset,
    bool prefetch = false,
  }) {
    if (_library == null) return '';
    final baseUrl = _dio.options.baseUrl;
    if (baseUrl.isEmpty) return '';

    final params = <String, String>{};
    _addAuthParamsMap(params);

    params['id'] = songId;
    if (maxBitRate != null) {
      params['maxBitRate'] = maxBitRate.toString();
    }
    if (format != null) {
      params['format'] = format;
    }
    if (timeOffset != null && timeOffset > 0) {
      params['timeOffset'] = timeOffset.toString();
    }
    if (prefetch) {
      params['prefetch'] = '1';
    }

    // 流式播放始终使用 /rest/stream（包括转码）
    // joinServerUrl 防双斜杠：'//rest/stream' 会返回 200 + HTML,播放器拿到 HTML
    // 后无法解码 → 所有歌曲都放不出声，且没有任何报错。
    final uri = Uri.parse(joinServerUrl(baseUrl, ApiConstants.stream));
    final urlWithParams = uri.replace(queryParameters: params);
    return urlWithParams.toString();
  }

  /// 生成 DLNA 设备可直拉的「无鉴权」流 URL（投屏专用）。
  ///
  /// 部分渲染器（尤其 OpenWrt 上的 GMediaRender）拉流时无法携带 Subsonic 的
  /// `u/t/s` 鉴权参数，客户端直接把带鉴权的 `/rest/stream?...` 交给设备会因
  /// 鉴权解析失败而无声。这里走主项目自定义 API `POST /rest/api/v1/dlna/stream-url`
  /// （请求仍带 `u/t/s`，用于向服务端换 token），换取一次性 token 后，再用客户端
  /// **自身的 baseUrl** 拼出 `<baseUrl>/rest/dlna/stream/:token` —— 该 URL 无鉴权、
  /// 公网可达，交给设备自拉流即可正常播放。
  ///
  /// 服务端只返回相对路径 `/rest/dlna/stream/:token`，由客户端拼接主机，这样即便
  /// 服务端探测到的 baseUrl 是局域网 IP，设备也能通过客户端的公网域名拿到流。
  /// 换取失败时回退旧行为（返回带鉴权的 `/rest/stream` URL），保证投屏不中断。
  ///
  /// ⚠️ 外网直投的服务器地址必须用明文 `http`，不要用 `https`：很多 DLNA 设备
  /// 不支持 https 投流（尤其 OpenWrt 上的 GMediaRender/GStreamer 精简构建没有
  /// TLS 栈），拿到 `https` 的流 URL 会直接拒拉流——一次 GET 都不发、卡在
  /// TRANSITIONING 且无声。流 URL 与客户端服务器地址共用同一个 baseUrl，因此只需
  /// 把服务器配成 `http://域名:端口`（并保证该 http 端点公网可达），设备即用 http
  /// 拉流，无需改任何投屏代码。仅当机型明确必须 https 时才需单独处理。
  Future<String> getDlnaCastStreamUrl(
    String songId, {
    int? maxBitRate,
  }) async {
    final baseUrl = _dio.options.baseUrl;
    if (_library == null || baseUrl.isEmpty) return '';
    try {
      final data = _asResponseMap(await postRaw(
        ApiConstants.dlnaStreamUrl,
        data: <String, dynamic>{'songId': songId},
      ));
      final path = data['streamUrl'] as String?;
      if (path == null || path.isEmpty) {
        // 期望内的服务端数据缺失 → 用 Exception（保持走下方回退链路）；
        // 若用 StateError(Error 子类) 会被 [b41e1] 的 Error 穿透改成上抛，破坏回退契约。
        throw Exception('server returned no streamUrl');
      }
      final uri = Uri.parse(joinServerUrl(baseUrl, path));
      return uri.toString();
    } on DioException catch (e) {
      // 409 = 服务端投前预检判定「无可用音源」（本地文件缺失/WebDAV 断链/在线源
      // 全挂且换源无果）。这不是网络/鉴权问题，回退带鉴权流也一样放不出来 ——
      // 上抛给直投层按播放模式跳下一首，不再回退旧链路。
      if (e.response?.statusCode == 409) {
        throw DlnaSongUnplayableException(songId);
      }
      Logger.warn('DLNA unauthenticated stream fetch failed, falling back to authenticated stream', e);
      return getStreamUrl(songId, maxBitRate: maxBitRate);
    } catch (e) {
      if (e is Error) rethrow; // [b41e1] Error 穿透：编程错误不再静默回退旧链路
      Logger.warn('DLNA unauthenticated stream fetch failed, falling back to authenticated stream', e);
      return getStreamUrl(songId, maxBitRate: maxBitRate);
    }
  }

  /// 从服务端拉取单曲流音频字节。
  /// [url] 为 `getStreamUrl` 生成的单曲流 URL；支持 Range 分段拉取（边下边播/拖动）。
  Future<Uint8List> fetchStreamBytes(
    String url, {
    int? start,
    int? end,
  }) async {
    final options = Options(responseType: ResponseType.bytes);
    if (start != null || end != null) {
      options.headers = <String, dynamic>{
        'Range': _buildRangeHeader(start, end),
      };
    }
    final response = await _dio.get<Uint8List>(url, options: options);
    final data = response.data;
    if (data == null) {
      throw StateError('server returned empty stream: $url');
    }
    return data;
  }

  String _buildRangeHeader(int? start, int? end) {
    if (start != null && end != null) return 'bytes=$start-$end';
    if (start != null) return 'bytes=$start-';
    return 'bytes=0-$end';
  }

  /// 远程插件歌曲流地址(/rest/stream-remote):与主项目一致,带 provider/source/id,
  /// 以及标题/艺术家/专辑/时长/封面等透传参数,确保插件侧能正确解析并回源。
  /// 鉴权参数由 _addAuthParamsMap 注入(query),播放器可直接用此 URL 拉流。
  String getRemoteStreamUrl({
    required String provider,
    required String source,
    required String id,
    String? title,
    String? artist,
    String? album,
    int? duration,
    String? cover,
  }) {
    if (_library == null) return '';
    final baseUrl = _dio.options.baseUrl;
    if (baseUrl.isEmpty) return '';

    final params = <String, String>{};
    _addAuthParamsMap(params);

    params['provider'] = provider;
    params['source'] = source;
    params['id'] = id;
    if (title != null && title.isNotEmpty) params['title'] = title;
    if (artist != null && artist.isNotEmpty) params['artist'] = artist;
    if (album != null && album.isNotEmpty) params['album'] = album;
    if (duration != null) params['duration'] = duration.toString();
    if (cover != null && cover.isNotEmpty) params['cover'] = cover;

    final uri = Uri.parse(joinServerUrl(baseUrl, '/rest/stream-remote'));
    return uri.replace(queryParameters: params).toString();
  }

  // [D-033] 缺陷：方法体被 try{}catch{ return []; } 全包，鉴权失败 / status 非 ok / 解析异常
  //   全部被吞成空列表，调用方无法区分「无目录」与「请求失败」。
  //   建议：区分失败与空结果（返回可空或抛错），至少在 catch 里区分异常类型再降级。
  //   守卫用例：b30b_subsonic_api_client_cov_test.dart「getMusicFolders …」两条（含 status 非 ok）。
  /// Get Music Folders
  Future<List<Map<String, dynamic>>> getMusicFolders() async {
    try {
      final response = await _dio.get(ApiConstants.getMusicFolders);
      final data = _asResponseMap(response.data);
      _checkResponse(data);

      final subsonicResponse = data['subsonic-response'];
      final folders = subsonicResponse['musicFolders']?['musicFolder'];

      if (folders is List) {
        return folders.map(_asResponseMap).toList();
      } else if (folders is Map) {
        // Single folder potentially
        return [_asResponseMap(folders)];
      }
      return [];
    } catch (e) {
      if (e is Error) rethrow; // [b41e1] Error 穿透：编程错误不再吞成空列表
      Logger.warn('Failed to get music folders', e);
      return [];
    }
  }

  void _addAuthParamsMap(Map<String, String> params) {
    if (_library == null) {
      // Just common params if no library
      params['v'] = ApiConstants.apiVersion;
      params['c'] = ApiConstants.clientName;
      params['f'] = ApiConstants.format;
      return;
    }

    if (_library!.authType == MusicLibraryAuthType.apiKey &&
        _library!.apiKey != null) {
      params.addAll(
        SubsonicAuth.generateApiKeyAuthParams(
          apiKey: _library!.apiKey!,
          version: ApiConstants.apiVersion,
          clientName: ApiConstants.clientName,
          format: ApiConstants.format,
        ),
      );
    } else if (_library!.password != null) {
      _ensureTokenAuth(_library!.password!);
      params.addAll({
        'u': _library!.username ?? '',
        't': _tokenDigest!,
        's': _tokenSalt!,
        'v': ApiConstants.apiVersion,
        'c': ApiConstants.clientName,
        'f': ApiConstants.format,
      });
    } else {
      // Only common params if auth data incomplete
      params['v'] = ApiConstants.apiVersion;
      params['c'] = ApiConstants.clientName;
      params['f'] = ApiConstants.format;
    }
  }

  /// 为当前账号生成一次 salt/token 并复用,保证 URL/凭证在会话内确定。
  /// 若每次调用都生成随机 salt,封面 URL 每次重建都不同,
  /// Image.network 会因此反复重新加载 → 音乐播放时封面持续闪烁。
  void _ensureTokenAuth(String password) {
    if (_tokenSalt != null && _tokenDigest != null) return;
    final salt = SubsonicAuth.generateSalt();
    _tokenSalt = salt;
    _tokenDigest = SubsonicAuth.generateToken(password, salt);
  }
}

class _SubsonicAuthInterceptor extends Interceptor {
  final SubsonicApiClient _client;
  _SubsonicAuthInterceptor(this._client);

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) async {
    final params = <String, String>{};
    _client._addAuthParamsMap(params);
    options.queryParameters.addAll(params);
    // 临时端 ID(本安装唯一,持久化):服务端据此把同账号多个播放端(网页标签页 /
    // 多个客户端)的播放队列隔离开。它只在服务端内部使用,响应里不会回显。
    final clientId = await _client.clientId();
    if (clientId != null && clientId.isNotEmpty) {
      options.headers['x-mf-client-id'] = clientId;
    }
    handler.next(options);
  }
}

class PingResult {
  final bool success;
  final bool isOpenSubsonic;
  final String? serverType;
  final String? serverVersion;
  final String? errorMessage;

  PingResult({
    required this.success,
    this.isOpenSubsonic = false,
    this.serverType,
    this.serverVersion,
    this.errorMessage,
  });
}

class SubsonicException implements Exception {
  final String message;
  final int code;
  SubsonicException(this.message, this.code);
  @override
  String toString() => 'SubsonicException: $message (code: $code)';
}
