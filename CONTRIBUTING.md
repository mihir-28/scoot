# Contributing to Scoot

Issues and pull requests are welcome. Please run `scripts/test.sh` before opening a pull request, and add a test for anything
that could lose or damage someone's files. For the design, see [How Scoot works](docs/architecture.md).

## Build it

You need macOS 26 or later, Xcode Command Line Tools with the macOS 26.5 SDK (or full Xcode), and
[Rust](https://rustup.rs).

```sh
scripts/build.sh      # makes build.noindex/Scoot.app
scripts/test.sh       # runs every test, no phone needed
scripts/release.sh    # tests, then updates /Applications/Scoot.app and ~/Downloads/Scoot.zip
```

No phone handy? Point Scoot at a folder and it treats that as one:

```sh
scripts/build.sh --pretend
open --env MTP_PRETEND_PHONE=/some/folder "build.noindex/Scoot (Pretend).app"
```

`scripts/test.sh engine` and `scripts/test.sh app` run one half of the tests. GitHub runs both halves and the build side by side
for every release.

## Where things are

| Folder | What's in it |
|---|---|
| `engine/src/` | Talks to phones over USB. `hub.rs` keeps each phone connected, and `files/` lists, copies and edits. |
| `app/Sources/App/` | Where the app starts, the menus and their shortcuts, opening on plug-in, and updates. |
| `app/Sources/Model/` | What Scoot knows. `Browser.swift` holds what's on screen, `Browser+Copying.swift` the copies, `Filter.swift` narrows searches, `Treemap.swift` lays out the storage map, `Renaming.swift` makes new names for many files, `Sync.swift` keeps Mac folders on the phone, `Index.swift` everything on the phone for search and sizes, `Backup.swift` the backup, `Engine.swift` the line to the engine, `Notes.swift` the release notes, `Guide.swift` what Help says, `Report.swift` feedback on its way out. |
| `app/Sources/Views/` | The window, one part per file. |
| `app/Sources/Wireless/` | The Wi-Fi side: Quick Share, both ways. |
| `app/Resources/` | The icon and `Info.plist`, which holds the version. `AppIcon.icon` is the icon's layers and colours, and `Assets.car` is the same compiled, by `scripts/icon.sh`. |
| `relay/` | Turns feedback sent from the app into issues. It runs on Cloudflare: [how to set it up](docs/reports.md). |
| `app/Tests/`, `engine/tests/` | Tests that drive the real code against pretend phones, honest and dishonest. |
| `scripts/` | Build, test and release. Also draws and compiles the icon, and collects the licenses that ship with the app. |
| `docs/` | The [guide](docs/guide.md), [privacy](docs/privacy.md), [how it works](docs/architecture.md), [how to release a version](docs/releasing.md), and [how versions are numbered](docs/versioning.md). |

Before you change something, it helps to know that:

- **Browsing goes before copying.** A copy steps aside between bursts whenever a folder is being opened.
- **The engine says goodbye** to the phone before it quits. Some phones stop answering if it doesn't.
- **The backup's record** is a plain list, `.scoot-backup`, inside the backup folder, with a line added as each file lands.
  Delete it and everything counts as new.
- **Opening on plug-in** is a launchd agent in `~/Library/LaunchAgents`, so Scoot doesn't run in the background.
