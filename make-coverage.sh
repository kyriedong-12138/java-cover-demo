#!/usr/bin/env bash
# 一键制作 Java 插桩包：构建业务 JAR -> 准备 agent -> 打出可部署 tgz。
# 可覆盖的变量：
#   SERVER            服务名，默认取仓库目录名（决定包名和 manifest serviceName）
#   BUILD_CMD         业务构建命令，默认优先 mvn/mvnw，其次 build.sh
#   APP_JAR           构建产物 JAR，默认在 target/ 下自动挑选可执行 JAR
#   SKIP_BUILD=1      跳过业务构建，直接使用已有 JAR
#   COVER_MODULES_JSON 多模块 class/source 目录，单模块无需设置
#   JAVA_COVER_TOOLS  插桩工具目录，默认 $HOME/代码/goland/utest_cli/tools/java-coverage
#   JACOCO_AGENT_JAR / UTEST_COVER_AGENT_JAR 已构建好的 agent，缺省用工具目录缓存或 mvn 构建
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

TOOLS="${JAVA_COVER_TOOLS:-$HOME/代码/goland/utest_cli/tools/java-coverage}"
OUTPUT="${COVER_OUTPUT_DIR:-target/coverage-pack}"

if [ -z "${SERVER:-}" ]; then
  SERVER="$(printf '%s' "$(basename "$ROOT")" | tr -c 'A-Za-z0-9_.-' '-')"
fi
case "$SERVER" in
  ''|.|..|*[!A-Za-z0-9_.-]*) echo "SERVER 不合法：$SERVER" >&2; exit 1 ;;
esac

[ -f "$TOOLS/java_cover_pack.sh" ] || {
  echo "找不到制包工具：$TOOLS/java_cover_pack.sh" >&2
  echo '请设置 JAVA_COVER_TOOLS 指向 utest_cli/tools/java-coverage' >&2
  exit 1
}
[ -d "$ROOT/.git" ] || { echo '当前目录不是 git 仓库，无法关联源码 commit' >&2; exit 1; }
if ! git diff --quiet HEAD -- '*.java'; then
  echo '存在未提交的 Java 修改，请先提交再打包' >&2; exit 1
fi
if [ -n "$(git ls-files --others --exclude-standard -- '*.java')" ]; then
  echo '存在未跟踪的 Java 文件，请先提交再打包' >&2; exit 1
fi

build_command() {
  if [ -n "${BUILD_CMD:-}" ]; then
    printf '%s' "$BUILD_CMD"; return
  fi
  if [ -x "$ROOT/mvnw" ]; then
    printf '%s' "./mvnw -B clean package"; return
  fi
  if [ -f "$ROOT/pom.xml" ]; then
    command -v mvn >/dev/null 2>&1 || {
      echo '项目使用 Maven 但本机没有 mvn，请先安装 Maven 或改用 BUILD_CMD' >&2; exit 1
    }
    printf '%s' "mvn -B clean package"; return
  fi
  if [ -f "$ROOT/build.sh" ]; then
    printf '%s' "bash ./build.sh"; return
  fi
  echo '未找到 pom.xml / build.sh，请用 BUILD_CMD 指定构建命令' >&2; exit 1
}

has_main_class() {
  python3 - "$1" <<'PY'
import sys, zipfile
try:
    with zipfile.ZipFile(sys.argv[1]) as jar:
        manifest = jar.read("META-INF/MANIFEST.MF").decode("utf-8", "replace")
except Exception:
    sys.exit(1)
sys.exit(0 if "Main-Class:" in manifest else 1)
PY
}

