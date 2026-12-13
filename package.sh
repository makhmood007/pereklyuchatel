#!/usr/bin/env bash
# Готовит архив для раздачи: dist/Ebaniy-pereklyuchatel-<версия>.zip
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="Ебаный переключатель клавиатуры"
cd "$HERE"
DIST=1 ./build.sh
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)"
mkdir -p dist
ZIP="dist/Ebaniy-pereklyuchatel-$VERSION.zip"
rm -f "$ZIP"
# ditto сохраняет подпись и атрибуты .app, обычный zip может их сломать.
ditto -c -k --sequesterRsrc --keepParent "$APP_NAME.app" "$ZIP"
echo "==> Архив: $HERE/$ZIP ($(du -h "$ZIP" | cut -f1))"
lipo -archs "$APP_NAME.app/Contents/MacOS/Switcher"
