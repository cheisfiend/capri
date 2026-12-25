# Passwords and passkeys

Capri has no password store of its own.

## Passwords

macOS adds **AutoFill** to the Edit menu, which fills in passwords from Apple Passwords in any app. On
iPhone and iPad they appear above the keyboard. Settings has buttons for the Passwords app and for AutoFill
settings, where other password apps can be turned on.

Safari's suggestions inside the page aren't something other Mac browsers can offer: macOS has no public
API for it.

## Passkeys and security keys

WebKit handles these by itself, but only in a browser that Apple has approved.

**Mac.** The app needs the entitlement `com.apple.developer.web-browser.public-key-credential`. The Account
Holder of an *organization's* developer account asks Apple for it with a form, linked from the
[documentation](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.web-browser.public-key-credential).
Once it is granted:

1. Turn it on for the App ID and make a new provisioning profile.
2. Add it to the entitlements file the build uses, with the value `true`.

Capri sees it in its own signature, and **Settings › Passwords** then offers **Allow Passkeys…**.

**iPhone and iPad.** The entitlement is `com.apple.developer.web-browser`, which also lets people make Capri
their default browser. Request it as described in
[Preparing your app to be the default web browser](https://developer.apple.com/documentation/xcode/preparing-your-app-to-be-the-default-browser).
Add it to the entitlements file, and set the build setting `CAPRI_BROWSER_ENTITLEMENT` to `YES`, since an iOS
app can't look at its own signature.

Capri uses a few non-public WebKit methods (see the README). Apple may not accept them in the App Store, so an
App Store version has to leave them out.
