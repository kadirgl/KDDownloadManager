#!/bin/bash
# aria2c, ffmpeg, ffprobe ve qjs'i kaynaktan, uygulamanın desteklediği en eski macOS (14.0) için derler.
#
# Neden: Önceden bu araçlar paketi hazırlayan Mac'in Homebrew'undan kopyalanıyordu. Homebrew şişeleri makinenin
# kendi macOS sürümü için derlendiği için 1.10.x'te aria2c macOS 26, ffmpeg/ffprobe/qjs macOS 27 istiyordu;
# uygulama 14.0 diyordu (QA Faz 8, KDDM-M-004). scripts/check-min-os.sh paketlemede bunu denetler.
#
# Kaynaklar dist/cache/src'ye bir kez indirilir ve SHA-256 ile doğrulanır (sürüm ve özetler Homebrew tariflerinden).
# Sonuç dist/cache/tools-<imza>/bin'de: yalnızca sistem kütüphanelerine bağlı (statik) dört program. Aynı sürümler
# için ikinci çalıştırma derlemeyi atlar.
#
#   scripts/build-tools.sh            # yolu yazdırır: dist/cache/tools-…/bin
set -euo pipefail
cd "$(dirname "$0")/.."

MIN_MACOS="$(sed -n 's/.*\.macOS(\.v\([0-9]*\)).*/\1/p' Package.swift).0"   # Package.swift: .macOS(.v14)
ARIA2_VERSION=1.37.0
ARIA2_SHA=60a420ad7085eb616cb6e2bdf0a7206d68ff3d37fb5a956dc44242eb2f79b66b
FFMPEG_VERSION=9.1
FFMPEG_SHA=1a4d394ae63d190a526cd052eb4415c156b5c5e2df37efab41a7de0b8fde2433
LAME_VERSION=4.1
LAME_SHA=9e429838b6f7d222c1c8b13aba22adf51a3dbb5e85ef835a1a9dc3d17967bb11
QUICKJS_VERSION=2026-06-04
QUICKJS_SHA=b376e839b322978313d929fd20663b11ba58b75df5a46c126dd19ea2fa70ad2a

SRC=dist/cache/src
STAMP="macos$MIN_MACOS-aria2-$ARIA2_VERSION-ffmpeg-$FFMPEG_VERSION-lame-$LAME_VERSION-qjs-$QUICKJS_VERSION-r2"
OUT="$PWD/dist/cache/tools-$STAMP"
if [[ -x "$OUT/bin/aria2c" && -x "$OUT/bin/ffmpeg" && -x "$OUT/bin/ffprobe" && -x "$OUT/bin/qjs" ]]; then
    echo "$OUT/bin"; exit 0
fi

log() { echo "$*" >&2; }
fetch() { # url sha256 → dosya yolu
    local file="$SRC/$(basename "$1")"
    if [[ ! -f "$file" ]]; then
        log "→ $(basename "$1") indiriliyor…"
        mkdir -p "$SRC"
        curl -fsSL -o "$file.part" "$1"
        mv "$file.part" "$file"
    fi
    if [[ "$(shasum -a 256 "$file" | cut -d' ' -f1)" != "$2" ]]; then
        rm -f "$file"; log "✗ $(basename "$1") SHA-256 tutmadı; dosya silindi."; exit 1
    fi
    echo "$file"
}

export MACOSX_DEPLOYMENT_TARGET="$MIN_MACOS"
SDK="$(xcrun --show-sdk-path)"
ARCH_FLAGS="-arch arm64 -mmacosx-version-min=$MIN_MACOS -isysroot $SDK"
export CC="clang $ARCH_FLAGS" CXX="clang++ $ARCH_FLAGS"
export CFLAGS="-O2" CXXFLAGS="-O2" LDFLAGS="-Wl,-dead_strip"
JOBS="$(sysctl -n hw.ncpu)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/kd-build-tools.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
PREFIX="$WORK/prefix"
rm -rf "$OUT.part"
mkdir -p "$PREFIX" "$OUT.part/bin"

# aria2: TLS ve özetler için macOS'in kendi AppleTLS'i, XML/SQLite/zlib sistemden. Homebrew sürümündeki SFTP
# (libssh2 + OpenSSL) uygulamada kullanılmıyor; c-ares'siz aria2 de (Homebrew'daki gibi) sistemin çözücüsünü kullanır.
log "→ aria2 $ARIA2_VERSION derleniyor…"
tar -xf "$(fetch "https://github.com/aria2/aria2/releases/download/release-$ARIA2_VERSION/aria2-$ARIA2_VERSION.tar.xz" "$ARIA2_SHA")" -C "$WORK"
(
    cd "$WORK/aria2-$ARIA2_VERSION"
    # pkg-config gerekmesin: sistem kütüphanelerinin bayrakları elle.
    ZLIB_CFLAGS="-I$SDK/usr/include" ZLIB_LIBS="-lz" SQLITE3_CFLAGS="-I$SDK/usr/include" SQLITE3_LIBS="-lsqlite3" \
    LIBXML2_CFLAGS="-I$SDK/usr/include/libxml2" LIBXML2_LIBS="-lxml2" \
    ./configure --prefix="$PREFIX" --host=aarch64-apple-darwin --disable-nls --enable-static=yes --enable-shared=no \
        --with-appletls --without-openssl --without-gnutls --without-libssh2 --without-libcares \
        --without-libnettle --without-libgcrypt --without-libgmp --without-jemalloc --without-tcmalloc \
        --with-libxml2 --without-libexpat --with-sqlite3 --with-libz ARIA2_STATIC=no >"$WORK/aria2.log" 2>&1 \
        || { tail -30 "$WORK/aria2.log" >&2; exit 1; }
    make -j"$JOBS" >>"$WORK/aria2.log" 2>&1 || { tail -30 "$WORK/aria2.log" >&2; exit 1; }
    cp src/aria2c "$OUT.part/bin/"
)

