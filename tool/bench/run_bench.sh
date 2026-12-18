#!/usr/bin/env bash
# 基准运行包装（PF-2）：确保依赖可离线解析后，用 Dart 执行指定 bench 脚本。
#
# 用法：
#   bash tool/bench/run_bench.sh <bench_file.dart> [args...]
#   bash tool/bench/run_bench.sh --analyze          # 供 fast.toml [checks].build
#   bash tool/bench/run_bench.sh --test [args...]   # 供 fast.toml [checks].test
#
# 说明：
# - 仓库位置由脚本自身路径推导，不写死绝对路径（fast-anything 私有副本内可直接跑）；
# - 优先用环境变量 DART_BIN / FLUTTER_BIN，其次 PATH，最后回退 /opt/flutter/bin（230 环境）；
# - 私有副本没有 .dart_tool/package_config.json 时自动离线 pub get；
# - pub get / analyze 的噪声输出重定向到 stderr，避免污染 stdout 的确定性校验值；
# - root 用户下 Flutter 工具会打印告警，pub get / test 统一带 CI=true 抑制。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"

resolve_dart() {
  if [[ -n "${DART_BIN:-}" && -x "${DART_BIN}" ]]; then
    echo "$DART_BIN"
    return
  fi
  if command -v dart >/dev/null 2>&1; then
    command -v dart
    return
  fi
  if [[ -x /opt/flutter/bin/dart ]]; then
    echo /opt/flutter/bin/dart
    return
  fi
  echo "run_bench: dart not found (set DART_BIN)" >&2
  exit 127
}

resolve_flutter() {
  if [[ -n "${FLUTTER_BIN:-}" && -x "${FLUTTER_BIN}" ]]; then
    echo "$FLUTTER_BIN"
    return
  fi
  if command -v flutter >/dev/null 2>&1; then
    command -v flutter
    return
  fi
  if [[ -x /opt/flutter/bin/flutter ]]; then
    echo /opt/flutter/bin/flutter
    return
  fi
  echo "run_bench: flutter not found (set FLUTTER_BIN)" >&2
  exit 127
}

DART="$(resolve_dart)"

ensure_packages() {
  if [[ ! -f .dart_tool/package_config.json ]]; then
    echo "run_bench: resolving packages offline (flutter pub get --offline)" >&2
    CI="${CI:-true}" "$(resolve_flutter)" pub get --offline >&2
  fi
}

MODE="${1:-}"
case "$MODE" in
  --analyze)
    ensure_packages
    exec "$DART" analyze tool/bench
    ;;
  --test)
    shift
    ensure_packages
    exec env CI=true "$(resolve_flutter)" test --no-pub "$@"
    ;;
  "")
    echo "usage: run_bench.sh <bench_file.dart> [args...] | --analyze | --test [args...]" >&2
    exit 64
    ;;
esac

BENCH="$1"
shift
ensure_packages
exec "$DART" "tool/bench/$BENCH" "$@"
