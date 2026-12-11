#!/bin/bash
# Windows testlerini Mac'ten tek komutla sanal makinede (VMware Fusion, Windows 11 ARM64) çalıştırır:
# kaynakları kopyalar → ortak test sunucusunu VMware ağında açar → dotnet test (ARM64) → sonuçları Mac'e getirir.
#
#   scripts/win-test.sh                         → bütün Windows testleri
#   scripts/win-test.sh BridgeTests             → yalnızca adında "BridgeTests" geçenler
#   scripts/win-test.sh --coverage              → ayrıca kod kapsamı (coverlet, Cobertura XML)
#   scripts/win-test.sh --no-server             → ortak sunucu testleri atlanır (sunucu açılmaz)
#
# Sonuçlar: dist/test-results/windows-<zaman>/ (TRX; --coverage ile coverage.cobertura.xml). Çıkış kodu dotnet test'in.
#
# Kaynaklar git yerine Windows/scripts/vm-sync.sh ile kopyalanır (paylaşılan klasör yok; kaydedilmemiş değişiklikler de
# denenir). Sanal makinede .NET 10 SDK (C:\kd\dotnet) ve Windows\dist\tools-arm64 (bundle-tools.ps1) hazır olmalı.
# Yalnızca ARM64: x64 test çalıştırıcısı x64 .NET ister; gerçek x64 doğrulaması GitHub Actions'ta (.github/workflows).
set -uo pipefail
cd "$(dirname "$0")/.."

FILTER=""
COVERAGE=0
SERVER=1
for arg in "$@"; do
    case "$arg" in
    --coverage) COVERAGE=1 ;;
    --no-server) SERVER=0 ;;
    -h|--help) sed -n '2,14p' "$0"; exit 0 ;;
    -*) echo "✗ Bilinmeyen seçenek: $arg" >&2; exit 2 ;;
    *) FILTER="$arg" ;;
    esac
done

SYNC=Windows/scripts/vm-sync.sh
PORT="${KD_TEST_PORT:-47700}"
STAMP="$(date +%Y%m%d-%H%M%S)"
RESULTS="dist/test-results/windows-$STAMP"
REMOTE_RESULTS='C:\kd\test-results'
SERVER_PID=""

cleanup() { [[ -n "$SERVER_PID" ]] && kill "$SERVER_PID" 2>/dev/null; }
trap cleanup EXIT

server_env='$env:KD_TEST_SERVER = $null'
if [[ $SERVER == 1 ]]; then
    # Mac'in VMware NAT ağındaki adresi (sanal makineden görünen): vmnet8 alt ağının .1'i.
    subnet="$(sed -nE 's/^subnet ([0-9.]+) netmask.*/\1/p' "/Library/Preferences/VMware Fusion/vmnet8/dhcpd.conf" 2>/dev/null | head -1)"
    [[ -n "$subnet" ]] || { echo "✗ VMware ağı (vmnet8) bulunamadı; --no-server ile sunucusuz çalıştırın" >&2; exit 1; }
    HOST="${KD_TEST_HOST:-${subnet%.*}.1}"
    # Sunucu yalnızca VMware ağ arayüzünde dinler; betik bitince kapanır.
    python3 Tests/Server/kdtest_server.py --host "$HOST" --port "$PORT" >/dev/null 2>&1 &
    SERVER_PID=$!
    for _ in $(seq 50); do
        curl -fs -o /dev/null "http://$HOST:$PORT/" 2>/dev/null && break
        kill -0 "$SERVER_PID" 2>/dev/null || { echo "✗ Test sunucusu açılamadı ($HOST:$PORT)" >&2; exit 1; }
        sleep 0.2
    done
    echo "→ Ortak test sunucusu: http://$HOST:$PORT"
    server_env="\$env:KD_TEST_SERVER = 'http://$HOST:$PORT'"
fi

test_args="--nologo -p:Platform=ARM64 --logger 'trx;LogFileName=windows.trx' --results-directory '$REMOTE_RESULTS'"
[[ -n "$FILTER" ]] && test_args+=" --filter 'DisplayName~$FILTER'"
# Mantık katmanı test derlemesinin içinde derleniyor; coverlet test derlemesini varsayılan olarak saymaz.
[[ $COVERAGE == 1 ]] && test_args+=" --collect 'XPlat Code Coverage' -- DataCollectionRunSettings.DataCollectors.DataCollector.Configuration.IncludeTestAssembly=true"

command="\$t = 'C:\\kd\\src\\Windows\\dist\\tools-arm64'
if (-not (Test-Path \"\$t\\aria2c.exe\")) { Write-Error 'Windows\\dist\\tools-arm64 yok: önce bundle-tools.ps1 -Arch arm64' }
\$env:PATH = \"\$t;\$t\\yt-dlp;\$t\\ffmpeg;\" + \$env:PATH
$server_env
Remove-Item -Recurse -Force '$REMOTE_RESULTS' -ErrorAction SilentlyContinue
Set-Location Tests\\Windows
dotnet test KDDownloadManager.Tests.csproj $test_args"

echo "→ Kaynaklar sanal makineye kopyalanıyor, testler çalışıyor…"
"$SYNC" "$command" 2>&1 | grep -E --line-buffered '^\s+Failed |error |Passed!|Failed!|^\s*(Total tests|Passed|Failed|Skipped): |Assert\.|Expected:|Actual:' \
    | grep -v --line-buffered '^\[xUnit'
status=${PIPESTATUS[0]}

echo "→ Sonuçlar alınıyor: $RESULTS"
mkdir -p "$RESULTS"
"$SYNC" --pull "$REMOTE_RESULTS\\windows.trx" "$RESULTS/" 2>/dev/null || echo "  (TRX alınamadı)"
if [[ $COVERAGE == 1 ]]; then
    coverage="$("$SYNC" --run "(Get-ChildItem '$REMOTE_RESULTS' -Recurse -Filter coverage.cobertura.xml | Select-Object -First 1).FullName" 2>/dev/null | tr -d '\r')"
    [[ -n "$coverage" ]] && "$SYNC" --pull "$coverage" "$RESULTS/" 2>/dev/null
fi

if [[ -f "$RESULTS/windows.trx" ]]; then
    python3 - "$RESULTS/windows.trx" <<'EOF'
import sys, xml.etree.ElementTree as ET
ns = {"t": "http://microsoft.com/schemas/VisualStudio/TeamTest/2010"}
root = ET.parse(sys.argv[1]).getroot()
c = root.find(".//t:ResultSummary/t:Counters", ns).attrib
print(f"✓ Windows (ARM64): {c['passed']} geçti, {c['failed']} başarısız, {int(c['total']) - int(c['executed'])} atlandı / {c['total']}")
for r in root.iterfind(".//t:UnitTestResult[@outcome='Failed']", ns):
    print("  ✘", r.get("testName"))
EOF
fi
if [[ -f "$RESULTS/coverage.cobertura.xml" ]]; then
    rate="$(sed -nE 's/.*<coverage line-rate="([0-9.]+)".*/\1/p' "$RESULTS/coverage.cobertura.xml" | head -1)"
    [[ -n "$rate" ]] && echo "  Satır kapsamı: $(python3 -c "print(f'{float($rate)*100:.1f}'.replace('.', ','))") %"
fi
exit "$status"
