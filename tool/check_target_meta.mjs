#!/usr/bin/env node
// ==================== C1 守卫:客户端协议字面量 ====================
//
// 目标(§20.9.5 CMT-4):客户端 UI 里不允许再出现 'dlna' / 'airplay' / 'sendspin'
// 这类协议字面量 —— 标签、图标、排序、可组队、可遥控全部读服务端 `meta`
// (PlayerTargetMeta)。唯一允许放 fallback 表的地方是
// `lib/data/models/peer_target_meta.dart`(旧服务端兜底)。
//
// 扫描范围:`lib/features/player/**/*.dart` + `lib/data/models/peer.dart`。
// 结构性 `kind == 'group'` / `kind == 'local'` 允许保留(容器/身份,不是协议)。
//
// 负例:`node tool/check_target_meta.mjs --negtest` 会临时造一个含 'airplay'
// 的 fixture 目录并断言扫描器判红;真实仓库仍须判绿,否则整体失败。
import { readFileSync, readdirSync, statSync, mkdtempSync, mkdirSync, writeFileSync, rmSync } from "node:fs";
import { join, dirname, resolve, relative } from "node:path";
import { fileURLToPath } from "node:url";
import { tmpdir } from "node:os";

const REPO = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const SCOPES = ["lib/features/player", "lib/data/models/peer.dart"];
const ALLOWED_FILE_SUFFIX = join("lib", "data", "models", "peer_target_meta.dart");
const PROTOCOL_LITERAL = /(['"])(airplay|dlna|sendspin)\1/;
const COMMENT = /(^\s*\/\/.*$)|(^\s*\*.*$)|(^\s*\/\*[\s\S]*?\*\/)/gm;

function listDart(dir) {
  const out = [];
  let entries = [];
  try {
    entries = readdirSync(dir);
  } catch {
    return out;
  }
  for (const name of entries) {
    const full = join(dir, name);
    const st = statSync(full);
    if (st.isDirectory()) out.push(...listDart(full));
    else if (name.endsWith(".dart")) out.push(full);
  }
  return out;
}

export function scan(root) {
  const files = [];
  for (const scope of SCOPES) {
    const full = join(root, scope);
    try {
      const st = statSync(full);
      if (st.isDirectory()) files.push(...listDart(full));
      else files.push(full);
    } catch {
      // 文件不存在(例如精简检出)时跳过
    }
  }
  const violations = [];
  for (const file of files) {
    const rel = relative(root, file).split("\\").join("/");
    if (rel.endsWith(ALLOWED_FILE_SUFFIX.split("\\").join("/"))) continue;
    const raw = readFileSync(file, "utf8");
    const text = raw.replace(COMMENT, "");
    text.split(/\r?\n/).forEach((line, i) => {
      if (PROTOCOL_LITERAL.test(line)) {
        violations.push(`${rel}:${i + 1}: ${line.trim()}`);
      }
    });
  }
  return violations;
}

function report(violations, label) {
  if (violations.length === 0) {
    console.log(`[check_target_meta] ${label}: PASS`);
    return true;
  }
  console.error(`[check_target_meta] ${label}: FAIL —— 发现协议字面量,请改读 meta:`);
  for (const v of violations) console.error(`  - ${v}`);
  return false;
}

if (process.argv.includes("--negtest")) {
  const dir = mkdtempSync(join(tmpdir(), "mf-meta-neg-"));
  let negOk = false;
  try {
    mkdirSync(join(dir, "lib", "features", "player"), { recursive: true });
    mkdirSync(join(dir, "lib", "data", "models"), { recursive: true });
    writeFileSync(join(dir, "lib", "features", "player", "bad.dart"), "const bad = 'airplay';\n");
    writeFileSync(join(dir, "lib", "data", "models", "peer.dart"), "// clean\n");
    const neg = scan(dir);
    negOk = neg.length > 0;
    console.log(
      negOk
        ? "[check_target_meta] 负例(应判红): PASS"
        : "[check_target_meta] 负例(应判红): FAIL —— 扫描器漏报,守卫不可信",
    );
    for (const v of neg) console.log(`  - ${v}`);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
  const real = report(scan(REPO), "真实仓库(应判绿)");
  process.exit(negOk && real ? 0 : 1);
}

const violations = scan(REPO);
process.exit(report(violations, "客户端播放端") ? 0 : 1);
