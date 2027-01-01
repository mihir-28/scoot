# Using Scoot

The details behind the [README](../README.md): what gets backed up, how updates work, and every shortcut.

- [Photos and videos](#photos-and-videos)
- [Backing up](#backing-up)
- [Files and search](#files-and-search)
- [Copying](#copying)
- [Synced folders](#synced-folders)
- [Updating](#updating)
- [Settings](#settings)
- [Shortcuts](#shortcuts)

## Photos and videos

Scoot looks for photos and videos in the folders where phones keep them, and in every folder inside those:

- `DCIM`, `Pictures`, `Movies` and `Download`
- WhatsApp's media folder, in both its old and its new place

It leaves out hidden folders and folders of stickers. These types are included:

| | |
|---|---|
| Photos | jpg, jpeg, png, heic, heif, webp, gif, dng, avif, bmp |
| Videos | mp4, mov, mkv, webm, 3gp, m4v, avi |

Anything else, such as a photo in a folder you made at the top of the phone, is still under **All Files**.

If the phone has a memory card, or you have connected two phones, choose between them with the phone button in the toolbar.
Scoot shows one storage at a time.

## Backing up

A backup copies the photos and videos described above from the storage you're looking at. **It isn't a backup of the whole
phone**: documents and music aren't included until you add them, and messages and apps can't be.

To add a folder, right-click it in **All Files** and choose **Include in Backup**. Everything in it comes along, hidden files
too, in the same folders as on the phone. To see or remove the folders you added, click **⋯** next to the backup button. Each
phone has its own list.

```
Your backup folder/
└── Pixel 9 Pro/            one folder for each phone, by name
    ├── .scoot-backup       the list of what has been saved
    ├── 2026-11/
    ├── 2026-12/            one folder for each month
    └── Documents/Work/     a folder you added
```

- **What counts as new** is anything not on the list. Scoot goes by the folder, name and size of each file on the phone.
- **Moving photos out** of the backup folder is fine. They stay on the list, so they aren't copied again.
- **Deleting them from the Mac** doesn't bring them back either. To copy everything again, delete `.scoot-backup`.
- **Changing the backup folder** starts a new list, unless the new folder already has one.
- **If space is short**, Scoot offers the newest items that fit and leaves 5 GB free.
- **Two phones with the same name** share a folder and a list. Give one another name to keep them apart.

Nothing is ever deleted from the phone by a backup.

## Files and search

**All Files** works like a Finder list. Type a few letters to jump to a name, press Return to rename, and click a column
title to sort by name, date or size. Drag files out to Finder, or drop files and folders in.

Press ⌘F to search the whole phone, or choose the folder you're in just under the toolbar. Every word has to match the name
or a folder it's in, and at least one has to match the name. Right-click a result and choose **Show in Its Folder** to go to it.

Below the toolbar you can also choose a kind of file, a size and a date. They work without typing anything: press ⌘F and
choose **Over 1 GB** to list the biggest files on the phone. **Clear** takes the choices away again.

Searching covers names, not what's inside files.

**To rename many files at once**, select them in All Files, Photos or Videos and click **Rename**. There are three ways: a name and a
number (`Goa 2024 001.jpg`), replacing part of the names, or adding text before or after them. Every new name is shown before
anything changes, and Scoot won't use one that's taken. The ending, such as `.jpg`, always stays. Photos and videos are numbered from
the oldest, and All Files goes by the order of the list. Files that were backed up aren't copied again under their new names. You
can stop halfway, and the files renamed by then keep their new names.

**To see what takes up the space**, click the storage bar on the home screen, or press ⌘4. The bigger something
is, the more space it takes. Click a folder to look inside and a file to select it. Right-click anything to move it to the Mac or
delete it. Things too small to see are added up as one, which opens the list. Folders Scoot couldn't read completely are left out,
and the line at the top says so.

Choose how it's drawn at the top, and Scoot remembers:

| | |
|---|---|
| Blocks | Fills the window, so it shows the most at once |
| Bubbles | Circles, with the biggest in the middle |
| Rings | This folder inside, and what its folders hold around it |
| Bars | A list from big to small, with every name in full |

## Copying

- One copy runs at a time and the others wait. Pause one with ⇧⌘P to let the next go first.
- When several are waiting, click the list button in the progress note to see them all. There you can pause or cancel any of
  them, or choose **Do Next**. Copies over Wi-Fi don't wait in this line.
- **If the cable comes out**, plug it back in, unlock the phone and pick File Transfer again. The copy goes on from where it was,
  even in the middle of a file on its way to the Mac. A file on its way to the phone is sent again from its start. Scoot waits
  10 minutes. Copies that were still in line have to be started again. If you cancel while the phone is away, a half-sent file
  may stay on it.
- Pausing doesn't survive quitting. A stopped backup carries on from the files it had finished. Other copies start again.
- **If something is there already**, Scoot asks. **Skip What's There** leaves out files with the same name and size and fills
  up folders you copied before. **Keep Both** gives the new one a number: `photo 2.jpg`. Neither replaces anything. Dragging to
  Finder always keeps both.
- **To move instead of copy**, right-click and choose **Move to Mac…**. Each file is deleted from the phone only after all of it
  is safely on the Mac's disk. If you stop halfway, what hasn't been moved is still on the phone. A folder goes once it's
  empty, except inside `Android`, where the phone may be hiding files. A name that's taken always gets a number.
- Android doesn't allow `" * / : < > ? \ |` in names. Scoot replaces them with `_` on the way to the phone.
- Files dropped on the home screen go to the phone's `Download` folder. In **All Files**, they go to the folder you're in.
- What a phone sends over Wi-Fi arrives in your Downloads folder.

If some files couldn't be copied, the progress note stays and lists them, with the reason for each.

## Synced folders

To keep a folder from the Mac on the phone, such as your music, choose **File > Synced Folders…** and then **Add Folder**. To put it
further in, right-click a folder in All Files and choose **Sync a Mac Folder Here…**. Scoot sends it right away. After that, click
**Sync** or **Sync All** whenever you want the phone to catch up. It doesn't happen by itself.

- **One way only.** Files go from the Mac to the phone, and nothing comes back.
- **Nothing on the phone is deleted or replaced.** A file you delete on the Mac stays on the phone. One you change on the Mac is sent
  once more, next to the old one, with a number: `song 2.mp3`.
- **What counts as new** is a file the phone doesn't have with that name and size. A change that leaves the size the same isn't
  noticed.
- **Each phone has its own list.** Taking a folder off it leaves the files on the phone.
- The folder with the phone's backup can't be synced.

## Updating

**From version 0.7 on, Scoot updates itself**, however you installed it. It looks for a new version when you open it, and when
you come back to it after an hour or more, and offers it in the corner of the window. Click **Update**, or the cross to be asked
again the next time you open Scoot. You can also choose **Scoot > Check for Updates…**. Versions 0.7 and 0.13 look only once a
day, and offer it on the home screen.

**What's New** lists what changed in every version, inside Scoot. It's also in the **Scoot** menu.

An update waits until nothing is being copied. If Scoot isn't allowed to replace itself, for example because another user
installed it, it opens the download page instead.

**With Homebrew**, you can also run:

```sh
brew update
brew upgrade --cask mihir-28/tap/scoot-app
```

You don't need both. Homebrew keeps its own note of the version it installed, so after Scoot has updated itself, Homebrew may
offer or install that version again. That does no harm. After an update through Homebrew, macOS may ask you to
click **Open Anyway** again.

**From version 0.3**, which can't update itself, do it by hand this once: use the Homebrew commands above if you installed it
that way, or [download the new version](https://github.com/mihir-28/scoot/releases/latest) and replace the old one.

## Settings

| Setting | |
|---|---|
| Receive over Wi-Fi with Quick Share | On at first. Phones can find the Mac only while Scoot is open |
| Name phones see | "Scoot", unless you change it |
| Open Scoot when a phone is plugged in | Off at first. Needs Scoot to be in Applications |
| Backup folder | Asked for the first time you back up |
| Show hidden files | On at first |
| Look for updates when Scoot opens | On at first |

## Shortcuts

They're also in the app, under **Help > Keyboard Shortcuts**.

| | |
|---|---|
| ⌘0 · ⌘1 · ⌘2 · ⌘3 · ⌘4 | Home, Photos, Videos, All Files, Storage Map |
| ⌘[ · ⌘] | Back, forward |
| ⌘↑ · ⌘↓ | Go up a folder, open the selected item |
| ⌘F | Search the phone |
| ⌘R | Look for new photos and files |
| ⌘B | Back up new photos |
| ⇧⌘P | Pause or resume copying |
| ⌘S · ⇧⌘S | Save to Downloads, or to a folder you choose |
| ⌘O · ⌥⌘V | Add files to the phone, or paste files copied in Finder |
| ⇧⌘O | Send files to a phone over Wi-Fi |
| ⇧⌘N | New folder |
| Return | Rename, in All Files |
| ⌘⌫ | Delete from the phone, after asking |
| Space | Quick Look |
| ⌘-click · ⇧-click · ⌘A · Esc | Select several, a range, everything or nothing |
| ⇧⌘. | Show or hide hidden files |
| ⌘, · ⌘? · ⌘/ | Settings, help, and this list |
| ⇧⌘I | Send a problem or an idea |
