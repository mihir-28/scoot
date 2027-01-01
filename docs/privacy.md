# Privacy and safety

Scoot has no account, no ads and no tracking. This page lists what it connects to, what it keeps, and what protects your files.

## What it connects to

| | When | What is sent |
|---|---|---|
| The phone, over USB | While Scoot is open | Requests for files, and the files you copy to it |
| Phones on your Wi-Fi | While Scoot is open, if receiving is on, or when you send | The name in Settings, so phones can find the Mac, and the files you send |
| GitHub | When you open Scoot or come back to it, at most once an hour, when you check by hand or read what's new, and when you update | A request for the latest version or the list of them, and for the download if you accept it |
| Scoot's own relay, on Cloudflare | When you send feedback | What you wrote, the versions of Scoot and macOS, the phone's name as Scoot shows it, and, only if you add them, a picture of Scoot's window and your email |

**Feedback becomes a public issue on GitHub**, picture included. Your email isn't part of it: the relay keeps it for a year, and only
Scoot's maker can look it up. Parts of the picture you hide are painted over before it leaves the Mac. To keep out floods, the relay
counts reports for each address in a scrambled form that changes every day.

GitHub sees your IP address, as any website does. Nothing about you, your phone or your files is included. Turn the
automatic check off in **Settings**.

## What it keeps

| | Where |
|---|---|
| Settings, and which folders are synced | `~/Library/Preferences/local.scoot.app.plist` |
| The list of what has been backed up | `.scoot-backup`, in the phone's folder inside your backup folder |
| The plug-in setting, if you turned it on | `~/Library/LaunchAgents/local.scoot.arrival.plist` |
| Previews and Quick Look copies | A temporary folder, removed when you quit |

The list used for searching is kept in memory only, and is gone when you quit.

## Files from a phone over Wi-Fi

- Nothing is saved until you accept.
- The connection is encrypted. Compare the four digits on both screens to be sure nobody is in between.
- Quick Share has no way to prove which phone is sending. Decline anything you don't expect.
- Files are marked as downloads, so macOS checks them before opening an app or a document from them.

## Updates

Scoot isn't signed with a paid Apple Developer account, so Apple hasn't checked it. Before an update replaces anything, Scoot
makes sure that the download has the size and SHA-256 checksum GitHub published, that it is Scoot, and that its code signature
is intact. This protects against a damaged or altered download. It can't protect against someone who takes over the project's
GitHub account.

## Deleting

Deleting from the phone is permanent, and Scoot asks first. It never deletes anything on the phone as part of a backup.

**Move to Mac…** deletes too, but one file at a time, and only after the copy has the full size, has been written to the Mac's
disk, and the phone confirms it still has the same file. If any of that fails, the file stays on the phone and Scoot says so.
