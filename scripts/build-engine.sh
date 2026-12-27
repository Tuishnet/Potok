#!/bin/zsh
# Собирает движок qBittorrent без окна и складывает готовый в engine/out/.
# Нужны (только на время сборки):
#   brew install cmake ninja qtbase qttools qtsvg boost libtorrent-rasterbar
set -euo pipefail
cd "${0:A:h}/.."
ROOT=$PWD
VERSION=5.3.2
SHA256=91a6b492794def6658d4e5a88cf96ef07bc3b016d1571c84b51942b6a953c72f
BREW=$(brew --prefix)
WORK=$ROOT/engine/work
SRC=$WORK/qbittorrent-$VERSION
export MACOSX_DEPLOYMENT_TARGET=27.0

mkdir -p "$WORK"
if [[ ! -d $SRC ]]; then
  curl -fL "https://github.com/qbittorrent/qBittorrent/releases/download/release-$VERSION/qbittorrent-$VERSION.tar.xz" -o "$WORK/src.tar.xz"
  echo "$SHA256  $WORK/src.tar.xz" | shasum -a 256 -c -
  tar -xf "$WORK/src.tar.xz" -C "$WORK"
  (cd "$SRC"
   patch -s -p1 < "$ROOT/engine/patches/qbittorrent-mac-fixes.patch")
fi

cmake -B "$WORK/build" -S "$SRC" -G Ninja -DCMAKE_BUILD_TYPE=Release -DGUI=OFF \
  -DCMAKE_PREFIX_PATH="$BREW;$BREW/opt/openssl@4"
cmake --build "$WORK/build"

"$ROOT/scripts/pack-engine.sh" "$WORK/build/qbittorrent-nox.app"
