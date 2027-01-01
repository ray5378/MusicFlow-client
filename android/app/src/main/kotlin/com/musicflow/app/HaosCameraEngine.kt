package com.musicflow.app

import android.graphics.SurfaceTexture
import android.media.MediaCodecList
import android.view.Surface
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.VideoSize
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry

/**
 * HAOS 摄像头卡 Android 播放引擎：单 media3(ExoPlayer) 解码路径。
 *
 * 对齐 HA 安卓官方客户端（/workspace/ha-android-ref sparse clone）：
 * * `common/.../util/ExoPlayerExt.kt#initializePlayer`：
 *   `ExoPlayer.Builder(context).setMediaSourceFactory(
 *      DefaultMediaSourceFactory(dataSourceFactory).setLiveMaxSpeed(8.0f))
 *      .setLoadControl(DefaultLoadControl.Builder().setBufferDurationsMs(0, 30000, 0, 0))`。
 *   低起播缓冲（min/playback=0）是 LL-HLS(fMP4 + EXT-X-PART) 快速出画的关键，
 *   也是上一版 video_player（默认 LoadControl 50s 缓冲 + 默认 live 配置）真机
 *   黑屏的最大嫌疑 —— 本实现逐项复刻该配置。
 * * `app/.../frontend/exoplayer/FrontendExoPlayerManager.kt#playHls`：
 *   `stop → setMediaItem → playWhenReady=true → volume 0/1 → prepare`，
 *   单 Player 实例跨次播放复用（本引擎 setUrl 同构）。
 *
 * 与官方的差异取舍（铁律要求注明）：
 * * 数据源：官方按 HttpEngine/Cronet/DefaultHttpDataSource 三级优选且不带自定义头；
 *   MF 服务端 HLS 代理要求 `Authorization: Bearer <jwt>` 请求头，因此固定用
 *   `DefaultHttpDataSource.Factory`（LAN 场景无 QUIC/HTTP3 需求），每次 setUrl
 *   更新 defaultRequestProperties 以支持令牌刷新。
 * * 渲染：官方用 Compose AndroidView 内嵌 PlayerView；MF 用 Flutter Texture
 *   （SurfaceTexture → Flutter Texture widget），便于卡片裁剪/缩放灯箱复用。
 * * 不含官方的 resize/全屏状态流 —— 由 Dart 侧 AspectRatio/SizedBox 完成。
 *
 * 每张摄像头卡一个实例（playerId）：与 media_kit 版同构的生命周期由 Dart 侧
 * `_CardCameraState` 门控（可见性/退避/令牌刷新），原生只负责创建/起播/释放。
 */
