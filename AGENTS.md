# MaiaChat Desktop — Project Instructions

Native Swift 6 / SwiftUI macOS application (`Sources/MaiaCore` + `Sources/MaiaChat`) with zero external SwiftPM dependencies.

## Standing Auto-Ship Policy (Pre-Authorized by Aleksander)

After completing and verifying any user-requested code change in this repository, **ship the full release automatically without pausing to ask for commit, rebuild, GitHub release, or website deployment approval.**

*(Hard gates still apply outside this release flow: ask before destructive file/data deletions, new paid API spend, credential changes, or unrelated production mutations.)*

### Required Release Sequence (Complete Every Step)

1. **Verify Tests:** Run `swift test` in `/Users/alexstudio/Desktop/Coding_Projects/Products/maiachat-desktop` and confirm 100% pass with zero failures.
2. **Bump Version & Notes:** Increment the patch/minor version and build number in:
   - `scripts/build-app.sh` (default `version` and `build`)
   - `CHANGELOG.md` (add dated release entry at top)
   - `README.md` (macOS version badge and `./scripts/build-app.sh` example)
3. **Build Universal App & Replace `/Applications/MaiaChat.app`:**
   - Run `./scripts/build-app.sh <version> <build>` and record the `shasum -a 256 dist/MaiaChat-mac-universal.dmg` digest.
   - Replace `/Applications/MaiaChat.app` with `dist/MaiaChat.app` (preserve atomic swap / clean copy) and verify `CFBundleShortVersionString` and `CFBundleVersion` in `/Applications/MaiaChat.app/Contents/Info.plist`.
4. **Commit, Push & Publish GitHub Release (`voycel/maiachat-desktop`):**
   - Commit all tracked release changes on `main`, push `origin main`, create and push tag `v<version>`, and run `gh release create v<version> dist/MaiaChat-mac-universal.dmg` with changelog summary and DMG SHA-256.
5. **Update & Deploy `maiachat.com` (`voycel/maiachat_v2` → Hetzner Coolify):**
   - Create a clean temporary `git worktree` from `origin/main` in `/Users/alexstudio/Desktop/Coding_Projects/Products/MaiaChat` (keeps any active feature branch in the main checkout untouched).
   - Copy `dist/MaiaChat-mac-universal.dmg` into `maiachat-v2/public/downloads/MaiaChat-mac-universal.dmg`.
   - Update version/build in `maiachat-v2/src/app/(marketing)/download/page.tsx` and `maiachat-v2/src/components/seo/StructuredData.tsx`, and update the expected DMG SHA-256 in `maiachat-v2/tests/unit/downloads.test.ts`.
   - Run the download unit test, commit, push `HEAD:main`, and remove the temporary worktree.
   - Trigger the Coolify deployment for `maiachat.com` (resource `jxlsvo8paxpullrnos1gveek` on `hetzner-coolify` `94.130.66.110`), confirm the new container is healthy, and verify `https://maiachat.com/download` lists `<version> (build <build>)` and the live DMG download returns HTTP 200 with the expected byte size.

Done means all 5 steps succeeded end-to-end and `/Applications/MaiaChat.app`, GitHub Release `v<version>`, and live `https://maiachat.com/download` all serve the identical `<version> (build <build>)` artifact.
