# Third-party software in the ready-made app

The app contains the qBittorrent engine and the libraries it needs, as packaged by Homebrew.

**qBittorrent 5.3.2** (GPL): [source](https://github.com/qbittorrent/qBittorrent/releases/download/release-5.3.2/qbittorrent-5.3.2.tar.xz)
plus our patch `engine/patches/qbittorrent-mac-fixes.patch`. The build steps are in `scripts/build-engine.sh`.

| Library | Version | License | Source |
|---|---|---|---|
| Qt (Core, Network, Sql, Xml) | 6.12.1 | LGPL-3.0 | [source](https://download.qt.io/official_releases/qt/6.12/6.12.1/submodules/qtbase-everywhere-src-6.12.1.tar.xz) |
| libtorrent | 2.1.3 | BSD-3-Clause | [source](https://github.com/arvidn/libtorrent/releases/download/v2.1.3/libtorrent-rasterbar-2.1.3.tar.gz) |
| OpenSSL | 4.1.1 | Apache-2.0 | [source](https://github.com/openssl/openssl/releases/download/openssl-4.1.1/openssl-4.1.1.tar.gz) |
| GLib | 2.90.3 | LGPL-2.1-or-later | [source](https://download.gnome.org/sources/glib/2.90/glib-2.90.3.tar.xz) |
| gettext (libintl) | 1.0 | LGPL-2.1-or-later | [source](https://ftpmirror.gnu.org/gettext/gettext-1.0.tar.gz) |
| ICU | 79.1 | Unicode-3.0 | [source](https://github.com/unicode-org/icu/releases/download/release-79.1/icu4c-79.1-sources.tgz) |
| PCRE2 | 10.50 | BSD-3-Clause | [source](https://github.com/PCRE2Project/pcre2/releases/download/pcre2-10.50/pcre2-10.50.tar.bz2) |
| Brotli | 1.2.1 | MIT | [source](https://github.com/google/brotli/archive/refs/tags/v1.2.1.tar.gz) |
| Zstandard | 1.6.0 | BSD-3-Clause | [source](https://github.com/meta/zstd/archive/refs/tags/v1.6.0.tar.gz) |
| double-conversion | 3.4.0 | BSD-3-Clause | [source](https://github.com/google/double-conversion/archive/refs/tags/v3.4.0.tar.gz) |
| libb2 | 0.98.1 | CC0-1.0 | [source](https://github.com/BLAKE2/libb2/releases/download/v0.98.1/libb2-0.98.1.tar.gz) |
| Boost (headers) | 1.92.0 | BSL-1.0 | [source](https://github.com/boostorg/boost/releases/download/boost-1.92.0/boost-1.92.0-b2-nodocs.tar.xz) |
