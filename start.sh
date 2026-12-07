#!/usr/bin/env bash
# 解压并启停插桩包。
#   bash start.sh [tgz]        解压并后台启动（默认取当前目录的 *.tgz）
#   bash start.sh status       查看运行状态
#   bash start.sh stop         停止服务
# 可用变量：APP_PORT（默认 8080）、COVER_PORT（默认 19876）、APP_HOME（默认 ./app）
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_HOME="${APP_HOME:-$ROOT/app}"
APP_PORT="${APP_PORT:-8080}"
COVER_PORT="${COVER_PORT:-19876}"
PID_FILE="$APP_HOME/app.pid"
LOG_FILE="$APP_HOME/app.log"

usage() { sed -n '2,8p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }

running_pid() {
  [ -f "$PID_FILE" ] || return 1
  local pid
  pid="$(cat "$PID_FILE" 2>/dev/null || true)"
  case "$pid" in ''|*[!0-9]*) return 1 ;; esac
  kill -0 "$pid" 2>/dev/null || return 1
  printf '%s' "$pid"
}

probe() {
  local url="$1"
  command -v curl >/dev/null 2>&1 || return 2
  curl -fsS --max-time 2 "$url" 2>/dev/null
}

do_start() {
  local tgz="${1:-}"
  if [ -z "$tgz" ]; then
    tgz="$(find "$ROOT" -maxdepth 1 -name '*.tgz' -type f | sort | head -n 1)"
    [ -n "$tgz" ] || { echo "当前目录没有 .tgz，请指定：bash start.sh <package.tgz>" >&2; exit 1; }
  fi
  [ -f "$tgz" ] || { echo "找不到安装包：$tgz" >&2; exit 1; }

  if pid="$(running_pid)"; then
    echo "服务已在运行，PID=${pid}；如需重启先执行 bash start.sh stop" >&2
    exit 1
  fi

  command -v java >/dev/null 2>&1 || { echo '未找到 java，请先安装 JDK（8 及以上）' >&2; exit 1; }

  echo "== 解压 $tgz =="
  mkdir -p "$APP_HOME"
  tar -xzf "$tgz" -C "$APP_HOME"
  [ -f "$APP_HOME/bin/app.jar" ] || { echo "包内容不完整，缺少 bin/app.jar" >&2; exit 1; }

  echo "== 启动（业务端口 ${APP_PORT}，采集端口 ${COVER_PORT}）=="
  (
    cd "$APP_HOME"
    PORT="$APP_PORT" UTEST_COVER_PORT="$COVER_PORT" UTEST_COVER_BIND=0.0.0.0 \
      nohup bash "$APP_HOME/script/java_cover_start.sh" >"$LOG_FILE" 2>&1 &
    echo $! >"$PID_FILE"
  )
  local pid
  pid="$(cat "$PID_FILE")"

  for _ in $(seq 1 40); do
    if ! kill -0 "$pid" 2>/dev/null; then
      echo '启动失败，最后 40 行日志：' >&2
      tail -n 40 "$LOG_FILE" >&2 || true
      rm -f "$PID_FILE"
      exit 1
    fi
    if [ "$(probe "http://127.0.0.1:${APP_PORT}/health" || true)" = "ok" ]; then
      break
    fi
    sleep 0.5
  done

  if [ "$(probe "http://127.0.0.1:${APP_PORT}/health" || true)" != "ok" ]; then
    echo "服务进程在，但 /health 未就绪，请查看 $LOG_FILE" >&2
    exit 1
  fi

  echo
  echo "已启动 PID=${pid}"
  echo "  业务健康检查： http://127.0.0.1:${APP_PORT}/health"
  echo "  覆盖率能力：   http://127.0.0.1:${COVER_PORT}/cover/capabilities"
  echo "  采集导出：     curl -X POST http://127.0.0.1:${COVER_PORT}/cover/dump -o dump.tar.gz"
  echo "  日志：         $LOG_FILE"
}

do_status() {
  if pid="$(running_pid)"; then
    echo "运行中 PID=${pid}"
    echo "  /health: $(probe "http://127.0.0.1:${APP_PORT}/health" || echo '无响应')"
    echo "  /cover/capabilities: $(probe "http://127.0.0.1:${COVER_PORT}/cover/capabilities" || echo '无响应')"
  else
    echo '未运行'
    exit 1
  fi
}

do_stop() {
  if ! pid="$(running_pid)"; then
    echo '未运行'
    rm -f "$PID_FILE"
    return 0
  fi
  echo "停止 PID=${pid}"
  kill "$pid" 2>/dev/null || true
  for _ in $(seq 1 30); do
    kill -0 "$pid" 2>/dev/null || break
    sleep 0.5
  done
  if kill -0 "$pid" 2>/dev/null; then
    echo '进程未退出，强制结束'
    kill -9 "$pid" 2>/dev/null || true
  fi
  rm -f "$PID_FILE"
  echo '已停止'
}

case "${1:-}" in
  ''|start) do_start "${2:-}" ;;
  status) do_status ;;
  stop) do_stop ;;
  -h|--help|help) usage ;;
  *) echo "未知参数：$1" >&2; usage; exit 1 ;;
esac
