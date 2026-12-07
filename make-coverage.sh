#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

SERVER="${SERVER:-demo}"
TOOLS="${JAVA_COVER_TOOLS:-$HOME/代码/goland/utest_cli/tools/java-coverage}"
OUTPUT="target/coverage-pack"

if [ ! -f "$TOOLS/java_cover_pack.sh" ]; then
  echo "找不到制包脚本：$TOOLS/java_cover_pack.sh" >&2
  echo "请设置 JAVA_COVER_TOOLS 指向 utest_cli/tools/java-coverage" >&2
  exit 1
fi
if [ ! -d "$ROOT/.git" ]; then
  echo '当前目录不是 git 仓库，无法关联源码 commit' >&2
  exit 1
fi
if ! git diff --quiet HEAD -- '*.java'; then
  echo '存在未提交的 Java 修改，请先提交再打包' >&2
  exit 1
fi
if [ -n "$(git ls-files --others --exclude-standard -- '*.java')" ]; then
  echo '存在未跟踪的 Java 文件，请先提交再打包' >&2
  exit 1
fi

echo '== 1/3 构建业务 JAR =='
bash "$ROOT/build.sh"

echo '== 2/3 准备采集 agent =='
AGENT_DIR="$TOOLS/java-agent/target"
JACOCO_AGENT_JAR="${JACOCO_AGENT_JAR:-$AGENT_DIR/jacocoagent.jar}"
UTEST_COVER_AGENT_JAR="${UTEST_COVER_AGENT_JAR:-$AGENT_DIR/utest-coverage-agent.jar}"
if [ ! -f "$JACOCO_AGENT_JAR" ] || [ ! -f "$UTEST_COVER_AGENT_JAR" ]; then
  if ! command -v mvn >/dev/null 2>&1; then
    echo '缺少 agent JAR 且本机没有 mvn；请先执行 brew install maven，或设置 JACOCO_AGENT_JAR / UTEST_COVER_AGENT_JAR' >&2
    exit 1
  fi
  mvn -B -f "$TOOLS/java-agent/pom.xml" package
  JACOCO_AGENT_JAR="$AGENT_DIR/jacocoagent.jar"
  UTEST_COVER_AGENT_JAR="$AGENT_DIR/utest-coverage-agent.jar"
fi

echo '== 3/3 制作插桩包 =='
JAVA_APP_JAR=target/demo.jar \
SERVER="$SERVER" \
COVER_OUTPUT_DIR="$OUTPUT" \
JACOCO_AGENT_JAR="$JACOCO_AGENT_JAR" \
UTEST_COVER_AGENT_JAR="$UTEST_COVER_AGENT_JAR" \
bash "$TOOLS/java_cover_pack.sh" true

TGZ="$OUTPUT/$SERVER.tgz"
echo
echo "完成：$ROOT/$TGZ"
echo "部署：tar -xzf $SERVER.tgz -C /opt/$SERVER && /opt/$SERVER/script/java_cover_start.sh"
