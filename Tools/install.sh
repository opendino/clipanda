#!/bin/bash
# Clipanda'yı kurar (build.sh --install çağırır). Sıra: yeni sürümü hedef klasöre geçici adla kopyala,
# imzasını doğrula, eskisini zip'le, uygulamayı kibarca kapat, yer değiştir, aç.
# Uygulamanın adı eskiden Pano idi: aynı klasördeki com.local.pano kimlikli Pano.app de zip'lenir,
# kapatılır ve ancak yeni uygulama yerine konduktan sonra kaldırılır. Başka kimlikli Pano.app'e dokunulmaz.
# Herhangi bir adım başarısız olursa kurulu uygulama kullanılabilir kalır.
#
#   Tools/install.sh <kaynak.app>
#       /Applications'a kurar; eski sürümün zip'i build/ klasörüne konur.
#   Tools/install.sh --test <hedef-klasör> <yedek-klasör> <kaynak.app>
#       Testler için: yalnızca içinde .clipanda-kurulum-denemesi dosyası olan ve /Applications
#       dışındaki bir klasöre yazar; hiçbir uygulamayı kapatmaz ya da açmaz.
set -euo pipefail

die() { echo "$*" >&2; exit 1; }

# Verilen klasör /Applications ya da onun altında mı? (-ef: bağlantı ve harf büyüklüğünden bağımsız)
inside_applications() {
    local p
    p="$(cd "$1" && pwd -P)"
    while :; do
        if [ "$p" -ef /Applications ]; then return 0; fi
        if [ "$p" = / ]; then return 1; fi
        p="$(dirname "$p")"
    done
}

TEST=0
if [ "${1:-}" = "--test" ]; then
    [ $# -eq 4 ] || die "Kullanım: install.sh --test <hedef-klasör> <yedek-klasör> <kaynak.app>"
    TEST=1
    TARGET_DIR="$2"
    BACKUP_DIR="$3"
    SOURCE="$4"
    [ -d "$TARGET_DIR" ] || die "Deneme hedefi bir klasör değil: $TARGET_DIR"
    if inside_applications "$TARGET_DIR"; then die "Deneme kipi /Applications'a yazamaz."; fi
    [ -f "$TARGET_DIR/.clipanda-kurulum-denemesi" ] || die "Deneme hedefinde .clipanda-kurulum-denemesi yok."
else
    [ $# -eq 1 ] || die "Kullanım: install.sh <kaynak.app>"
    [ -z "${CLIPANDA_INSTALL_TEST_ONLY:-}" ] || die "Test ortamında gerçek kurulum yapılmaz."
    SOURCE="$1"
    TARGET_DIR="/Applications"
    BACKUP_DIR="$(cd "$(dirname "$0")/.." && pwd)/build"
fi
TARGET="$TARGET_DIR/Clipanda.app"
OLD="$TARGET_DIR/Pano.app"
[ -d "$SOURCE" ] || die "Derlenmiş uygulama bulunamadı: $SOURCE"

# Yalnızca kendi eski uygulamamız; aynı adlı başka bir uygulama olduğu gibi kalır.
MIGRATE=0
if [ -d "$OLD" ]; then
    OLD_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$OLD/Contents/Info.plist" 2>/dev/null || true)"
    if [ "$OLD_ID" = "com.local.pano" ]; then MIGRATE=1; fi
fi

WORK="$(mktemp -d "$TARGET_DIR/.clipanda-kurulum.XXXXXX")" || die "$TARGET_DIR klasörüne yazılamıyor."
cleanup() {
    # Eski sürüm geri konamadıysa tek kopyası silinmez.
    if [ -d "$WORK/eski.app" ] && [ ! -d "$TARGET" ]; then
        echo "Eski sürüm burada duruyor: $WORK/eski.app" >&2
    else
        rm -rf "$WORK"
    fi
}
trap cleanup EXIT

ditto "$SOURCE" "$WORK/Clipanda.app" || die "Yeni sürüm kopyalanamadı; kurulu uygulama değişmedi."
codesign --verify --deep --strict "$WORK/Clipanda.app" \
    || die "Yeni sürümün imzası doğrulanamadı; kurulu uygulama değişmedi."

# keep_zip <uygulama> <ad>
keep_zip() {
    mkdir -p "$BACKUP_DIR" || die "Yedek klasörü açılamadı; kurulu uygulama değişmedi."
    local zip
    zip="$BACKUP_DIR/$2-eski-$(date +%Y%m%d-%H%M%S).zip"
    if [ -e "$zip" ]; then zip="${zip%.zip}-$$.zip"; fi
    if ! ditto -c -k --keepParent "$1" "$zip"; then
        rm -f "$zip"
        die "Eski sürümün zip yedeği alınamadı; kurulu uygulama değişmedi."
    fi
    echo "Eski sürümün yedeği: $zip"
}
if [ -d "$TARGET" ]; then keep_zip "$TARGET" Clipanda; fi
if [ "$MIGRATE" -eq 1 ]; then keep_zip "$OLD" Pano; fi

if [ "$TEST" -eq 0 ]; then
    IDS=(io.github.opendino.clipanda)
    if [ "$MIGRATE" -eq 1 ]; then IDS+=(com.local.pano); fi
    # Kibarca kapat (kaydedilmemiş düzenleme varsa uygulama sorar); zorla öldürme yok.
    if ! swift - "${IDS[@]}" <<'SWIFT'
import AppKit
let apps = CommandLine.arguments.dropFirst().flatMap {
    NSRunningApplication.runningApplications(withBundleIdentifier: $0)
}
apps.forEach { _ = $0.terminate() }
let deadline = Date().addingTimeInterval(30)
while apps.contains(where: { !$0.isTerminated }) {
    if Date() > deadline { exit(1) }
    RunLoop.current.run(until: Date().addingTimeInterval(0.2))
}
SWIFT
    then
        die "Uygulama kapanmadı; kurulum iptal edildi. Clipanda'yı ve Pano'yu kapatıp yeniden deneyin."
    fi
fi

# Yer değiştirme aynı klasör içinde ad değiştirmedir; başarısız olursa eskisi geri konur.
swapped=0
if [ ! -d "$TARGET" ] || mv "$TARGET" "$WORK/eski.app"; then
    if mv "$WORK/Clipanda.app" "$TARGET"; then
        swapped=1
    elif [ -d "$WORK/eski.app" ]; then
        mv "$WORK/eski.app" "$TARGET"
    fi
fi

# Eski uygulama ancak yenisi yerine konduktan sonra kaldırılır; zip'i yukarıda alındı.
if [ "$swapped" -eq 1 ] && [ "$MIGRATE" -eq 1 ]; then
    mv "$OLD" "$WORK/pano.app" \
        || echo "Uyarı: eski Pano.app kaldırılamadı; onu Çöp Sepeti'ne elle taşıyın." >&2
fi

if [ "$TEST" -eq 0 ]; then
    if [ -d "$TARGET" ]; then
        open "$TARGET" || true
    elif [ "$MIGRATE" -eq 1 ]; then
        open "$OLD" || true
    fi
fi
[ "$swapped" -eq 1 ] || die "Yeni sürüm yerine konamadı; kurulu uygulama değişmedi."
echo "Kuruldu: $TARGET"
