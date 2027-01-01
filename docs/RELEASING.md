# Releasing Capri

`scripts/package.sh` archives Capri and makes `build/release/Capri-<version>.dmg`. It works with no
Apple Developer account. Testing and packaging are done on your own Mac; nothing runs on GitHub.

## Making a release

1. In `Config/Capri.xcconfig`, set `MARKETING_VERSION` to the new version and raise `CURRENT_PROJECT_VERSION`.
   Every target takes its version from there.
2. Run `scripts/update-block-lists.sh` to refresh the built-in EasyList and EasyPrivacy, then run the tests on your Mac:
   ```sh
   xcodebuild -project Capri.xcodeproj -scheme Capri -destination 'platform=macOS' test
   ```
3. Write `docs/release-notes/<version>.md`. It becomes the text of the GitHub Release.
4. Merge to `main`, then tag that commit:
   ```sh
   git tag v0.3.0
   git push origin v0.3.0
   ```
5. On that commit, run `scripts/package.sh`. Open the disk image in `build/release` and check the app.
6. On GitHub, draft a release for the tag with the text from step 3, upload the disk image and its `.sha256` file, and publish it.

To try the packaging without a release, run only the script.

## Signing and notarization

Without credentials the app is ad-hoc signed. macOS then blocks its first launch until the user chooses
**System Settings › Privacy & Security › Open Anyway**. To make a build that opens normally, join the
Apple Developer Program, add a *Developer ID Application* certificate to your keychain, and set these when
you run the script:

| Variable | What it holds |
| --- | --- |
| `CAPRI_SIGNING_IDENTITY` | The certificate's full name in the keychain |
| `CAPRI_TEAM_ID` | The ten-character team ID, from the membership page of the developer account |
| `CAPRI_NOTARY_KEY` | The path to an App Store Connect API key (the .p8 file) with the Developer role |
| `CAPRI_NOTARY_KEY_ID` | That key's ID |
| `CAPRI_NOTARY_ISSUER` | The issuer ID shown above the list of team keys. Leave it out for an individual key |

With the first two the app is signed; with all of them it is notarized too. Never add a certificate or key
to the repository.

```sh
CAPRI_SIGNING_IDENTITY="Developer ID Application: Your Name (TEAMID)" CAPRI_TEAM_ID=TEAMID \
CAPRI_NOTARY_KEY=~/AuthKey_ABC.p8 CAPRI_NOTARY_KEY_ID=ABC CAPRI_NOTARY_ISSUER=… scripts/package.sh
```

iCloud sync and passkeys need more than a certificate. See [Setting up iCloud sync](ICLOUD.md) and
[Passwords and passkeys](PASSWORDS.md).
