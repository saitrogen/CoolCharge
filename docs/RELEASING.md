# Releasing CoolCharge

CoolCharge updates itself with [Sparkle](https://sparkle-project.org). The app is ad-hoc signed, so the Ed25519 update key is the only thing that proves an update is ours.

## One time: create the update key

```sh
swift Scripts/generate-update-key.swift
```

It writes the private key to `~/.config/coolcharge/sparkle_ed25519.key` and prints the public key. It never overwrites an existing key.

1. Put the printed public key in `Resources/Info.plist`, in place of `@SPARKLE_PUBLIC_KEY@`. Commit it.
2. Back up the private key file somewhere safe and offline. Never commit it or give it to CI.

If the key is lost, installed copies cannot accept any further update. Every user must then install by hand again.

## Each release

1. In `Resources/Info.plist`, set `CFBundleShortVersionString` (X.Y.Z) and raise `CFBundleVersion`. Sparkle compares the build number.
2. Add a `## X.Y.Z` section to `CHANGELOG.md`. It becomes the release notes.
3. Dry run: `zsh Scripts/release.sh`. It tests, builds and writes the DMG, checksum and signed `appcast.xml` to `dist/`. Nothing is uploaded.
4. Merge to `main`, push, and check that CI passes.
5. Publish: `zsh Scripts/release.sh --publish`.

Publishing needs a clean `main` equal to `origin/main`, a new tag and `gh` signed in. The files go to a draft release first, which becomes public and latest only after all three have uploaded. If it stops with a draft left behind, delete the draft on GitHub and run it again.

Do not edit `appcast.xml` after it is made. The feed is signed, so any change breaks it.

## Testing an update locally

These environment variables change the built app without editing `Info.plist`: `COOLCHARGE_VERSION`, `COOLCHARGE_BUILD`, `COOLCHARGE_FEED_URL`, `COOLCHARGE_PUBLIC_KEY`. Use a throwaway key with `COOLCHARGE_SIGNING_KEY`:

```sh
export COOLCHARGE_SIGNING_KEY=/private/tmp/cc-test-key
export COOLCHARGE_PUBLIC_KEY="$(swift Scripts/generate-update-key.swift)"
zsh Scripts/release.sh
```

`release.sh` always writes the real GitHub download address into the appcast. For an end-to-end test from a local server, change the enclosure URL in a copy of the appcast and sign it again with `sign_update`.

A test build has the same bundle ID as the installed app, so it shares its settings. Quit the installed CoolCharge first.

## What users see

The app has no Developer ID and is not notarized.

- **First install:** macOS blocks the downloaded app. Open it once, then allow it under System Settings → Privacy & Security → **Open Anyway**.
- **Where it runs:** updates only work when the app has been dragged to Applications. It cannot update itself from the DMG or from a read-only location.
- **Updates:** Sparkle checks the signature, installs, and removes the quarantine mark, so Gatekeeper should not ask again. macOS may still ask to allow the change under **App Management**, or to approve the login item again, because each ad-hoc build has a new code identity.
