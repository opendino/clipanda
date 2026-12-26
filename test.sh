#!/bin/bash
# Clipanda testleri: Sources/*.swift (main.swift hariç) + Tests/*.swift derlenir ve çalıştırılır.
# Kullanım: ./test.sh [test adında aranacak metin]
# Her şey geçici klasörde, özel ayar alanında ve özel adlı panoda çalışır; kullanıcının
# geçmişine, ayarlarına, panosuna ve /Applications'a dokunulmaz. CLIPANDA_TEST_SHOTS=<klasör>
# verilirse bazı panel görüntüleri PNG olarak yazılır.
set -euo pipefail
cd "$(dirname "$0")"

ID="clipanda.tests.$$"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/clipanda-test.XXXXXX")"
cleanup() {
    # Yalnızca bu çalıştırmanın ayar alanları. Boş plist kalmasın diye önce cfprefsd'den silinir.
    printf '%s\n' "$ID.env" >> "$WORK/suites"
    while read -r suite; do
        case "$suite" in
            "$ID".*)
                defaults delete "$suite" >/dev/null 2>&1 || true
                rm -f "$HOME/Library/Preferences/$suite.plist" ;;
        esac
    done < "$WORK/suites"
    rm -rf "$WORK"
}
trap cleanup EXIT

SOURCES=()
for f in Sources/*.swift; do
    [ "$f" = Sources/main.swift ] || SOURCES+=("$f")
done

swiftc -Onone -swift-version 5 -target arm64-apple-macos13 "${SOURCES[@]}" Tests/*.swift -o "$WORK/$ID.bin"

CLIPANDA_ROOT="$PWD" \
CLIPANDA_TEST_TMP="$WORK" \
CLIPANDA_DATA_DIR="$WORK/data" \
CLIPANDA_DEFAULTS_SUITE="$ID.env" \
CLIPANDA_PASTEBOARD="$ID" \
CLIPANDA_INSTALL_TEST_ONLY=1 \
    "$WORK/$ID.bin" "$@"
