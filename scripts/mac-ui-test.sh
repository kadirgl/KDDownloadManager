#!/bin/bash
# Mac arayüz testleri (XCUITest, Tests/MacUI): uygulamanın ayrı kimlikli Debug kopyasını hazırlar
# (scripts/ui-test-app.sh), ortak test sunucusunu 127.0.0.1'de açar, xcodebuild test çalıştırır.
#
#   scripts/mac-ui-test.sh                       → üç akış (başlat, duraklat/devam, iptal)
#   scripts/mac-ui-test.sh testCancelFromRow     → yalnızca biri
#
# Sonuç: dist/test-results/mac-ui-<zaman>.xcresult. Kurulu uygulamaya ve gerçek listeye dokunulmaz.
# İlk çalıştırmada macOS, test çalıştırıcısının bilgisayarı denetlemesi için izin ister (Gizlilik ve Güvenlik ›
# Erişilebilirlik / "UI otomasyonu"); bu izni kullanıcı verir.
set -uo pipefail
cd "$(dirname "$0")/.."

ONLY="${1:-}"
PORT="${KD_TEST_PORT:-47700}"
STAMP="$(date +%Y%m%d-%H%M%S)"
RESULT="dist/test-results/mac-ui-$STAMP.xcresult"
mkdir -p dist/test-results

APP="$(scripts/ui-test-app.sh)" || { echo "✗ Test kopyası hazırlanamadı" >&2; exit 1; }

# Test çalıştırıcısı korumalı alanda: yazamıyor, okuyabiliyor. Her testin klasörleri burada önceden açılır
# (AppSession.swift'teki KD_UI_ROOT açıklaması), sonunda silinir.
RUN="$PWD/dist/ui-test/run-$STAMP"
for test in $(grep -o 'func test[A-Za-z0-9]*' Tests/MacUI/Sources/*.swift | sed 's/.*func //'); do
    mkdir -p "$RUN/$test/dl" "$RUN/$test/support"
done

python3 Tests/Server/kdtest_server.py --host 127.0.0.1 --port "$PORT" >/dev/null 2>&1 &
SERVER_PID=$!
trap 'kill "$SERVER_PID" 2>/dev/null; [[ -n "${KD_KEEP:-}" ]] || rm -rf "$RUN"' EXIT
for _ in $(seq 50); do curl -fs -o /dev/null "http://127.0.0.1:$PORT/" && break; sleep 0.2; done

args=(test -project Tests/MacUI/KDDownloadManagerUITests.xcodeproj -scheme KDDownloadManagerUITests
      -destination "platform=macOS,arch=arm64" -derivedDataPath dist/ui-test/DerivedData -resultBundlePath "$RESULT")
[[ -n "$ONLY" ]] && args+=("-only-testing:KDDownloadManagerUITests/FlowTests/$ONLY")

echo "→ XCUITest ($APP)"
TEST_RUNNER_KD_UI_APP="$APP" TEST_RUNNER_KD_UI_ROOT="$RUN" TEST_RUNNER_KD_TEST_SERVER="http://127.0.0.1:$PORT" xcodebuild "${args[@]}" 2>&1 \
    | grep -E --line-buffered "Test Case .* (passed|failed)|error:|Executed|TEST (SUCCEEDED|FAILED)|olmadı"
status=${PIPESTATUS[0]}
echo "  Sonuç: $RESULT"
exit "$status"
