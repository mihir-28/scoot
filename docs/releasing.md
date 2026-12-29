# Releasing a new version

For maintainers. A release has two parts: the version on GitHub, which is what Scoot's own updates use, and the Homebrew cask,
which lives in [another repository](https://github.com/mihir-28/homebrew-tap) and **is updated by the release workflow**.

## Choosing the version

Versions look like `0.13`, or `0.13.1` for a fix.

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

So far: `0.3` was the first release. `0.7` added four features: pausing, search, folder sizes and updates.

## 1. Publish on GitHub

1. Set the new version in [`app/Resources/Info.plist`](../app/Resources/Info.plist), under `CFBundleShortVersionString`.
2. Run `scripts/test.sh`, then commit and push to `main`.
3. Write the release notes in a file outside the repository, then push a tag with them as its message:

   ```sh
   git tag -a v0.8 --cleanup=whitespace -F notes.md
   git push origin v0.8
   ```

The [release workflow](../.github/workflows/release.yml) tests and builds at the same time, then publishes `Scoot.zip`.

**The tag has to match `Info.plist`**: `v0.8` for `0.8`. If they differ, nothing is published, because Scoot would refuse to
install the update.

## 2. Homebrew follows

Once the release is out, the [Homebrew workflow](../.github/workflows/homebrew.yml) puts its version and checksum in the cask.
If that step ever fails, run it again:

```sh
gh workflow run homebrew.yml -R mihir-28/scoot
```

It writes to the tap with a deploy key, kept in this repository's `TAP_DEPLOY_KEY` secret. The key works for the tap only.

Never replace `Scoot.zip` in a published release. The cask's checksum would no longer match. Publish a new version instead.

## 3. Check the update inside the app

Open the previous version and choose **Scoot > Check for Updates…**. It should offer the new one, install it and open again.

## What Scoot's updates rely on

Changing any of these cuts existing copies off from updates:

- The repository, `mihir-28/scoot`, and a release that isn't a draft or a pre-release.
- A file in it called `Scoot.zip`, with `Scoot.app` at the top.
- The bundle identifier, `local.scoot.app`.
- A higher version number, made of numbers and dots.

If a new version raises `LSMinimumSystemVersion`, Scoot refuses the update on an older macOS and says which version it needs.
