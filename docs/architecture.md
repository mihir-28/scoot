# How Scoot works

In short: one part of Scoot talks to phones over USB, another over Wi-Fi, and a window shows you the result. They're kept
apart so that trouble in one can't take down the others.

<img src="images/overview.svg" width="100%" alt="A phone connects by USB to mtp-engine, or by Wi-Fi to Quick Share. Both feed Scoot's window, which saves to Finder, Downloads and the backup folder.">

## System design

Blue is the cable, violet is Wi-Fi, pink is the app. The numbers are the steps under [Follow a photo](#follow-a-photo).

<img src="images/architecture.svg" width="100%" alt="Scoot's system design: the phone at the top, the separate mtp-engine process and the app in the middle, and files on the Mac at the bottom, with the steps a photo takes numbered from 1 to 6.">

Three ideas shape it:

- **Two processes.** Talking to a phone over USB can hang or crash, so it happens outside the app. The window always answers.
- **One source of truth.** `Browser` holds the phone, the folder, the selection and the copies. Every page draws from it, so
  two parts of the window can't disagree.
- **Nothing counts until it's complete.** A file is written under a hidden name, checked, and only then given its real one.

## Over the cable: `mtp-engine`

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
| `mkdir`, `rename`, `rename_all`, `delete` | Change things on the phone |

The engine also announces every phone it sees and its state: `connecting`, `ready`, `needs_file_transfer`, `needs_unlock`,
`busy` or `failed`.

## Over Wi-Fi: Quick Share

There's no server in the middle. The phone and the Mac find each other with **Bonjour** (multicast DNS) and connect directly
over **TCP** on your network.

1. **Keys.** They agree on fresh keys with UKEY2, Google's handshake, using P-256. Both derive the same four digits, which is
   the PIN you compare.
2. **Messages.** Everything after that is encrypted with AES-256-CBC, signed with HMAC-SHA256, and numbered. Anything altered,
   repeated or out of order ends the connection.
3. **Consent.** Phone to Mac, nothing is saved until you accept. Mac to phone, the QR code carries a one-time public key. The
   Mac signs the connection with the matching private key, which proves to the phone that it's the Mac whose screen it scanned.

## Follow a photo

| | Over the cable | Over Wi-Fi |
|---|---|---|
| **1. Meet** | The scanner spots the phone, and whether it's sharing files | The Mac announces itself with Bonjour. To send, the phone announces itself after scanning the code |
| **2. Agree** | The session hub opens an MTP session, retrying if the phone is locked, busy or stuck | The channel agrees on fresh keys, and both sides show the same PIN |
| **3. Ask** | The app asks for the photo, in one line of JSON | Scoot asks you. To send, the signed code vouches for the Mac |
| **4. Move** | Partial reads of about half a second each, so opening a folder never waits for a whole file | Encrypted pieces, checked one by one as they arrive |
| **5. Land** | In a hidden `.partial` file, checked against the size the phone promised | The same, and refused if it grows past that size |
| **6. Settle** | An exclusive rename, which can't replace another file, and the original date | A move that can't replace another file either, and the quarantine flag that marks a download |

## When things go wrong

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

To find your way around the code, see [Contributing](../CONTRIBUTING.md#where-things-are).
