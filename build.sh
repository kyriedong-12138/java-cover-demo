#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ -n "${JAVA_HOME:-}" ] && [ -x "$JAVA_HOME/bin/javac" ]; then
  JAVAC="$JAVA_HOME/bin/javac"
  JAR="$JAVA_HOME/bin/jar"
else
  JAVAC="$(command -v javac || true)"
  JAR="$(command -v jar || true)"
fi
if [ -z "$JAVAC" ] || [ -z "$JAR" ]; then
  echo '构建需要 JDK21 或更高版本' >&2
  exit 1
fi

mkdir -p "$ROOT/target"
work="$(mktemp -d "$ROOT/target/.build.XXXXXX")"
trap 'rm -rf -- "$work"' EXIT
mkdir "$work/classes"
RELEASE="${JAVA_RELEASE:-8}"
echo "编译目标：Java ${RELEASE}（可用 JAVA_RELEASE 覆盖）"
"$JAVAC" --release "$RELEASE" -Xlint:-options -g -encoding UTF-8 -d "$work/classes" "$ROOT"/src/main/java/demo/*.java
"$JAR" cfe "$work/demo.jar" demo.App -C "$work/classes" .
rm -rf "$ROOT/target/classes"
mv "$work/classes" "$ROOT/target/classes"
mv "$work/demo.jar" "$ROOT/target/demo.jar"
echo "可执行 JAR：$ROOT/target/demo.jar"
echo "启动命令：java -jar $ROOT/target/demo.jar 8080"