class HaosCameraEngine(
    private val context: android.content.Context,
    private val textureRegistry: TextureRegistry,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL = "com.musicflow.app/haos_camera"
    }

    private class Entry(
        val player: ExoPlayer,
        val textureEntry: TextureRegistry.SurfaceTextureEntry,
        val dataSourceFactory: DefaultHttpDataSource.Factory,
    )

    private val channel =
        MethodChannel(messenger, CHANNEL).also { it.setMethodCallHandler(this) }

    private var nextId = 1
    private val entries = HashMap<Int, Entry>()

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "create" -> {
                    val url = call.argument<String>("url")
                    if (url.isNullOrBlank()) {
                        result.error("ARG_MISSING", "url is required", null)
                        return
                    }
                    val headers =
                        call.argument<Map<String, String>>("headers") ?: emptyMap()
                    val muted = call.argument<Boolean>("muted") ?: true
                    result.success(create(url, headers, muted))
                }
                "setUrl" -> {
                    val pid = call.argument<Number>("playerId")?.toInt()
                    val url = call.argument<String>("url")
                    val entry = pid?.let { entries[it] }
                    if (entry == null || url.isNullOrBlank()) {
                        result.error("PLAYER_NOT_FOUND", "playerId invalid or url missing", null)
                        return
                    }
                    val headers =
                        call.argument<Map<String, String>>("headers") ?: emptyMap()
                    val muted = call.argument<Boolean>("muted") ?: true
                    // 令牌刷新：仅更新请求头，复用同一 Player（对齐官方跨次播放复用）。
                    entry.dataSourceFactory.setDefaultRequestProperties(headers)
                    play(pid, url, muted)
                    result.success(true)
                }
                "setMuted" -> {
                    val pid = call.argument<Number>("playerId")?.toInt()
                    val entry = pid?.let { entries[it] }
                    if (entry == null) {
                        result.error("PLAYER_NOT_FOUND", "playerId invalid", null)
                        return
                    }
                    val muted = call.argument<Boolean>("muted") ?: true
                    entry.player.volume = if (muted) 0f else 1f
                    result.success(true)
                }
                "hasDecoder" -> {
                    // 仅供 CI 集成测试（integration_test/camera_media3_e2e_test.dart）
                    // 预检解码器存在性：区分「模拟器镜像缺解码器」（环境问题）
                    // 与「播放链路故障」（代码问题）。生产 UI 不调用此方法。
                    val mime = call.argument<String>("mime")
                    if (mime.isNullOrBlank()) {
                        result.error("ARG_MISSING", "mime is required", null)
                        return
                    }
                    val found = try {
                        MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.any {
                            !it.isEncoder && it.supportedTypes.contains(mime)
                        }
                    } catch (_: Exception) {
                        false
                    }
                    result.success(found)
                }
                "dispose" -> {
                    val pid = call.argument<Number>("playerId")?.toInt()
                    if (pid == null || entries.remove(pid) == null) {
                        // 已释放视为幂等成功（Dart 侧 dispose 可能重复触发）。
                        result.success(true)
                        return
                    }
                    disposeLocked(pid)
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("CAMERA_ENGINE_FAILED", e.message, null)
        }
    }

    /** 创建 Player + Flutter 纹理并立即起播，返回 {playerId, textureId}。 */
    private fun create(
        url: String,
        headers: Map<String, String>,
        muted: Boolean,
    ): Map<String, Any?> {
        // 数据源工厂：每实例独立（Bearer 头按实例/令牌代次更新）。
        val dataSourceFactory = DefaultHttpDataSource.Factory()
            .setAllowCrossProtocolRedirects(true)
            .setConnectTimeoutMs(10_000)
            .setReadTimeoutMs(15_000)
            .setDefaultRequestProperties(headers)
        // 播放器构造逐项复刻 HA ExoPlayerExt.initializePlayer（见类注释）。
        val player = ExoPlayer.Builder(context)
            .setMediaSourceFactory(
                DefaultMediaSourceFactory(dataSourceFactory).setLiveMaxSpeed(8.0f),
            )
            .setLoadControl(
                DefaultLoadControl.Builder()
                    .setBufferDurationsMs(0, 30000, 0, 0)
                    .build(),
            )
            .build()
        val textureEntry = textureRegistry.createSurfaceTexture()
        player.setVideoSurface(Surface(textureEntry.surfaceTexture()))
        val pid = nextId++
        entries[pid] = Entry(player, textureEntry, dataSourceFactory)
        player.addListener(makeListener(pid, textureEntry.surfaceTexture()))
        play(pid, url, muted)
        return mapOf(
            "playerId" to pid,
            "textureId" to textureEntry.id(),
        )
    }

    /**
     * 起播：逐行复刻 HA FrontendExoPlayerManager.playHls ——
     * `stop → setMediaItem → playWhenReady=true → volume 0/1 → prepare`。
     */
    private fun play(pid: Int, url: String, muted: Boolean) {
        val entry = entries[pid] ?: return
        entry.player.stop()
        entry.player.setMediaItem(MediaItem.fromUri(url))
        entry.player.playWhenReady = true
        entry.player.volume = if (muted) 0f else 1f
        entry.player.prepare()
    }

    private fun makeListener(pid: Int, texture: SurfaceTexture): Player.Listener =
        object : Player.Listener {
            override fun onRenderedFirstFrame() {
                notify(pid, "firstFrame", null)
            }

            override fun onVideoSizeChanged(videoSize: VideoSize) {
                if (videoSize.width <= 0 || videoSize.height <= 0) return
                // Flutter Texture widget 按纹理实际尺寸采样，必须同步缓冲区尺寸。
                texture.setDefaultBufferSize(videoSize.width, videoSize.height)
                notify(
                    pid,
                    "videoSize",
                    mapOf(
                        "width" to videoSize.width,
                        "height" to videoSize.height,
                    ),
                )
            }

            override fun onPlayerError(error: PlaybackException) {
                // 错误码+消息透传：上次 video_player 黑屏根因未定位，
                // 真机复测若再失败，靠这里的 media3 原始错误码直接归因。
                notify(
                    pid,
                    "error",
                    mapOf(
                        "errorCode" to error.errorCode,
                        "message" to (error.message ?: ""),
                    ),
                )
            }
        }

    /** 事件回推 Dart（ExoPlayer 回调在主线程，可直接 invokeMethod）。 */
    private fun notify(pid: Int, type: String, payload: Map<String, Any?>?) {
        val args = HashMap<String, Any?>()
        args["playerId"] = pid
        args["type"] = type
        if (payload != null) args.putAll(payload)
        channel.invokeMethod("event", args)
    }

    private fun disposeLocked(pid: Int) {
        val entry = entries[pid] ?: return
        try {
            entry.player.release()
        } catch (_: Exception) {
        }
        try {
            entry.textureEntry.release()
        } catch (_: Exception) {
        }
    }

    /** FlutterEngine 卸载时统一释放全部 Player（MainActivity.cleanUpFlutterEngine 调用）。 */
    fun disposeAll() {
        val pids = entries.keys.toList()
        entries.clear()
        for (pid in pids) {
            disposeLocked(pid)
        }
    }
}
