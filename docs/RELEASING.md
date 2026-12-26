# Releasing Capri

`scripts/package.sh` archives Capri and makes `build/release/Capri-<version>.dmg`. It works with no
Apple Developer account. The **Release** workflow runs the same script on GitHub.

## Making a release

1. In `Config/Capri.xcconfig`, set `MARKETING_VERSION` to the new version and raise `CURRENT_PROJECT_VERSION`.
   Every target takes its version from there.
2. Run `scripts/update-block-lists.sh` to refresh the built-in EasyList and EasyPrivacy, then run the tests.
3. Write `docs/release-notes/<version>.md`. It becomes the text of the GitHub Release.
4. Merge to `main`, then tag that commit:
   ```sh
   git tag v0.3.0
   git push origin v0.3.0
   ```
5. The workflow runs the tests, packages Capri and drafts a release with the disk image. Check it, then publish it on GitHub.

If no Mac runner is free on GitHub, the run ends without building anything. Run it again later, or run the
tests and `scripts/package.sh` on your own Mac and upload the disk image and its `.sha256` file by hand.

To try the packaging without a tag, choose **Actions › Release › Run workflow**. The disk image is kept with the run.

## Signing and notarization

Without credentials the app is ad-hoc signed. macOS then blocks its first launch until the user chooses
**System Settings › Privacy & Security › Open Anyway**. To make a build that opens normally, join the
Apple Developer Program and add these in **Settings › Secrets and variables › Actions**:

| Secret | What it holds |
| --- | --- |
| `DEVELOPER_ID_CERTIFICATE` | A *Developer ID Application* certificate with its private key, exported from Keychain Access as a .p12 file, in base64: `base64 -i certificate.p12 \| pbcopy` |
| `DEVELOPER_ID_CERTIFICATE_PASSWORD` | The password chosen for the .p12 file |
| `APPLE_TEAM_ID` | The ten-character team ID, from the membership page of the developer account |
| `NOTARY_KEY` | An App Store Connect API key (the .p8 file) with the Developer role, in base64 |
| `NOTARY_KEY_ID` | That key's ID |
| `NOTARY_ISSUER` | The issuer ID shown above the list of team keys. Leave it out for an individual key |

With the first three the app is signed; with all of them it is notarized too. Never add any of these
files to the repository.

iCloud sync and passkeys need more than a certificate. See [Setting up iCloud sync](ICLOUD.md) and
[Passwords and passkeys](PASSWORDS.md).

To sign on your own Mac instead, with the certificate in your keychain:

```sh
CAPRI_SIGNING_IDENTITY="Developer ID Application: Your Name (TEAMID)" CAPRI_TEAM_ID=TEAMID \
CAPRI_NOTARY_KEY=~/AuthKey_ABC.p8 CAPRI_NOTARY_KEY_ID=ABC CAPRI_NOTARY_ISSUER=… scripts/package.sh
```
