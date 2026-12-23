# Media catalogue and desktop releases

## Prepare an engine update

Keep the current and previous macOS arm64 release for each local engine in `Sources/MaiaChat/Resources/MediaCatalog/catalog.json`. Link the current version to its rollback. Review the upstream licence, URL, archive contents and compatibility. Verify SHA-256 against the exact archive bytes. Review the complete Python wheel lock and record its SHA-256 after the last edit. Use the existing pinned lock syntax. Never include shell commands, credentials or signing keys.

## Sign offline

The app verifies an Ed25519 signature over the exact UTF-8 bytes of catalog.json using CryptoKit. The adjacent catalog.sig envelope identifies a compiled public key and carries the SHA-256 digest and base64 signature. Whitespace changes invalidate the signature. The digest alone never authorises an update.

On an isolated Mac, check the reviewed files and use an offline secret provider to pipe the 32 raw private key bytes to stdin. Run from native/macos-swift. In this example, replace the key ID with the release key’s registered ID.

```sh
swift scripts/sign-media-catalog.swift media-2026-12 Sources/MaiaChat/Resources/MediaCatalog < /offline/ed25519.raw
swift test --filter MediaCatalogTests
swift test --filter MediaReleaseTests
```

The script writes only catalog.sig and prints the public key. Keep the private key off the build machine and out of arguments, logs, source control and app resources. Compare the printed public key with an independently authenticated copy. Transfer the reviewed catalogue, locks and envelope together.

For rotation, generate a fresh offline key, add its public bytes under a new ID in MediaEngineCatalog.trustedKeys, and distribute that trust change in a reviewed app build. Sign with the new key, check both acceptance and unknown-key rejection, then remove the retired ID from subsequent builds. For compromise, remove the compromised ID immediately and issue a new app build. Old offline app copies retain their compiled trust list. A catalogue cannot introduce its own trust root.

## Package and verify

The build script runs the bundled catalogue tests, compares the packaged resources with the source, checks both CPU slices and verifies the app signature. The update checker reports upstream versions only. The installer checks the pinned archive before extraction, requires wheel hashes and switches the active version only after installation succeeds. Rollback uses the signed prior pin.

The default local build is ad hoc signed. For public distribution, provision a Developer ID Application identity and set MAIACHAT_DEVELOPER_ID to its full name. This enables a timestamp and hardened runtime. Sign the distribution disk image, submit it using Apple’s [notarisation workflow](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution), check the result, staple and validate the ticket, and test Gatekeeper on a clean Mac before publication. The build script never submits or publishes anything.

The catalogue and signing workflow were checked on 21 December 2026. A local signature check alone cannot establish notarisation.
