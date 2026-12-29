<div align="center">

<img src="docs/images/icon.png" width="128" alt="">

# Scoot

**Your Android phone and your Mac, finally on speaking terms.**

Browse, copy and back up an Android phone from your Mac, over a cable or over Wi-Fi.

[![Latest version](https://img.shields.io/github/v/release/mihir-28/scoot?label=version&color=0A84FF)](../../releases/latest)
![macOS 26 or later](https://img.shields.io/badge/macOS-26%2B-000000?logo=apple&logoColor=white)
![Apple silicon](https://img.shields.io/badge/Apple_silicon-M1%2B-555555)
![SwiftUI](https://img.shields.io/badge/app-SwiftUI-F05138?logo=swift&logoColor=white)
![Rust](https://img.shields.io/badge/engine-Rust-000000?logo=rust&logoColor=white)
[![MIT license](https://img.shields.io/badge/license-MIT-34C759)](LICENSE)

[Install](#install) · [Features](#features) · [Questions](#questions) · [Build it yourself](#build-it-yourself) · [How it works](#how-it-works)

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/images/home-light.png">
  <img src="docs/images/home-dark.png" width="820" alt="Scoot's home screen: a drawing of the phone with a colourful pattern, next to its storage, a backup button and shortcuts to photos, videos and files">
</picture>

</div>

## Why Scoot

macOS can't read files from an Android phone by itself, and Google no longer offers its Android File Transfer app
for the Mac. Scoot fills that gap, with three promises:

- **It finds the phone, or says what's wrong.** Charging only? Locked? In use by another app? Scoot tells you what to tap.
- **It shows everything the phone shares**, hidden files included, and says so if anything couldn't be read.
- **It doesn't freeze.** The part that talks to the phone runs on its own, so a stuck phone can't take the window with it.

No account, no ads, no tracking. Your files go straight from the phone to your Mac. The only thing Scoot asks the internet
is whether there's a newer version, and you can turn that off.

## Features

### Browse photos by album

The photos in your phone's camera, picture, download and WhatsApp folders, grouped by month and sorted into the albums you
know: Camera, WhatsApp, Screenshots and the ones you made yourself. Tick a few, and what you can do with them appears right there.

<img src="docs/images/photos.png" width="820" alt="A grid of photos with four selected, and a bar offering Save to Downloads, Save To and Delete">

Dozens of albums? **More** lists them all, with a search box once there are more than ten.

<img src="docs/images/albums.png" width="820" alt="The list of all albums, each with its number of photos">

### Back up with one click

Choose a folder once. From then on, one button copies only the photos and videos you haven't saved yet, sorted into a
folder for each month with their original dates.

- Pause whenever you like. Stop halfway, and the next backup carries on from there.
- Photos you later move out of the backup folder aren't copied again.
- If they won't all fit, Scoot offers to save the newest ones that do.
- If the phone can't be read properly, Scoot says so. It never guesses that you're backed up.
- Nothing is ever deleted from the phone.

Want your documents or music as well? Right-click any folder in All Files and choose **Include in Backup**.
[What's included](docs/guide.md#backing-up)

<img src="docs/images/backup.png" width="820" alt="A backup in progress: the drawing of the phone fills with water up to 46 percent, with a small progress note at the top right that has pause and cancel buttons">

### Send both ways over Wi-Fi

**From the phone.** While Scoot is open, your Mac shows up in **Quick Share** on phones on the same Wi-Fi. Tap Share, then Quick Share, then
Scoot. Check that the numbers match, and accept. Links and text are copied, ready to paste.

<img src="docs/images/wifi.png" width="820" alt="A panel asking whether to accept 12 items, showing a four-digit number to compare with the phone">

**To the phone.** With no cable connected, drop files on Scoot. It shows a code: scan it with the phone's camera, tap the
Quick Share link, and they're on their way. The code also proves to the phone that the files come from your Mac.

<img src="docs/images/send.png" width="820" alt="A code to scan with the phone's camera, with three files ready to send">

### Get to every file

A familiar list for everything else, with the size of every folder, so you can see what's filling up the phone. Drag files
out to Finder or drop them in, make folders, rename, and press Space to look at something without saving it.

<img src="docs/images/files.png" width="820" alt="All the folders on the phone in a list, each with its size, and one selected">

### Find anything on the phone

Press ⌘F anywhere and type. Scoot searches the whole phone as you type, or only the folder you're in, and shows where each
thing is. Capitals and accents don't matter, and words can match the folder too: `goa mp4` finds the videos in *Goa 2024*.
Narrow it down by kind, size or date, or use those alone to find the biggest files.

<img src="docs/images/search.png" width="820" alt="Results for the word beach from all over the phone, with a column that says which folder each one is in">

### And the small things

- **Never overwrites.** Copy a folder again and Scoot can skip what's there, or keep both: a second `photo.jpg` becomes `photo 2.jpg`.
- **Move to Mac** frees up the phone: each file is deleted from it only once it's safely on the Mac.
- **No half-finished files.** A file gets its name only once all of it has arrived.
- **Files over 4 GB** work.
- **Keep browsing** while something is copying, or **pause** it and let a quicker copy go first.
- **Updates itself** when you say so. Scoot looks for a new version once a day.
- **Open by itself** when you plug in a phone, if you turn that on.
- **Light and dark**, VoiceOver labels, and respect for Reduce Motion and Reduce Transparency.
- **A new pattern on the phone** every half a minute. Click it if you can't wait.

## Install

You need a Mac with Apple silicon (M1 or later) and macOS 26 or later.

1. Download `Scoot.zip` from [Releases](../../releases/latest) and double-click it.
2. Drag **Scoot** into **Applications** and open it.
3. The first time, macOS says it couldn't verify the app. Click **Done**, open **System Settings > Privacy & Security**,
   scroll down and click **Open Anyway**.

You only do step 3 once. It's there because Scoot isn't signed with a paid Apple Developer account. If you'd rather not
take a stranger's word for it, [build it yourself](#build-it-yourself).

Prefer [Homebrew](https://brew.sh)? This replaces steps 1 and 2, but you still need step 3:

```sh
brew install --cask mihir-28/tap/scoot-app
```

The full name matters: plain `scoot` in Homebrew is a different app.

### Updates

When there's a new version, Scoot offers it on the home screen. Click **Update** and it downloads, checks and opens the new
one in a few seconds, with no trip to System Settings. To look right away, choose **Scoot > Check for Updates…**. To stop
the daily check, turn it off in Settings.

This works the same if you installed Scoot with Homebrew. You can use Homebrew instead if you prefer:

```sh
brew update
brew upgrade --cask mihir-28/tap/scoot-app
```

Version 0.3 can't update itself. Coming from there, use Homebrew or install the new one by hand this once.
[More about updates](docs/guide.md#updating)

### Connect a phone

**With a cable:** plug it in, unlock it, and pick **File Transfer** in the phone's USB notification.

**Over Wi-Fi:** put both on the same network and leave Scoot open. There's nothing to install on the phone.

<img src="docs/images/welcome.png" width="820" alt="The first screen: Bring your phone closer, with three ways to begin">

### Shortcuts

| | |
|---|---|
| ⌘0 · ⌘1 · ⌘2 · ⌘3 | Home, Photos, Videos, All Files |
| ⌘F | Search the phone |
| ⌘B | Back up new photos |
| ⇧⌘P | Pause or resume copying |
| ⌘S · ⇧⌘S | Save to Downloads, or to a folder you choose |
| ⇧⌘O | Send files to a phone over Wi-Fi |
| Space | Quick Look |
| ⌘-click · ⇧-click · ⌘A | Select several, a range, or everything |
| ⇧⌘. | Show or hide hidden files |
| ⌘[ · ⌘] | Back, forward |

There are [a few more](docs/guide.md#shortcuts) for adding, renaming and deleting files.

## Questions

More detail: [Using Scoot](docs/guide.md) · [Privacy and safety](docs/privacy.md)

<details>
<summary><b>My phone doesn't show up</b></summary>

1. Unlock it, swipe down, tap the USB notification and pick **File Transfer**.
2. Try another cable. Many only charge.
3. Plug straight into the Mac rather than a hub.

Still nothing? Quit Scoot and run this. It lists each phone it can see and what that phone is waiting for:

```sh
/Applications/Scoot.app/Contents/MacOS/mtp-engine check
```
</details>

<details>
<summary><b>Scoot doesn't show up in Quick Share</b></summary>

Both need to be on the same Wi-Fi. Turn on Bluetooth on the phone and switch off any VPN. Guest and office networks often
stop devices from seeing each other. The same goes for sending, if nothing happens after you scan the code. If macOS asked about your local network and you said no, allow Scoot in **System
Settings > Privacy & Security > Local Network**.
</details>

<details>
<summary><b>Which phones work?</b></summary>

Any Android phone that offers File Transfer over USB should. It has been tested on a realme 12 Pro+ 5G. If yours works, or
doesn't, please [open an issue](../../issues) with the model.
</details>

<details>
<summary><b>Why can't I see <code>Android/data</code>?</b></summary>

Android 11 and later hides most of it from every app that connects over USB.
</details>

<details>
<summary><b>Can I delete things from the phone?</b></summary>

Yes, and Scoot asks first, because it's permanent. The phone has no bin for files deleted this way.
</details>

<details>
<summary><b>Is there a Windows version?</b></summary>

No. Windows already opens Android phones in File Explorer, and Google makes Quick Share for it.
</details>

### Known limits

- Files over 64 MB copied *to* the phone may show the date they were copied instead of their own.
- Folder sizes and full search results appear once Scoot has read the whole phone, which it does in the background after
  you connect. It waits while you copy.
- A folder shows no size if the phone wouldn't let Scoot read all of it.
- Copies over Wi-Fi can be cancelled but not paused.
- After the cable was pulled, only the copy that was running goes on. Those in line behind it have to be started again.
- If Scoot is force-quit in the middle of a copy, the phone can stop answering. Scoot notices and recovers it, which takes
  about 30 seconds.
- Quick Share support isn't official. It follows public notes on how Quick Share works, so a change at Google could break it.
- Scoot asks before saving anything a phone sends. Quick Share offers no way to prove which phone it is.
- Folders sent over Wi-Fi arrive as the files inside them. Over the cable they stay folders.
- While a phone is connected, importing from a camera in Photos may not work. macOS has a camera helper, `ptpcamerad`, that
  takes phones for itself, and Scoot stops it when it's in the way. macOS starts it again when needed.

### Remove it

Turn off **Open Scoot when a phone is plugged in** in Settings if you had it on, then drag Scoot to the Bin.
If you installed it with Homebrew, run `brew uninstall --cask scoot-app` instead of dragging it.

## Build it yourself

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

## How it works

In short: one part of Scoot talks to phones over USB, another over Wi-Fi, and a window shows you the result. They're kept
apart so that trouble in one can't take down the others.

<img src="docs/images/overview.svg" width="100%" alt="A phone connects by USB to mtp-engine, or by Wi-Fi to Quick Share. Both feed Scoot's window, which saves to Finder, Downloads and the backup folder.">

### System design

Blue is the cable, violet is Wi-Fi, pink is the app. The numbers are the steps under [Follow a photo](#follow-a-photo).

<img src="docs/images/architecture.svg" width="100%" alt="Scoot's system design: the phone at the top, the separate mtp-engine process and the app in the middle, and files on the Mac at the bottom, with the steps a photo takes numbered from 1 to 6.">

Three ideas shape it:

- **Two processes.** Talking to a phone over USB can hang or crash, so it happens outside the app. The window always answers.
- **One source of truth.** `Browser` holds the phone, the folder, the selection and the copies. Every page draws from it, so
  two parts of the window can't disagree.
- **Nothing counts until it's complete.** A file is written under a hidden name, checked, and only then given its real one.

### Over the cable: `mtp-engine`

Phones share files over USB with **MTP** (Media Transfer Protocol). macOS doesn't speak it, so Scoot does, from an ordinary
program: no kernel extension, no drivers. The engine is written in Rust on top of
[mtp-rs](https://github.com/vdavid/mtp-rs), and runs as a child process of the app.

The two talk in **JSON, one message per line**: requests on the engine's stdin, events on its stdout. An `id` ties them together.

```jsonc
→ {"id": 7, "cmd": "list", "device": "14100000", "storage": 65537, "parent": null}
← {"type": "items", "id": 7, "total": 38, "items": [{"id": 21, "name": "DCIM", "folder": true, "size": 0, "modified": 1798260000}]}
← {"type": "done", "id": 7, "result": {"skipped": 0}}
→ {"cancel": 7}      // or "pause", then "resume". "front" lets a waiting copy go next
```

| Command | What it does |
|---|---|
| `list` | Lists a folder, in batches, as the phone sends it |
| `gather` | Finds the photos and videos in the usual folders, and says so if part of the phone couldn't be read |
| `walk` | Reads every folder on the phone, for searching and folder sizes, and says which ones it couldn't read |
| `thumb` | Gets a preview. For a video, reads only its index and first moments |
| `get`, `put` | Copy to the Mac and to the phone, with `progress`, and `saved` for each file that lands |
| `mkdir`, `rename`, `delete` | Change things on the phone |

The engine also announces every phone it sees and its state: `connecting`, `ready`, `needs_file_transfer`, `needs_unlock`,
`busy` or `failed`.

### Over Wi-Fi: Quick Share

There's no server in the middle. The phone and the Mac find each other with **Bonjour** (multicast DNS) and connect directly
over **TCP** on your network.

1. **Keys.** They agree on fresh keys with UKEY2, Google's handshake, using P-256. Both derive the same four digits, which is
   the PIN you compare.
2. **Messages.** Everything after that is encrypted with AES-256-CBC, signed with HMAC-SHA256, and numbered. Anything altered,
   repeated or out of order ends the connection.
3. **Consent.** Phone to Mac, nothing is saved until you accept. Mac to phone, the QR code carries a one-time public key. The
   Mac signs the connection with the matching private key, which proves to the phone that it's the Mac whose screen it scanned.

### Follow a photo

| | Over the cable | Over Wi-Fi |
|---|---|---|
| **1. Meet** | The scanner spots the phone, and whether it's sharing files | The Mac announces itself with Bonjour. To send, the phone announces itself after scanning the code |
| **2. Agree** | The session hub opens an MTP session, retrying if the phone is locked, busy or stuck | The channel agrees on fresh keys, and both sides show the same PIN |
| **3. Ask** | The app asks for the photo, in one line of JSON | Scoot asks you. To send, the signed code vouches for the Mac |
| **4. Move** | Partial reads of about half a second each, so opening a folder never waits for a whole file | Encrypted pieces, checked one by one as they arrive |
| **5. Land** | In a hidden `.partial` file, checked against the size the phone promised | The same, and refused if it grows past that size |
| **6. Settle** | An exclusive rename, which can't replace another file, and the original date | A move that can't replace another file either, and the quarantine flag that marks a download |

### When things go wrong

| What happens | What Scoot does |
|---|---|
| macOS's `ptpcamerad` grabs the phone first | Stops it and claims the phone. macOS starts it again when a camera needs it |
| The phone goes quiet for 45 seconds | Ends the session and opens a new one, resetting the connection only after gentler tries |
| The cable comes out during a copy | Waits up to 10 minutes for the same phone, in any port, finds everything again by name and goes on. It only continues or clears up a file it can tell is its own |
| You pause a copy | It stops between two bursts and lets go of the phone, so other copies and browsing carry on |
| An update is damaged, altered or not Scoot | Nothing is changed. The new app has to match the checksum GitHub published, then replaces the old one in one step |
| The engine crashes | The app reports it, clears up partial files and starts it again a second later |
| The phone renumbers its files mid-copy | Finds the file again by folder and name |
| Files change while Scoot looks for photos | Reads that folder again. If it still can't be sure, it says so and never claims you're backed up |
| A sender lies about a file's size or name | The transfer ends, and names can't point outside the chosen folder |

### Where things are

| Folder | What's in it |
|---|---|
| `engine/src/` | Talks to phones over USB. `hub.rs` keeps each phone connected, and `files/` lists, copies and edits. |
| `app/Sources/App/` | Where the app starts, the menus, opening on plug-in, and updates. |
| `app/Sources/Model/` | What Scoot knows. `Browser.swift` holds what's on screen, `Index.swift` everything on the phone for search and sizes, `Backup.swift` the backup, `Engine.swift` the line to the engine. |
| `app/Sources/Views/` | The window, one part per file. |
| `app/Sources/Wireless/` | The Wi-Fi side: Quick Share, both ways. |
| `app/Resources/` | The icon and `Info.plist`, which holds the version. |
| `app/Tests/`, `engine/tests/` | Tests that drive the real code against pretend phones, honest and dishonest. |
| `scripts/` | Build, test and release. Also draws the icon, and collects the licenses that ship with the app. |
| `docs/` | The [guide](docs/guide.md), [privacy](docs/privacy.md), and [how to release a version](docs/releasing.md). |

Before you change something, it helps to know that:

- **Browsing goes before copying.** A copy steps aside between bursts whenever a folder is being opened.
- **The engine says goodbye** to the phone before it quits. Some phones stop answering if it doesn't.
- **The backup's record** is a plain list, `.scoot-backup`, inside the backup folder, with a line added as each file lands.
  Delete it and everything counts as new.
- **Opening on plug-in** is a launchd agent in `~/Library/LaunchAgents`, so Scoot doesn't run in the background.

## Contributing

Issues and pull requests are welcome. Reports from phones other than the one above help most. Please run `scripts/test.sh` before
opening a pull request, and add a test for anything that could lose or damage someone's files.

## Thanks

- [mtp-rs](https://github.com/vdavid/mtp-rs) by David Veszelovszki, which does the hard part of talking to phones.
- [NearDrop](https://github.com/grishka/NearDrop) by Grishka, whose notes on Quick Share made the Wi-Fi side possible.

## License

[MIT](LICENSE). The licenses of the libraries inside are in the app, under **Scoot > Open Source Licenses**. Android and Quick Share are trademarks of Google LLC. Scoot isn't connected to Google or Apple.
