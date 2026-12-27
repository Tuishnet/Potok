# Potok

[Русский](README.ru.md)

A native torrent client for macOS 27: a SwiftUI app with the qBittorrent 5.3.2 engine running inside it, without a window.
English and Russian. Made with Claude.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/main-dark.png">
  <img src="docs/main-light.png" alt="Potok main window: torrent list, sidebar and details" width="860">
</picture>

## What it can do

- Magnet links, `.torrent` files, creating torrents, categories, tags, queue, per-file priorities.
- **Watch**: downloads a video in order and opens it in your player as soon as the beginning is ready.
- RSS feeds with download rules, and search with qBittorrent plugins (needs Python).
- Speed limits, a schedule, share limits, proxy, IP filter.
- Control from Shortcuts, Siri and scripts with links: `potok://pause`, `potok://resume`, `potok://limit`, `potok://unlimit`
  (use the “Open URLs” action).
- Speed in the menu bar, notifications, deleting to the Trash.
- A weekly check for new versions. It only tells you about them and never downloads anything.

## Install

Needs a Mac with Apple silicon and macOS 27. Download `Potok-….zip` from
[Releases](https://github.com/Tuishnet/Potok/releases/latest), unpack it and move `Поток.app` (that's Potok) to Applications.

The app has no paid Apple developer signature, so macOS blocks the first launch. If you trust it, open it once, then go to
**System Settings → Privacy & Security** and click **Open Anyway**.
Or build it yourself, as described below: a copy you built opens without the warning.

## How it works

- `Sources/Potok` is the app. It starts the engine, polls it once a second and stops it on quit.
- `engine/patches` holds our engine changes: deleting whole folders to the Trash, macOS network drives.
- The engine listens only on `127.0.0.1`, on a random port, and requires a random key that is new for every launch.
- Data lives in `~/Library/Application Support/Potok/Engine`, separate from a regular qBittorrent.

## Build

You need Xcode 27.3. The engine is built once and stays in `engine/out` (not in git):

```sh
brew install cmake ninja qtbase qttools qtsvg boost libtorrent-rasterbar
scripts/build-engine.sh   # the Homebrew packages can be removed afterwards
scripts/build-app.sh      # → dist/Поток.app
```

For development:

```sh
scripts/dev.sh            # rebuild what changed and open the app with your usual data
scripts/dev.sh --test     # the same with separate data in dist/test-profile
swift test                # some tests talk to the real engine; they are skipped if it isn't built
scripts/check-strings.sh  # every interface string has an English translation
```

The interface is written in Russian; English is in `Resources/en.lproj`.

## Not included

The web interface for other devices (it would open the engine to the network), DynDNS, cookies for sites, SSL torrents
and manual switching of tracker tiers.

## License

Potok is GPL-3.0-or-later, see [LICENSE](LICENSE). The engine changes in `engine/patches` are GPL-2.0-or-later with the OpenSSL
exception, like the [qBittorrent](https://github.com/qbittorrent/qBittorrent/blob/release-5.3.2/COPYING) sources they apply to.
Libraries inside the ready-made app and where to get their sources: [THIRD-PARTY.md](THIRD-PARTY.md).
