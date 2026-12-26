#!/bin/bash
# Clipanda derleme betiği: ikonu üretir, swiftc ile derler, .app paketler, imzalar.
# Kullanım: ./build.sh            yalnızca derler (build/Clipanda.app)
#           ./build.sh --install  derler, çalışan Clipanda'yı (ve eski Pano'yu) kapatır, /Applications'a kurar ve açar
# Klasör adında sonda boşluk olduğu için tüm yollar tırnak içindedir.
set -euo pipefail
cd "$(dirname "$0")"

INSTALL=0
case "${1:-}" in
    "") ;;
    --install) INSTALL=1 ;;
    *) echo "Bilinmeyen seçenek: $1 (yalnızca --install)" >&2; exit 2 ;;
esac

APP="build/Clipanda.app"
BIN="$APP/Contents/MacOS"
RES="$APP/Contents/Resources"

if [ ! -f Resources/AppIcon.icns ] || [ ! -f Resources/AppIcon-1024.png ]; then
    swift Tools/MakeIcon.swift
fi

mkdir -p "$BIN" "$RES"

swiftc -O -swift-version 5 -target arm64-apple-macos13 \
    Sources/*.swift \
    -o "$BIN/Clipanda"

cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$RES/AppIcon.icns"
cp Resources/AppIcon-1024.png "$RES/AppIcon-1024.png"
# Önceki kesilmiş imza denemelerinin geçici dosyaları mühre girmesin.
find "$APP" -name '*.cstemp' -delete 2>/dev/null || true
IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | head -n 1 | awk '{ print $2 }')"
signed=0
if [ -n "${IDENTITY:-}" ]; then
    # Sertifika imzası önce denenir; anahtar zinciri erişimi kullanıcıyı
    # engelleyecek şekilde bekliyorsa 10 sn sonra ad-hoc imzaya düşülür.
    codesign --force --sign "$IDENTITY" --timestamp=none "$APP" >/dev/null 2>&1 &
    sign_pid=$!
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        if ! kill -0 "$sign_pid" 2>/dev/null; then
            if wait "$sign_pid"; then signed=1; fi
            break
        fi
        sleep 1
    done
    if [ "$signed" -eq 0 ]; then
        kill "$sign_pid" 2>/dev/null || true
        wait "$sign_pid" 2>/dev/null || true
    fi
fi

if [ "$signed" -eq 0 ]; then
    # Kimlik yok ya da anahtar zinciri kullanılamıyorsa: ad-hoc imza.
    find "$APP" -name '*.cstemp' -delete 2>/dev/null || true
    codesign --force --sign - "$APP"
    {
        echo ""
        echo "!!! UYARI: AD-HOC İMZA KULLANILDI !!!"
        echo "!!! Sertifika ile imzalanamadı. Bu sürüm kurulursa Erişilebilirlik izni KAYBOLUR;"
        echo "!!! Sistem Ayarları › Gizlilik ve Güvenlik › Erişilebilirlik'ten yeniden vermeniz gerekir."
        echo ""
    } >&2
fi

echo "Derleme tamam: $APP"

if [ "$INSTALL" -eq 1 ]; then
    # Güvenli kurulum (kopyala, doğrula, eskisini zip'le, yer değiştir): Tools/install.sh
    bash Tools/install.sh "$APP"
fi
