/// Subsonic API 常量
class ApiConstants {
  // API 版本
  static const String apiVersion = '1.16.1';

  // 客户端标识
  static const String clientName = 'musicflow';

  // 返回格式
  static const String format = 'json';

  // 超时设置
  static const Duration connectTimeout = Duration(seconds: 10);
  static const Duration receiveTimeout = Duration(seconds: 30);

  // API 端点
  static const String ping = '/rest/ping';
  static const String getOpenSubsonicExtensions =
      '/rest/getOpenSubsonicExtensions';
  static const String getAlbumList2 = '/rest/getAlbumList2';
  static const String getAlbum = '/rest/getAlbum';
  static const String getArtists = '/rest/getArtists';
  static const String getArtist = '/rest/getArtist';
  static const String getSong = '/rest/getSong';
  static const String getRandomSongs = '/rest/getRandomSongs';
  static const String search3 = '/rest/search3';
  static const String getPlaylists = '/rest/getPlaylists';
  static const String getPlaylist = '/rest/getPlaylist';

  // 主项目「随机歌曲」内置插件的固定歌单 id(客户端随心听读取该歌单,
  // 后端会惰性刷新保证播放一轮后内容已更新)。
  static const String randomSongsPlaylistId = 'pl-random-songs';
  static const String getMusicFolders = '/rest/getMusicFolders';
  static const String createPlaylist = '/rest/createPlaylist';
  static const String updatePlaylist = '/rest/updatePlaylist';
  static const String deletePlaylist = '/rest/deletePlaylist';
  static const String getStarred2 = '/rest/getStarred2';
  static const String star = '/rest/star';
  static const String unstar = '/rest/unstar';
  static const String stream = '/rest/stream';
  static const String getCoverArt = '/rest/getCoverArt';
  static const String scrobble = '/rest/scrobble';
  static const String getTopSongs = '/rest/getTopSongs';

  // 歌词 API（v0.3.0）
  static const String getLyricsBySongId = '/rest/getLyricsBySongId';
  static const String getLyrics = '/rest/getLyrics';

  // 流预探测
  static const String streamProbe = '/rest/api/v1/stream/probe';

  // 会话登录（用户名+密码换 JWT,24h,2027-01-01 安全加固:不再用 u/t/s 查询参数鉴权）
  static const String authLogin = '/rest/api/v1/auth/login';
  // 短时媒体票据（typ=media,1h,仅限封面/流媒体等只读端点;封面/播放器 URL 用 ?token= 携带）
  static const String mediaTicket = '/rest/api/v1/auth/media-ticket';

  // DLNA 无鉴权流 URL 的 token 换取端点（主项目自定义 API，经 Bearer JWT 鉴权）。
  // 返回 { token, streamUrl: '/rest/dlna/stream/:token', expiresAt }。
  static const String dlnaStreamUrl = '/rest/api/v1/dlna/stream-url';
}