detect_app_jar() {
  local candidates=() jar
  while IFS= read -r jar; do
    case "$jar" in
      *-sources.jar|*-javadoc.jar|*.original) continue ;;
    esac
    candidates+=("$jar")
  done < <(find "$ROOT" -maxdepth 4 -path '*/target/*.jar' -type f 2>/dev/null | sort)
  if [ "${#candidates[@]}" -eq 0 ]; then
    echo '未找到构建产物 target/*.jar，请检查构建命令或显式设置 APP_JAR' >&2; exit 1
  fi
  for jar in "${candidates[@]}"; do
    if has_main_class "$jar"; then
      printf '%s' "${jar#"$ROOT"/}"; return
    fi
  done
  echo 'target 下没有带 Main-Class 的可执行 JAR，请先打成可执行 JAR 或用 APP_JAR 指定' >&2
  printf '候选：%s\n' "${candidates[*]}" >&2
  exit 1
}

echo "== 1/3 构建业务 JAR（SERVER=${SERVER}）=="
if [ "${SKIP_BUILD:-0}" = "1" ]; then
  echo '已跳过构建'
else
  CMD="$(build_command)"
  echo "执行：$CMD"
  ( cd "$ROOT" && eval "$CMD" )
fi
APP_JAR="${APP_JAR:-$(detect_app_jar)}"
APP_JAR="${APP_JAR#"$ROOT"/}"
[ -f "$ROOT/$APP_JAR" ] || { echo "APP_JAR 不存在：$APP_JAR" >&2; exit 1; }
echo "业务 JAR：$APP_JAR"

echo '== 2/3 准备采集 agent =='
AGENT_DIR="$TOOLS/java-agent/target"
JACOCO_AGENT_JAR="${JACOCO_AGENT_JAR:-$AGENT_DIR/jacocoagent.jar}"
UTEST_COVER_AGENT_JAR="${UTEST_COVER_AGENT_JAR:-$AGENT_DIR/utest-coverage-agent.jar}"

agent_valid() {
  python3 - "$1" "$2" <<'PY_AGENT'
import sys, zipfile
kind, path = sys.argv[1], sys.argv[2]
try:
    with zipfile.ZipFile(path) as jar:
        manifest = jar.read("META-INF/MANIFEST.MF").decode("utf-8", "replace")
except Exception:
    sys.exit(1)
if kind == "jacoco":
    ok = "Premain-Class: org.jacoco.agent.rt." in manifest and "Implementation-Version:" in manifest
else:
    ok = "Premain-Class: com.tencent.utest.coverage.CoverageAgent" in manifest
sys.exit(0 if ok else 1)
PY_AGENT
}

if ! agent_valid jacoco "$JACOCO_AGENT_JAR" || ! agent_valid collector "$UTEST_COVER_AGENT_JAR"; then
  command -v mvn >/dev/null 2>&1 || {
    echo 'agent JAR 缺失或不完整且没有 mvn；请安装 Maven 或设置 JACOCO_AGENT_JAR / UTEST_COVER_AGENT_JAR' >&2; exit 1
  }
  echo 'agent JAR 缺失或不完整，重新构建'
  mvn -B -f "$TOOLS/java-agent/pom.xml" package
  JACOCO_AGENT_JAR="$AGENT_DIR/jacocoagent.jar"
  UTEST_COVER_AGENT_JAR="$AGENT_DIR/utest-coverage-agent.jar"
  if ! agent_valid jacoco "$JACOCO_AGENT_JAR" || ! agent_valid collector "$UTEST_COVER_AGENT_JAR"; then
    echo 'agent 构建后仍不完整，请检查 Maven 输出' >&2; exit 1
  fi
fi

echo '== 3/3 制作插桩包 =='
JAVA_APP_JAR="$APP_JAR" \
SERVER="$SERVER" \
COVER_OUTPUT_DIR="$OUTPUT" \
JACOCO_AGENT_JAR="$JACOCO_AGENT_JAR" \
UTEST_COVER_AGENT_JAR="$UTEST_COVER_AGENT_JAR" \
bash "$TOOLS/java_cover_pack.sh" true

TGZ="$OUTPUT/${SERVER}.tgz"
echo
echo "完成：$ROOT/$TGZ"
echo "部署：tar -xzf ${SERVER}.tgz -C /opt/${SERVER} && /opt/${SERVER}/script/java_cover_start.sh"
