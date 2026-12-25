# Setting up iCloud sync

Capri can sync bookmarks, history, workspaces and most settings through the user's private iCloud
database. The code is always there, but it does nothing until a build is signed for it: without the
setup below, Settings says that sync isn't available and Capri never contacts iCloud.

## What you need

A paid Apple Developer Program membership. None of it can be done from this repository, and nothing
you make along the way (certificates, profiles, keys) belongs in it.

1. In [Certificates, Identifiers & Profiles](https://developer.apple.com/account/resources/identifiers/list),
   register the App ID `com.cheisfiend.capri` for the Mac and iOS.
2. Turn on **iCloud** (with CloudKit) and **Push Notifications** for it.
3. Make an iCloud container, such as `iCloud.com.cheisfiend.capri`, and assign it to the App ID.
4. Make a provisioning profile for the App ID. A Mac app outside the App Store needs a *Developer ID*
   profile, because these permissions only work with one.

## Building with it

Set two build settings for the target, in Xcode or on the command line:

| Setting | Mac | iPhone and iPad |
| --- | --- | --- |
| `CAPRI_ICLOUD_CONTAINER` | `iCloud.com.cheisfiend.capri` | the same |
| `CODE_SIGN_ENTITLEMENTS` | `Signing/Capri-iCloud.entitlements` | `Signing/Capri-iOS-iCloud.entitlements` |

Then choose your team and the profile in **Signing & Capabilities**. For a development build of the Mac
app, change `com.apple.developer.aps-environment` to `development`; for an App Store build of the iOS app,
change `aps-environment` to `production`.

Always set both together. On iOS, a container name in a build without the permission ends the app at
launch, because CloudKit refuses to run. The Mac app checks its own signature first and stays off.

`scripts/package.sh` and the Release workflow don't handle a provisioning profile yet, so releases are
made without iCloud for now.

## Before other people use it

Run a build with sync on once, so that CloudKit makes the `Item` record type in the *development*
environment. Then open [CloudKit Console](https://icloud.developer.apple.com/) and choose
**Deploy Schema Changes…** to copy it to *production*, which released apps use. No indexes are needed.

## Checking that it works

1. Sign in to the same iCloud account on two devices and turn on **Settings › iCloud** on both.
2. Add a bookmark on one. It should show up on the other within a minute, or right away with **Sync Now**.
3. Rename the same bookmark on both while offline, then go online. The later name should win on both.
4. Delete a folder on one, and check that it goes away on the other.
5. Sign out of iCloud on one. Sync should turn off there and leave everything in place.

## How it works

- Every bookmark, folder, visit, workspace and changed setting is a record in the zone `Capri`. What it holds
  is in an encrypted field, `payload`. Not encrypted are when it changed and its name, which has the kind
  of item with a random identifier or, for a setting, the setting's name.
- Each device keeps a ledger (`Sync.json`) with a fingerprint of every item, to see what changed since
  the last sync. This also catches changes made while sync was off.
- The later change to an item wins. A change wins from a deletion, except in the history, where a
  deletion always wins.
- The first sync keeps everything from both sides. Bookmarks both have are joined, and settings
  already in iCloud win.
- Not synced: website permissions, startup and clearing options, block list updates and developer settings.
  A Mac that clears its history on quit doesn't sync history.
