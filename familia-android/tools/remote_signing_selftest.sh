#!/usr/bin/env bash
# Runs RemoteSigning (familia-android) on a plain JVM against the test vectors of docs/REMOTE_ORDERS.md.
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
BREW="$(brew --prefix 2>/dev/null || echo /opt/homebrew)"
if [ -d "$BREW/opt/openjdk/libexec/openjdk.jdk/Contents/Home" ]; then
  export JAVA_HOME="$BREW/opt/openjdk/libexec/openjdk.jdk/Contents/Home"
  export PATH="$JAVA_HOME/bin:$PATH"
fi
SRC="$(find "$HERE/src" -name RemoteSigning.java)"
OUT="$HERE/build/remote-selftest"
rm -rf "$OUT" && mkdir -p "$OUT"
javac -encoding UTF-8 --release 11 -d "$OUT" "$SRC" "$HERE/tools/RemoteSigningSelfTest.java"
java -cp "$OUT" "$(sed -n 's/^package \(.*\);/\1/p' "$SRC").RemoteSigningSelfTest"
