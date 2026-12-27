#!/bin/zsh
# Делает собранный движок самостоятельным: все библиотеки внутри, ничего из Homebrew.
set -euo pipefail
cd "${0:A:h}/.."
BREW=$(brew --prefix)
OUT=$PWD/engine/out
APP=$OUT/qbittorrent-nox.app

rm -rf "$PWD/engine/out"
mkdir -p "$OUT"
ditto "$1" "$APP"
mkdir -p "$APP/Contents/Resources"
# движку нужны только шифрование, база SQLite и сведения о сети; графика Qt не нужна
args=()
for p in tls/libqopensslbackend sqldrivers/libqsqlite networkinformation/libqapplenetworkinformation; do
  mkdir -p "$APP/Contents/PlugIns/${p:h}"
  cp "$(qtpaths --query QT_INSTALL_PLUGINS)/$p.dylib" "$APP/Contents/PlugIns/${p:h}/"
  args+=("-executable=$APP/Contents/PlugIns/$p.dylib")
done
macdeployqt "$APP" -no-plugins -libpath="$BREW/lib" -verbose=1 $args
printf '[Paths]\nPlugins = PlugIns\n' > "$APP/Contents/Resources/qt.conf"

BIN=$APP/Contents/MacOS/qbittorrent-nox
otool -l "$BIN" | awk '/LC_RPATH/{f=1} f&&/ path /{print $2; f=0}' | { grep '^/' || true; } | while read -r r; do
  install_name_tool -delete_rpath "$r" "$BIN"
done
otool -l "$BIN" | grep -q '@executable_path/../Frameworks' || install_name_tool -add_rpath @executable_path/../Frameworks "$BIN"

xattr -cr "$APP"
codesign --force --deep --sign - "$APP"

# проверка: ни один файл не ссылается на Homebrew
bad=0
while read -r f; do
  if file -b "$f" | grep -q Mach-O && otool -L "$f" | tail -n +2 | grep -q "$BREW"; then
    echo "ссылка на Homebrew: $f"; bad=1
  fi
done < <(find "$APP" -type f)
[[ $bad == 0 ]] || exit 1
[[ -n $(find "$APP/Contents/PlugIns/tls" -name '*.dylib') ]] || { echo "нет TLS"; exit 1; }
codesign --verify --deep --strict "$APP"
echo "движок готов: $(du -sh "$APP" | cut -f1)"
