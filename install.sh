#!/usr/bin/env bash
# Собирает и ставит приложение в /Applications, затем запускает.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="Ебаный переключатель клавиатуры"
"$HERE/build.sh"
pkill -x Switcher 2>/dev/null && sleep 0.5 || true
rm -rf "/Applications/$APP_NAME.app"
ditto "$HERE/$APP_NAME.app" "/Applications/$APP_NAME.app"
open "/Applications/$APP_NAME.app"
echo "==> Установлено и запущено: /Applications/$APP_NAME.app"
