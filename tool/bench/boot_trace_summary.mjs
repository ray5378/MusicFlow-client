#!/usr/bin/env node
/**
 * BOOT trace 汇总器（配合 lib/core/utils/boot_trace.dart）。
 *
 * 输入：客户端日志文件路径（或 `-` / 省略则读 stdin），例如：
 *   flutter run -d windows > boot.log 2>&1
 *   node tool/bench/boot_trace_summary.mjs boot.log
 *
 * 解析 `[BOOT] stage=<name> cost=<ms>ms` 行，按 `stage=main` 切分为多次冷启动，
 * 输出每次启动的阶段时间线与跨启动中位数（验收口径：3 次冷启动中位数）。
 * 零依赖，Node >= 18。
 */
import { readFileSync } from "node:fs";

const args = process.argv.slice(2);
const file = args.find((a) => !a.startsWith("-"));

let text = "";
try {
  if (!file || file === "-") {
    text = readFileSync(0, "utf8");
  } else {
    text = readFileSync(file, "utf8");
  }
} catch (e) {
  console.error(`boot_trace_summary: failed to read input: ${e.message}`);
  process.exit(1);
}

const BOOT_RE = /\[BOOT\]\s+stage=([A-Za-z0-9_]+)\s+cost=(\d+)ms/;
const samples = [];
for (const line of text.split(/\r?\n/)) {
  const m = BOOT_RE.exec(line);
  if (!m) continue;
  samples.push({ stage: m[1], cost: Number(m[2]) });
}

if (samples.length === 0) {
  console.error(
    "boot_trace_summary: no BOOT trace lines found (expects `[BOOT] stage=<name> cost=<ms>ms`)",
  );
  process.exit(1);
}

/** 按 stage=main 切分冷启动；没有 main 行时整段视为一次启动。 */
const runs = [];
let current = null;
for (const s of samples) {
  if (s.stage === "main" || current === null) {
    current = [];
    runs.push(current);
  }
  current.push(s);
}

const stageOrder = [];
const median = (values) => {
  const sorted = [...values].sort((a, b) => a - b);
  const mid = Math.floor(sorted.length / 2);
  return sorted.length % 2 === 1
    ? sorted[mid]
    : Math.round((sorted[mid - 1] + sorted[mid]) / 2);
};

const byStage = new Map();
for (const run of runs) {
  const seen = new Map();
  for (const s of run) {
    if (seen.has(s.stage)) continue;
    seen.set(s.stage, s.cost);
    if (!byStage.has(s.stage)) {
      byStage.set(s.stage, []);
      stageOrder.push(s.stage);
    }
    byStage.get(s.stage).push(s.cost);
  }
}

console.log(`runs=${runs.length}`);
for (let i = 0; i < runs.length; i++) {
  const parts = [];
  const seen = new Set();
  for (const s of runs[i]) {
    if (seen.has(s.stage)) continue;
    seen.add(s.stage);
    parts.push(`${s.stage}=${s.cost}ms`);
  }
  console.log(`run${i + 1} ${parts.join(" ")}`);
}
const med = stageOrder
  .map((stage) => `${stage}=${median(byStage.get(stage))}ms`)
  .join(" ");
console.log(`median(${runs.length} run${runs.length > 1 ? "s" : ""}) ${med}`);
