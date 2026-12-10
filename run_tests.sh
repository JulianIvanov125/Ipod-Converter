#!/bin/bash
# Юнит-тесты общей логики (Swift Testing). На Mac без Xcode: SDK 26 из Command Line Tools (как в build.sh)
# и явный путь к плагину макросов Testing — без него тесты исполняемого таргета не собираются.
# Отдельная папка сборки — не мешает ./build.sh.
set -euo pipefail
cd "$(dirname "$0")"
EXTRA=()
if [ ! -d /Applications/Xcode.app ]; then
    SDK=$(ls -d /Library/Developer/CommandLineTools/SDKs/MacOSX26*.sdk 2>/dev/null | sort -V | tail -1 || true)
    [ -n "$SDK" ] && export SDKROOT="$SDK"
    PLUGINS=/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
    [ -d "$PLUGINS" ] && EXTRA=(-Xswiftc -plugin-path -Xswiftc "$PLUGINS")
fi
swift test --scratch-path .build/tests ${EXTRA[@]+"${EXTRA[@]}"} "$@"
