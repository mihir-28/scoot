<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/icon-dark.png">
  <img src="docs/images/icon.png" width="128" alt="">
</picture>

# Scoot

**Your Android phone and your Mac, finally on speaking terms.**

Browse, copy and back up an Android phone from your Mac, over a cable or over Wi-Fi.

[![Latest version](https://img.shields.io/github/v/release/mihir-28/scoot?label=version&color=0A84FF)](../../releases/latest)
![macOS 26 or later](https://img.shields.io/badge/macOS-26%2B-000000?logo=apple&logoColor=white)
![Apple silicon](https://img.shields.io/badge/Apple_silicon-M1%2B-555555)
![SwiftUI](https://img.shields.io/badge/app-SwiftUI-F05138?logo=swift&logoColor=white)
![Rust](https://img.shields.io/badge/engine-Rust-000000?logo=rust&logoColor=white)
[![MIT license](https://img.shields.io/badge/license-MIT-34C759)](LICENSE)

[Install](#install) · [Features](#features) · [Questions](#questions) · [Build it yourself](CONTRIBUTING.md) · [How it works](docs/architecture.md)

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

No account, no ads, no tracking. Your files go straight from the phone to your Mac. Scoot goes online for two things only: to ask
whether there's a newer version, which you can turn off, and to send feedback when you write some. [What's sent](docs/privacy.md)

## Features

### Browse photos by album

The photos in your phone's camera, picture, download and WhatsApp folders, grouped by month and sorted into the albums you
know: Camera, WhatsApp, Screenshots and the ones you made yourself. Tick a few, and what you can do with them appears right there.

<img src="docs/images/photos.png" width="820" alt="A grid of photos with four selected, and a bar offering Save to Downloads, Save To, Rename and Delete">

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

<img src="docs/images/search.png" width="820" alt="Results for the word beach from all over the phone, with a column that says which folder each one is in, and menus to narrow it down">

### See what's filling it up

Click the storage bar on the home screen. The bigger something is, the more space it takes. Click your way down to what's
big, then move it to the Mac or delete it.

<img src="docs/images/map.png" width="820" alt="The phone's storage drawn as blocks: the camera folder is the biggest, then movies, apps and music">

Blocks not your thing? Draw it as rings, bubbles or bars instead.

<img src="docs/images/map-rings.png" width="408" alt="The same storage as rings, with what each folder holds around the outside"> <img src="docs/images/map-bubbles.png" width="408" alt="The same storage as bubbles, one for each folder">

### Rename many files at once

`IMG_2073.jpg` and the rest become `Goa 2024 001.jpg`, in the order you took them. You can also replace part of the names, or add
something before or after. You see every new name before anything changes, and a name that's taken is never used.

<img src="docs/images/rename.png" width="820" alt="A panel renaming 24 photos, listing each old name next to its new one">

### Keep a Mac folder on the phone

Music, maps, documents: choose a folder once under **File > Synced Folders…**, and one click sends whatever is new. It only adds, so
nothing on the phone is deleted or replaced. [How it works](docs/guide.md#synced-folders)

<img src="docs/images/sync.png" width="820" alt="A list of three Mac folders and where each one goes on the phone, with a Sync button for each">

### Tell us what's missing

Press ⇧⌘I on any page to report a problem or suggest an idea. You don't need an account. Add a picture of Scoot's window if it helps,
and black out anything private first. Feedback is public, but your email, if you leave one, isn't.

<img src="docs/images/feedback.png" width="820" alt="The feedback page, with a problem described and a picture of Scoot's window added, part of it blacked out">

### And the small things

- **Never overwrites.** Copy a folder again and Scoot can skip what's there, or keep both: a second `photo.jpg` becomes `photo 2.jpg`.
- **Move to Mac** frees up the phone: each file is deleted from it only once it's safely on the Mac.
- **No half-finished files.** A file gets its name only once all of it has arrived.
- **Files over 4 GB** work.
- **Keep browsing** while something is copying, or **pause** it and let a quicker copy go first.
- **Updates itself** when you say so. Scoot looks for a new version whenever you open it.
- **Open by itself** when you plug in a phone, if you turn that on.
- **Light and dark**, with an icon that follows your Mac's icon style: light, dark, clear or tinted. VoiceOver labels, and respect for Reduce Motion and Reduce Transparency.
- **A new pattern on the phone** every half a minute. Click it if you can't wait.

## Install

You need a Mac with Apple silicon (M1 or later) and macOS 26 or later.

1. Download `Scoot.zip` from [Releases](../../releases/latest) and double-click it.
2. Drag **Scoot** into **Applications** and open it.
3. The first time, macOS says it couldn't verify the app. Click **Done**, open **System Settings > Privacy & Security**,
   scroll down and click **Open Anyway**.

You only do step 3 once. It's there because Scoot isn't signed with a paid Apple Developer account. If you'd rather not
take a stranger's word for it, [build it yourself](CONTRIBUTING.md).

Prefer [Homebrew](https://brew.sh)? This replaces steps 1 and 2, but you still need step 3:

```sh
brew install --cask mihir-28/tap/scoot-app
```

The full name matters: plain `scoot` in Homebrew is a different app.

### Updates

Open Scoot, and if there's a new version it says so in the corner of the window. Click **What's New** to read
what changed, right there. Click **Update** and it downloads, checks and opens the new one in a few seconds, with no trip to
System Settings. You can turn this off in Settings.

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
| ⌘0 · ⌘1 · ⌘2 · ⌘3 · ⌘4 | Home, Photos, Videos, All Files, Storage Map |
| ⌘F | Search the phone |
| ⌘B | Back up new photos |
| ⇧⌘P | Pause or resume copying |
| ⌘S · ⇧⌘S | Save to Downloads, or to a folder you choose |
| ⇧⌘O | Send files to a phone over Wi-Fi |
| Space | Quick Look |
| ⌘-click · ⇧-click · ⌘A | Select several, a range, or everything |
| ⇧⌘. | Show or hide hidden files |
| ⌘[ · ⌘] | Back, forward |

There are [a few more](docs/guide.md#shortcuts) for adding, renaming and deleting files. In Scoot, press ⌘/ to see them all, or
⌘? for help.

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

## For developers

One part of Scoot talks to phones over USB, another over Wi-Fi, and a window shows you the result. They're kept apart so that
trouble in one can't take down the others.

<img src="docs/images/overview.svg" width="100%" alt="A phone connects by USB to mtp-engine, or by Wi-Fi to Quick Share. Both feed Scoot's window, which saves to Finder, Downloads and the backup folder.">

- [Build, test and contribute](CONTRIBUTING.md)
- [How it works](docs/architecture.md): the design, the protocols, and what happens when things go wrong
- [Release a version](docs/releasing.md), and [how versions are numbered](docs/versioning.md)

Reports from phones other than the one above help most. [Open an issue](../../issues) with the model.

## Thanks

- [mtp-rs](https://github.com/vdavid/mtp-rs) by David Veszelovszki, which does the hard part of talking to phones.
- [NearDrop](https://github.com/grishka/NearDrop) by Grishka, whose notes on Quick Share made the Wi-Fi side possible.

## License

[MIT](LICENSE). The licenses of the libraries inside are in the app, under **Scoot > Open Source Licenses**. Android and Quick Share are trademarks of Google LLC. Scoot isn't connected to Google or Apple.
