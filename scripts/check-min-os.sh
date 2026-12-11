#!/usr/bin/env bash
# Paketteki her Mach-O dosyasının (uygulama, aria2c, ffmpeg, qjs, yt-dlp ve kütüphaneleri) Info.plist'teki
# LSMinimumSystemVersion'dan yeni bir macOS istemediğini denetler.
#
# Neden: bundle-tools.sh araçları bu Mac'teki Homebrew'dan alıyor; Homebrew şişeleri makinenin kendi macOS
# sürümü için derleniyor. macOS 27'de paketlenen 1.10.x'te aria2c macOS 26, ffmpeg/ffprobe/qjs macOS 27
# istiyordu; uygulama 14.0 diyordu. Daha eski macOS'ta dyld bu dosyaları açmıyor, indirme başlamıyor
# (QA Faz 8, KDDM-M-004).
#
#   scripts/check-min-os.sh "dist/KD Download Manager.app"
set -euo pipefail
APP="${1:?Kullanım: check-min-os.sh <.app>}"
MIN="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$APP/Contents/Info.plist")"

# "14.0" < "26.0" gibi sürümleri karşılaştırır: $1 > $2 ise 0 döner.
newer() { [[ "$1" != "$2" && "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -1)" == "$1" ]]; }

bad=0; checked=0
while IFS= read -r -d '' file; do
    file -b "$file" | grep -q '^Mach-O' || continue
    checked=$((checked + 1))
    # Yeni ikililer LC_BUILD_VERSION (minos), eskiler LC_VERSION_MIN_MACOSX (version) taşır.
    need="$(otool -l "$file" | awk '/LC_BUILD_VERSION|LC_VERSION_MIN_MACOSX/ {f=1} f && ($1=="minos" || $1=="version") {print $2; exit}')"
    [[ -n "$need" ]] || continue
    if newer "$need" "$MIN"; then
        echo "✗ macOS $need istiyor: ${file#"$APP/"}" >&2
        bad=$((bad + 1))
    fi
done < <(find "$APP/Contents" -type f -print0)

if (( bad > 0 )); then
    echo "✗ $bad dosya LSMinimumSystemVersion ($MIN) üstünde bir macOS istiyor; uygulama o sürümlerde indirme yapamaz." >&2
    exit 1
fi
echo "✓ $checked Mach-O dosyası macOS $MIN ile uyumlu"
