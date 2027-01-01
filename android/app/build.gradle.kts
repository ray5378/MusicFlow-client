import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing values may come from ignored local properties or ECHO_* env vars.
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystorePropertiesFile.inputStream().use { keystoreProperties.load(it) }
}

fun releaseSigningValue(propertyName: String, environmentName: String): String? {
    return System.getenv(environmentName)?.trim()?.takeIf { it.isNotEmpty() }
        ?: keystoreProperties.getProperty(propertyName)?.trim()?.takeIf { it.isNotEmpty() }
}

val configuredReleaseStoreFile = releaseSigningValue("storeFile", "ECHO_STORE_FILE")
    ?.let { project.file(it) }
val defaultReleaseStoreFile = project.file("Z:/echokey/keystore.jks")
val releaseStoreFile = configuredReleaseStoreFile
    ?.takeIf { it.isFile }
    ?: defaultReleaseStoreFile
val releaseStorePassword = releaseSigningValue("storePassword", "ECHO_STORE_PASSWORD")
val releaseKeyAlias = releaseSigningValue("keyAlias", "ECHO_KEY_ALIAS")
val releaseKeyPassword = releaseSigningValue("keyPassword", "ECHO_KEY_PASSWORD")
    ?: releaseStorePassword
val hasReleaseSigning = releaseStoreFile.isFile &&
    releaseStorePassword != null &&
    releaseKeyAlias != null &&
    releaseKeyPassword != null

android {
    namespace = "com.musicflow.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = "17"
    }

    defaultConfig {
        applicationId = "com.musicflow.app"
        // 显式锁定 24（Android 7.0）：覆盖安卓8（API 26）64位设备，不随 Flutter SDK 升级漂移。
        // 改动此值须同步 tool/check-android-minsdk.mjs（守卫会拦截 > 26）。
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        // Never create or apply release signing unless the full credential set exists.
        if (hasReleaseSigning) {
            create("release") {
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
                storeFile = releaseStoreFile
                storePassword = releaseStorePassword
            }
        }
    }

    buildTypes {
        debug {
            // Flutter debug launches always use Android's system debug keystore.
            signingConfig = signingConfigs.getByName("debug")
        }
        release {
            if (hasReleaseSigning) {
                signingConfig = signingConfigs.getByName("release")
            } else {
                // 签名防线：release 构建缺凭据必须硬中断，绝不静默回退 debug 签名
                // （否则 CI secret 漏配时会产出无法覆盖安装的 debug 包且 job 显示绿色）。
                // 仅当本次请求的是 release 任务时中断，保证无 keystore 的机器仍能 flutter run --debug。
                val requestedTasks = gradle.startParameter.taskNames.joinToString(" ")
                if (requestedTasks.contains("Release", ignoreCase = true) ||
                    requestedTasks.contains("Bundle", ignoreCase = true)) {
                    throw GradleException(
                        "Release signing credentials are missing. " +
                            "Provide ECHO_STORE_FILE/ECHO_STORE_PASSWORD/ECHO_KEY_ALIAS/ECHO_KEY_PASSWORD " +
                            "(or android/key.properties), or run a debug build instead."
                    )
                }
                // 本地非 release 任务（如 IDE 同步、debug）保持可用，不中断配置阶段。
                signingConfig = signingConfigs.getByName("debug")
            }
            // 仅打包 arm64-v8a(ARMv8 及以上)原生库,显著减小安装包体积。
            // 注意:这里不再设 ndk.abiFilters —— 该过滤器与 CI 构建命令的
            // --split-per-abi 的 splits abi 过滤器冲突(Gradle 会直接报错),
            // ABI 过滤统一由 CI 的 --target-platform android-arm64 --split-per-abi 负责。
            // 防止 R8 压缩掉通知图标资源
            isShrinkResources = false
            isMinifyEnabled = false
        }
    }
}

flutter {
    source = "../.."
}

// integration_test 插件声明 androidx.test* 动态版本（runner:1.2+ / rules:1.2+ /
// espresso-core:3.2+，见 flutter SDK integration_test/android/build.gradle.kts）。
// gradle 解析动态版本必须遍历全部仓库的 maven-metadata.xml 合并取最高——包括
// CI 上已知对 androidx 路径报错的 CN 镜像 storage.flutter-io.cn（2026-12-10 实录
// 522 家族），任一仓库失败即硬失败且不跨仓回退；固定版本解析在首个命中仓库
// 成功即止、不受影响（Build Client 此前从未踩过正因为此前无动态版本依赖）。
// force 钉死具体版本消灭动态解析，版本均存在于 Google Maven（google() 优先命中）。
configurations.all {
    resolutionStrategy {
        force("androidx.test:runner:1.6.2")
        force("androidx.test:monitor:1.7.2")
        force("androidx.test:rules:1.6.0")
        force("androidx.test.espresso:espresso-core:3.6.1")
    }
}

dependencies {
    // HAOS 摄像头卡 Android 单 ExoPlayer（HaosCameraEngine.kt，对齐 HA 安卓
    // 官方客户端同版 media3 1.11.2）。仅用 exoplayer 核心 + HLS + datasource，
    // 不引 media3-ui（渲染走 Flutter Texture，不用 PlayerView）。
    val media3Version = "1.11.2"
    implementation("androidx.media3:media3-exoplayer:$media3Version")
    implementation("androidx.media3:media3-exoplayer-hls:$media3Version")
    implementation("androidx.media3:media3-datasource:$media3Version")
}
