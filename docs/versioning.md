# How versions are numbered

Every new feature adds one to the version. Versions look like `0.13`, or `0.13.1` for a fix.

| What changed since the last release | Version | Example |
|---|---|---|
| New features | Add one to the second number for each feature | Six features after `0.7` make `0.13` |
| Only fixes | Add one to the third number | `0.13`, then `0.13.1` |
| Features and fixes | Count the features only, and drop the third number | `0.13.1` and two features make `0.15` |
| Only docs, tests, workflows or tidying | No release | |

- **A feature** is something people can do that they couldn't before, and would be a line of its own in the release notes. An
  improvement to something that's there counts as a fix.
- **These aren't decimals.** `0.13` comes after `0.7`, and `0.20` is not `0.2`. Scoot and Homebrew both compare the numbers one
  by one.
- **`1.0`** is for when Scoot has proved itself on a range of real phones. After that, features go on adding to the second number
  (`1.1`), and the first changes only when something people rely on stops working the way it did.
- Never use a number twice, or go back.

## So far

| Version | New features |
|---|---|
| `0.3` | The first release: browsing, backup, and Quick Share over Wi-Fi |
| `0.7` | Four: pausing, searching the whole phone, folder sizes, updates inside the app |
| `0.13`, next | Six: skipping what's there, backing up any folder, search filters, the list of copies, moving to the Mac, carrying on after the cable comes out |

To publish one, see [Releasing a new version](releasing.md).
