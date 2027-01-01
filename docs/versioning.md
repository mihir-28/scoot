# How versions are numbered

Every new feature adds one to the version. Versions look like `0.13`, or `0.13.3` after fixes.

| What changed since the last release | Version | Example |
|---|---|---|
| New features | Add one to the second number for each feature | Six features after `0.7` make `0.13` |
| Only fixes | Add one to the third number for each fix | Three fixes after `0.13` make `0.13.3` |
| Features and fixes | Count the features only, and drop the third number | `0.13.3` and two features make `0.15` |
| Only docs, tests, workflows or tidying | No release | |

- **A feature** is something people can do that they couldn't before, and would be a line of its own in the release notes. An
  improvement to something that's there counts as a fix.
- **These aren't decimals.** `0.13` comes after `0.7`, and `0.20` is not `0.2`. Scoot and Homebrew both compare the numbers one
  by one.
- **`1.0`** is for when Scoot has proved itself on a range of real phones. After that, features go on adding to the second number
  (`1.1`), and the first changes only when something people rely on stops working the way it did.
- Never use a number twice, or go back.

## So far

| Version | What's new |
|---|---|
| `0.3` | The first release: browsing, backup, and Quick Share over Wi-Fi |
| `0.7` | Four: pausing, searching the whole phone, folder sizes, updates inside the app |
| `0.13` | Six: skipping what's there, backing up any folder, search filters, the list of copies, moving to the Mac, carrying on after the cable comes out |
| `0.13.3` | Three fixes: looking for updates on every opening, offering them on every page, reading what's new inside the app |
| `0.13.4` | One fix: an icon that follows the Mac's icon style |
| `0.13.6` | Two fixes: help inside the app, and a list of every keyboard shortcut |
| `0.13.8` | Two fixes: help in the main window, and a window that keeps its size when something is selected |
| `0.16` | Three: sending problems and ideas from the app, hiding parts of the picture that goes with them, leaving an email for an answer |
| `0.19` | Three: a map of what takes up the space, renaming many files at once, keeping a Mac folder on the phone |

To publish one, see [Releasing a new version](releasing.md).
