#!/bin/bash
# README görsellerini gerçek panel kodundan, uydurma içerikle yeniden üretir:
# docs/panel-{light,dark}-{en,tr}.png. Testler gibi yalıtılmış çalışır.
set -euo pipefail
cd "$(dirname "$0")/.."
CLIPANDA_README_SHOTS="$PWD/docs" ./test.sh "README görselleri"
