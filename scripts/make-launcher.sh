#!/bin/zsh
# Создаёт в папке проекта ярлык «Запустить Поток»: он вызывает scripts/dev.sh без окна Терминала.
set -euo pipefail
cd "${0:A:h}/.."
APP="$PWD/Запустить Поток.app"
ICON="$PWD/dist/Поток (проект).app/Contents/Resources/Potok.icns"
osacompile -o "$APP" - <<'S'
set project to do shell script "dirname " & quoted form of (POSIX path of (path to me))
try
	do shell script quoted form of (project & "/scripts/dev.sh") & " 2>&1"
on error message
	display dialog "«Поток» не запустился:" & return & return & (text 1 thru (min(1500, length of message)) of message) buttons {"Закрыть"} default button 1 with icon caution
end try

on min(a, b)
	if a < b then return a
	return b
end min
S
if [[ -f $ICON ]]; then
  cp "$ICON" "$APP/Contents/Resources/applet.icns"
  # иначе вместо нашего значка возьмётся стандартный из каталога
  rm -f "$APP/Contents/Resources/Assets.car"
  plutil -remove CFBundleIconName "$APP/Contents/Info.plist" 2>/dev/null || true
fi
plutil -replace CFBundleIdentifier -string lv.potok.launcher "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
touch "$APP"
