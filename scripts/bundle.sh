#!/bin/zsh
# Общая часть упаковки: кладёт в .app программу и языки.
#   scripts/bundle.sh <программа.app> <debug|release>
set -euo pipefail
cd "${0:A:h}/.."
APP=$1 CONFIG=$2
RES="$APP/Contents/Resources"
mkdir -p "$APP/Contents/MacOS" "$RES/"{en,ru}.lproj
cp Resources/Info.plist "$APP/Contents/"
cp Resources/en.lproj/*.strings "$RES/en.lproj/"
cp Resources/ru.lproj/*.strings "$RES/ru.lproj/"
# в коде текст уже русский, поэтому русская таблица — это сами ключи
sed -nE 's/^(".*") = ".*";$/\1 = \1;/p' Resources/en.lproj/Localizable.strings > "$RES/ru.lproj/Localizable.strings"
plutil -lint -s "$RES"/*.lproj/*.strings
cp "$(swift build -c $CONFIG --show-bin-path)/Potok" "$APP/Contents/MacOS/"
# в отладочных записях остаются пути этого Mac, в релизе они не нужны
if [[ $CONFIG == release ]]; then strip -S "$APP/Contents/MacOS/Potok"; fi