# LAME: yalnızca MP3 kodlayıcı ("Ses (MP3)" kalitesi), ffmpeg'e statik bağlanır.
log "→ LAME $LAME_VERSION derleniyor…"
tar -xf "$(fetch "https://downloads.sourceforge.net/project/lame/lame/$LAME_VERSION/lame-$LAME_VERSION.tar.gz" "$LAME_SHA")" -C "$WORK"
(
    cd "$WORK/lame-$LAME_VERSION"
    ./configure --prefix="$PREFIX" --host=aarch64-apple-darwin --disable-shared --enable-static \
        --disable-frontend --disable-decoder --disable-gtktest >"$WORK/lame.log" 2>&1 || { tail -30 "$WORK/lame.log" >&2; exit 1; }
    make -j"$JOBS" install >>"$WORK/lame.log" 2>&1 || { tail -30 "$WORK/lame.log" >&2; exit 1; }
)

# ffmpeg: yt-dlp'nin işi için yerleşik çözücüler, ayrıştırıcılar ve birleştiriciler (MP4'e kopyalayarak birleştirme,
# MP3'e dönüştürme, HLS/DASH), ağ için SecureTransport. Homebrew'daki x264/x265/vpx/svt-av1 gibi kodlayıcılar
# uygulamada kullanılmıyor (video yeniden kodlanmıyor). GPL'li parça olmadığı için --enable-gpl yok: ffmpeg LGPL kalır.
log "→ ffmpeg $FFMPEG_VERSION derleniyor (birkaç dakika)…"
tar -xf "$(fetch "https://ffmpeg.org/releases/ffmpeg-$FFMPEG_VERSION.tar.xz" "$FFMPEG_SHA")" -C "$WORK"
(
    cd "$WORK/ffmpeg-$FFMPEG_VERSION"
    ./configure --prefix="$PREFIX" --cc="clang" --cxx="clang++" --arch=arm64 --target-os=darwin \
        --extra-cflags="$ARCH_FLAGS -I$PREFIX/include" --extra-ldflags="$ARCH_FLAGS -L$PREFIX/lib -Wl,-dead_strip" \
        --enable-static --disable-shared --disable-doc --disable-ffplay --disable-debug \
        --enable-libmp3lame --enable-securetransport --enable-videotoolbox --enable-audiotoolbox \
        --disable-sdl2 --disable-xlib --disable-libxcb >"$WORK/ffmpeg.log" 2>&1 || { tail -30 "$WORK/ffmpeg.log" >&2; exit 1; }
    make -j"$JOBS" ffmpeg ffprobe >>"$WORK/ffmpeg.log" 2>&1 || { tail -30 "$WORK/ffmpeg.log" >&2; exit 1; }
    cp ffmpeg ffprobe "$OUT.part/bin/"
)

# QuickJS: yt-dlp'nin YouTube imza çözümü için JavaScript çalıştırıcısı.
log "→ QuickJS $QUICKJS_VERSION derleniyor…"
tar -xf "$(fetch "https://bellard.org/quickjs/quickjs-$QUICKJS_VERSION.tar.xz" "$QUICKJS_SHA")" -C "$WORK"
(
    cd "$WORK/quickjs-$QUICKJS_VERSION"
    # Makefile boşluklu CC istemiyor; en düşük sürüm MACOSX_DEPLOYMENT_TARGET ile, mimari bu Mac (arm64).
    make -j"$JOBS" qjs CC=clang HOST_CC=clang CONFIG_LTO= >"$WORK/qjs.log" 2>&1 || { tail -30 "$WORK/qjs.log" >&2; exit 1; }
    cp qjs "$OUT.part/bin/"
)

strip -x "$OUT.part/bin/"*
for program in "$OUT.part/bin/"*; do
    lipo "$program" -verify_arch arm64 || { log "✗ $(basename "$program") arm64 değil"; exit 1; }
done
rm -rf "$OUT"; mv "$OUT.part" "$OUT"
log "✓ Araçlar derlendi (macOS $MIN_MACOS): $(du -sh "$OUT" | cut -f1)"
echo "$OUT/bin"
