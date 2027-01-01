// 根级 allprojects 配置（2027-01-01 新增）：androidx.test* 动态版本 force 钉死。
//
// 背景：integration_test 插件声明 androidx.test* 动态版本（runner:1.2+ /
// rules:1.2+ / espresso-core:3.2+，见 flutter SDK integration_test/android/
// build.gradle.kts）。gradle 解析动态版本必须遍历全部仓库的 maven-metadata.xml
// 合并取最高——包括 CI 上已知对 androidx 路径报错的 CN 镜像
// storage.flutter-io.cn（2026-12-10 实录 522 家族），任一仓库失败即硬失败且
// 不跨仓回退；固定版本解析在首个命中仓库成功即止、不受影响。
//
// app/build.gradle.kts 的 configurations.all 只覆盖 :app 自身 configuration，
// 第 4 跑实录 :integration_test:debugCompileClasspath 仍解析 1.2+ 失败——
// 因此必须在根级 allprojects 生效。版本均存在于 Google Maven，属同一
// androidx.test 1.6.x/3.6.x 家族，互相兼容。
allprojects {
    configurations.all {
        resolutionStrategy {
            force("androidx.test:runner:1.6.2")
            force("androidx.test:monitor:1.7.2")
            force("androidx.test:rules:1.6.0")
            force("androidx.test.espresso:espresso-core:3.6.1")
        }
    }
}
