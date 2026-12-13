#!/usr/bin/env bash
#
# Собирает «Ебаный переключатель клавиатуры.app» рядом с этим скриптом.
# Подпись — сертификатом Apple Development из связки ключей: тогда macOS
# узнаёт приложение после пересборки и разрешения не слетают.
# Без сертификата — ad-hoc (разрешения придётся выдавать заново).
#
#   ./build.sh                       своя сборка: arm64, подпись Apple Development
#   DIST=1 ./build.sh                для раздачи: arm64 + x86_64, подпись ad-hoc
#
set -euo pipefail
DIST="${DIST:-0}"

HERE="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="Ебаный переключатель клавиатуры"
cd "$HERE"

ARCH_FLAGS=()
[[ "$DIST" == "1" ]] && ARCH_FLAGS=(--arch arm64 --arch x86_64)
swift build -c release ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"}
BIN="$(swift build -c release ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} --show-bin-path)/Switcher"

# Собираем и подписываем во временной папке: iCloud на Рабочем столе
# вешает на файлы атрибуты, из-за которых codesign падает.
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/switcher-build.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/$APP_NAME.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Switcher"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp LICENSE "$APP/Contents/Resources/LICENSE.txt"

swiftc -O -o "$STAGE/make_icon" scripts/make_icon.swift -framework AppKit
"$STAGE/make_icon" "$STAGE/AppIcon.iconset"
iconutil -c icns -o "$APP/Contents/Resources/AppIcon.icns" "$STAGE/AppIcon.iconset"

xattr -cr "$APP"
IDENTITY=""
[[ "$DIST" != "1" ]] && IDENTITY="$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')"
if [[ -n "$IDENTITY" ]]; then
    echo "==> Подписываю сертификатом Apple Development ($IDENTITY)"
    codesign --force --options runtime --sign "$IDENTITY" "$APP"
else
    echo "==> Сертификата нет — подписываю ad-hoc"
    codesign --force --sign - "$APP"
fi
codesign --verify --strict "$APP"

rm -rf "$HERE/$APP_NAME.app"
ditto "$APP" "$HERE/$APP_NAME.app"
echo "==> Готово: $HERE/$APP_NAME.app"
