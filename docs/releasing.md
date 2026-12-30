# Releasing a new version

For maintainers. A release has two parts: the version on GitHub, which is what Scoot's own updates use, and the Homebrew cask,
which lives in [another repository](https://github.com/mihir-28/homebrew-tap) and **is updated by the same workflow**.

## 1. Publish on GitHub

1. [Choose the new version](versioning.md), and set it in [`app/Resources/Info.plist`](../app/Resources/Info.plist), under `CFBundleShortVersionString`.
2. Run `scripts/test.sh`, then commit and push to `main`.
3. Write the release notes in a file outside the repository, then push a tag with them as its message:

   ```sh
   git tag -a v0.8 --cleanup=whitespace -F notes.md
   git push origin v0.8
   ```

People read these notes inside Scoot too, under **What's New**. It shows headings, lists, bold text, `code`, links and code blocks,
and leaves out any section whose title starts with "Install".

One [workflow](../.github/workflows/scoot.yml) does the rest. Each step starts once those before it have passed:

```
Engine tests ─┐
App tests ────┼─ Publish ── Homebrew
Build ────────┤
Version ──────┘
```

Only the tag starts it. Pushes and pull requests run nothing on GitHub, so run `scripts/test.sh` yourself before merging.

**The tag has to match `Info.plist`**: `v0.8` for `0.8`. If they differ, nothing is published, because Scoot would refuse to
install the update.

## 2. Homebrew follows

Once the release is out, the last step puts its version and checksum in the cask. If it ever fails, open the run on GitHub and
choose **Re-run failed jobs**. The release itself isn't made again.

It writes to the tap with a deploy key, kept in this repository's `TAP_DEPLOY_KEY` secret. The key works for the tap only.

Never replace `Scoot.zip` in a published release. The cask's checksum would no longer match. Publish a new version instead.

## 3. Check the update inside the app

Open the previous version. Within a few seconds it should offer the new one in the corner of the window. Click **Update**: it
should install it and open again.

## What Scoot's updates rely on

Changing any of these cuts existing copies off from updates:

- The repository, `mihir-28/scoot`, and a release that isn't a draft or a pre-release.
- A file in it called `Scoot.zip`, with `Scoot.app` at the top.
- The bundle identifier, `local.scoot.app`.
- A higher version number, made of numbers and dots.

If a new version raises `LSMinimumSystemVersion`, Scoot refuses the update on an older macOS and says which version it needs.
