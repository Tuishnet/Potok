#!/bin/zsh
# Быстрый запуск из проекта: пересобирает только изменённое и открывает «Поток» с обычными данными.
#   scripts/dev.sh          — запустить
#   scripts/dev.sh --test   — с отдельными пробными данными в dist/test-profile
set -euo pipefail
cd "${0:A:h}/.."
ENGINE=$PWD/engine/out/qbittorrent-nox.app
[[ -d $ENGINE ]] || { echo "Сначала собери движок: scripts/build-engine.sh"; exit 1; }
swift build

APP="$PWD/dist/Поток (проект).app"
mkdir -p "$APP/Contents/"{Helpers,Resources}
# значок собираем, только если он поменялся
if [[ ! -f $APP/Contents/Resources/Assets.car || Resources/Potok.icon/icon.json -nt $APP/Contents/Resources/Assets.car ]]; then
  xcrun actool Resources/Potok.icon --compile "$APP/Contents/Resources" --app-icon Potok --platform macosx \
    --minimum-deployment-target 27.0 --output-partial-info-plist dist/icon.plist > dist/actool.log
fi
NOX=Contents/MacOS/qbittorrent-nox
HELPER="$APP/Contents/Helpers/qbittorrent-nox.app"
if [[ ! -d $HELPER || $ENGINE/$NOX -nt $HELPER/$NOX ]]; then
  rm -rf "$HELPER"
  ditto "$ENGINE" "$HELPER"
fi

BUILT="$(swift build --show-bin-path)/Potok"
MODE=dist/last-mode
# код не менялся и программа открыта — просто показываем её
if [[ -z ${1:-} && $(cat $MODE 2>/dev/null) == normal ]] && pgrep -fq "$PWD/dist/.*/MacOS/Potok$" \
   && [[ ! $BUILT -nt $APP/Contents/MacOS/Potok && -z $(find Resources -newer "$APP/Contents/MacOS/Potok" -type f) ]]; then
  open "$APP"
  exit
fi

args=()
[[ ${1:-} == --test ]] && args=(--env "POTOK_PROFILE=$PWD/dist/test-profile")
# закрываем работающий «Поток» (сам, без аварии), чтобы данные были свободны
pkill -TERM -x Potok || true
for _ in {1..400}; do pgrep -xq Potok || break; sleep 0.05; done
if pgrep -xq Potok; then echo "«Поток» не закрылся. Закрой его сам и повтори."; exit 1; fi
scripts/bundle.sh "$APP" debug
[[ ${1:-} == --test ]] && echo test > $MODE || echo normal > $MODE
codesign --force --sign - "$APP" 2>/dev/null
open -n "$APP" $args
