#!/usr/bin/env node
// Android minSdk 守卫：保证安卓8（API 26）64位设备能装能用。
//
// 背景（2026-12-20 用户定调）：
//   客户端原本用 minSdk = flutter.minSdkVersion（当前 24 / Android 7.0），
//   天然覆盖安卓8（API 26）。但 flutter.minSdkVersion 会随 Flutter SDK 升级漂移：
//   一旦 SDK 把它抬到 28+，安卓8 设备会突然装不上，而 CI 不会有任何提示。
//   因此把 android/app/build.gradle.kts 的 minSdk 显式锁定为 24，
//   并由本守卫在每次 push / PR 强制校验，防止回归。
//
// 规则：
//   R1 显式锁定：android/app/build.gradle(.kts) 必须用数字字面量写 minSdk，
//      禁止 `minSdk = flutter.minSdkVersion`（会随 SDK 升级漂移）。
//   R2 安卓8 上限：minSdk 不得大于 26（Android 8.0 Oreo）。
//   R3 架构保留：build-android.yml 的 flutter build apk 若指定
//      --target-platform，必须包含 android-arm64（安卓8 64位设备）。
//   R4 清单不覆盖：AndroidManifest 不得用 android:minSdkVersion 覆盖为 > 26 的值。
//
// 用法：node tool/check-android-minsdk.mjs（零依赖；退出码非 0 = 守卫失败）

"use strict";
import fs from "fs";
import path from "path";

const ROOT = process.cwd();
const ANDROID8_API = 26; // Android 8.0 上限
const PINNED_MIN_SDK = 24; // 期望锁定值

const fails = [];
const notes = [];
const fail = (m) => fails.push(m);
const read = (p) => {
  try {
    return fs.readFileSync(path.join(ROOT, p), "utf8");
  } catch {
    return null;
  }
};

// ---------- R1 / R2: minSdk 显式锁定且不超过 26 ----------
const GRADLE_FILES = ["android/app/build.gradle.kts", "android/app/build.gradle"];
let gradleChecked = 0;

function checkMinSdkValue(file, value) {
  if (value > ANDROID8_API) {
    fail(`R2 ${file}: minSdk = ${value} > ${ANDROID8_API}（Android 8.0）—— 安卓8 设备将无法安装。`);
    return;
  }
  if (value !== PINNED_MIN_SDK) {
    notes.push(`R1 ${file}: minSdk = ${value}（期望锁定 ${PINNED_MIN_SDK}，如属有意调整请同步更新本守卫）。`);
  } else {
    notes.push(`R1/R2 ${file}: minSdk = ${value} 已显式锁定且 ≤ ${ANDROID8_API}。`);
  }
}

for (const file of GRADLE_FILES) {
  const txt = read(file);
  if (txt == null) continue;
  gradleChecked++;
  // 剥掉注释：注释里的示例声明不算数。
  const stripped = txt
    .replace(/\/\*[\s\S]*?\*\//g, "")
    .split("\n")
    .map((l) => l.replace(/\/\/.*$/, ""))
    .join("\n");

  if (
    /minSdk\s*=\s*flutter\.minSdkVersion/.test(stripped) ||
    /minSdkVersion\s+flutter\.minSdkVersion/.test(stripped)
  ) {
    fail(
      `R1 ${file}: minSdk 仍在使用 flutter.minSdkVersion（随 Flutter 升级漂移），必须显式锁定为 ${PINNED_MIN_SDK}。`
    );
    continue;
  }

  // Kotlin DSL: minSdk = 24 ；Groovy: minSdkVersion 24
  const ktsMatch = stripped.match(/^\s*minSdk\s*=\s*(\d+)\s*$/m);
  const groovyMatch = stripped.match(/^\s*minSdkVersion\s+(\d+)\s*$/m);
  const m = ktsMatch || groovyMatch;
  if (!m) {
    fail(`R1 ${file}: 未找到显式数字 minSdk 声明（应形如 minSdk = ${PINNED_MIN_SDK}）。`);
    continue;
  }
  checkMinSdkValue(file, parseInt(m[1], 10));
}
if (gradleChecked === 0) {
  fail("未找到 android/app/build.gradle(.kts)，无法校验 minSdk。");
}

// ---------- R3: 保留 arm64-v8a 构建 ----------
const buildWf = read(".github/workflows/build-android.yml");
if (buildWf == null) {
  notes.push("R3 跳过：未找到 .github/workflows/build-android.yml。");
} else {
  const apkLines = buildWf
    .split("\n")
    .map((l) => l.replace(/(^|\s)#.*$/, ""))
    .filter((l) => /\bflutter\s+build\s+apk\b/.test(l));
  if (apkLines.length === 0) {
    notes.push("R3 跳过：build-android.yml 未直接出现 flutter build apk。");
  } else {
    let r3Failed = false;
    for (const line of apkLines) {
      if (/--target-platform\b/.test(line) && !/android-arm64/.test(line)) {
        fail(
          `R3 build-android.yml 的 flutter build apk 指定了 --target-platform 却未包含 android-arm64：${line.trim()}`
        );
        r3Failed = true;
      }
    }
    if (!r3Failed) {
      notes.push(`R3 build-android.yml 的 ${apkLines.length} 条构建命令均保留 android-arm64。`);
    }
  }
}

// ---------- R4: AndroidManifest 不得把 minSdk 覆盖到 > 26 ----------
let manifestHits = 0;
(function walk(dir) {
  let entries;
  try {
    entries = fs.readdirSync(dir, { withFileTypes: true });
  } catch {
    return;
  }
  for (const e of entries) {
    const p = path.join(dir, e.name);
    if (e.isDirectory()) {
      walk(p);
      continue;
    }
    if (e.name !== "AndroidManifest.xml") continue;
    const txt = fs.readFileSync(p, "utf8");
    const m = txt.match(/android:minSdkVersion\s*=\s*"(\d+)"/);
    if (!m) continue;
    manifestHits++;
    const v = parseInt(m[1], 10);
    if (v > ANDROID8_API) {
      fail(`R4 ${path.relative(ROOT, p)}: android:minSdkVersion="${v}" > ${ANDROID8_API}，安卓8 无法安装。`);
    } else {
      notes.push(`R4 ${path.relative(ROOT, p)}: android:minSdkVersion="${v}"。`);
    }
  }
})(path.join(ROOT, "android"));
if (manifestHits === 0) notes.push("R4 未发现 AndroidManifest 的 minSdkVersion 覆盖（正常）。");

// ---------- 结论 ----------
for (const n of notes) console.log(`· ${n}`);
if (fails.length) {
  console.error(`\n❌ Android minSdk 守卫失败：${fails.length} 条`);
  for (const f of fails) console.error(`  - ${f}`);
  process.exit(1);
}
console.log("\n✅ Android minSdk 守卫通过：minSdk 显式锁定 ≤ 26，android-arm64 构建保留。");
