# Releasing a new version

For maintainers. A release has two parts: the version on GitHub, which is what Scoot's own updates use, and the Homebrew cask,
which lives in [another repository](https://github.com/mihir-28/homebrew-tap) and is **changed by hand**.

## 1. Publish on GitHub

1. Set the new version in [`app/Info.plist`](../app/Info.plist), under `CFBundleShortVersionString`.
2. Run `./test.sh`, then commit and push to `main`.
3. Write the release notes in a file outside the repository, then push a tag with them as its message:

   ```sh
   git tag -a v0.8 --cleanup=whitespace -F notes.md
   git push origin v0.8
   ```

The [release workflow](../.github/workflows/release.yml) tests, builds and publishes `Scoot.zip`.

**The tag has to match `Info.plist`**: `v0.8` for `0.8`. The workflow doesn't check this. If they differ, Scoot offers the
update but refuses to install it.

## 2. Update the Homebrew cask

Do this as soon as the release is out. Until then, `brew install` gives people the old version.

1. Get the checksum of the published file:

   ```sh
   gh api repos/mihir-28/scoot/releases/latest --jq '.assets[] | select(.name == "Scoot.zip") | .digest'
   ```

2. In `Casks/scoot-app.rb`, change `version`, and `sha256` to the part after `sha256:`. Commit and push.
3. Try it on a Mac:

   ```sh
   brew update
   brew upgrade --cask mihir-28/tap/scoot-app
   ```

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
