#!/bin/bash
# Runs every automated test: Swift unit tests, protocol tests against a real Mac test instance, Android unit tests.
#   tests/run.sh            everything
#   tests/run.sh mac|proto|android
# The Mac test instance uses its own port, no Bonjour advertising, an in-memory cache and a separate preferences
# domain, so it can run next to the real app and never touches your paired phone. (The clipboard test saves and restores
# your clipboard; the file test writes and deletes one file in ~/Downloads/Parity.)
set -u
cd "$(dirname "$0")/.."
ROOT=$PWD
SDK=/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk
WHAT=${1:-all}
FAILED=0
step() { printf '\n\033[1m== %s ==\033[0m\n' "$1"; }

if [[ $WHAT == all || $WHAT == mac ]]; then
  step "Mac unit tests (Swift Testing)"
  # On this machine's Command Line Tools the Swift Testing macro plugin sometimes fails to load on a build, then works on the
  # next attempt. That is a toolchain flake, not a test failure, so retry the build a few times.
  OK=0
  for attempt in 1 2 3 4 5; do
    if (cd mac && swift test --sdk "$SDK" > "$ROOT/tests/.swift-test.log" 2>&1); then OK=1; break; fi
    grep -q "plugin for module 'TestingMacros' not found" "$ROOT/tests/.swift-test.log" || break   # a real failure: don't retry
  done
  sed -E 's/\x1b\[[0-9;]*m//g' "$ROOT/tests/.swift-test.log" | grep -E "✘|Test run with|Issue recorded|error:" | grep -v warning | head -20
  [[ $OK == 1 ]] || { echo "FAILED: Mac unit tests"; FAILED=1; }
fi

if [[ $WHAT == all || $WHAT == proto ]]; then
  step "Protocol tests against the Mac app"
  (cd mac && ./build.sh >/dev/null 2>&1) || { echo "FAILED: Mac build"; exit 1; }
  BIN=$ROOT/mac/.build/release/Parity
  run_mode() {   # mode port
    local mode=$1 port=$2
    PARITY_PORT=$port PARITY_NO_BONJOUR=1 PARITY_DB=:memory: PARITY_CODE=424242 \
      PARITY_QR=0123456789abcdef0123456789abcdef "$BIN" >/dev/null 2>&1 &
    local pid=$!
    for _ in $(seq 1 50); do nc -z 127.0.0.1 "$port" 2>/dev/null && break; sleep 0.2; done
    PORT=$port MODE=$mode CODE=424242 TOKEN=0123456789abcdef0123456789abcdef node tests/protocol.test.mjs || FAILED=1
    kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
  }
  run_mode code 18788
  run_mode qr 18789
fi

if [[ $WHAT == all || $WHAT == android ]]; then
  step "Android unit tests"
  export JAVA_HOME="${JAVA_HOME:-/Applications/Android Studio.app/Contents/jbr/Contents/Home}"
  (cd android && ./gradlew testDebugUnitTest -q >/dev/null 2>&1) && \
    grep -ho 'tests="[0-9]*" skipped="[0-9]*" failures="[0-9]*"' android/app/build/test-results/testDebugUnitTest/*.xml || { echo "FAILED: Android unit tests"; FAILED=1; }
fi

echo; [[ $FAILED == 0 ]] && echo "ALL TESTS PASSED" || echo "SOME TESTS FAILED"
exit $FAILED
