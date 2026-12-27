#!/bin/zsh
# Собирает dist/Поток.app. Движок берётся готовый из engine/out (см. build-engine.sh).
set -euo pipefail
cd "${0:A:h}/.."
ENGINE=engine/out/qbittorrent-nox.app
[[ -d $ENGINE ]] || { echo "Сначала собери движок: scripts/build-engine.sh"; exit 1; }
swift build -c release
APP="dist/Поток.app"
rm -rf "dist/Поток.app"
mkdir -p "$APP/Contents/"{MacOS,Helpers,Resources/ru.lproj}
cp "$(swift build -c release --show-bin-path)/Potok" "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
echo '"CFBundleDisplayName" = "Поток";' > "$APP/Contents/Resources/ru.lproj/InfoPlist.strings"
xcrun actool Resources/Potok.icon --compile "$APP/Contents/Resources" --app-icon Potok \
  --platform macosx --minimum-deployment-target 27.0 --output-partial-info-plist dist/icon.plist \
  --errors --warnings > dist/actool.log || { cat dist/actool.log; exit 1; }
ditto "$ENGINE" "$APP/Contents/Helpers/qbittorrent-nox.app"
xattr -cr "$APP"
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"
echo "готово: $PWD/$APP ($(du -sh "$APP" | cut -f1))"
