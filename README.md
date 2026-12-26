# Capri

<img src="macOS/Resources/Assets.xcassets/AppIcon.appiconset/icon-256.png" width="128" alt="Capri's icon: two white sea rocks, one with an arch, in blue water">

Capri is a macOS web browser focused on design and form, with an early version for iPhone and iPad.

[![CI](https://github.com/cheisfiend/capri/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/cheisfiend/capri/actions/workflows/ci.yml)

It is built on Apple's system WebKit (`WKWebView`) with a native Swift shell, so pages render with the same engine as Safari while the browser chrome stays minimal and fully native.

## Highlights

- **Native and lightweight:** a Swift app on top of the system WebKit, with no bundled browser engine.
- **Floating side panel:** a side panel that floats over the page and shows or hides itself automatically based on where your mouse is.
- **Design first:** the interface gets out of the way so the web page is the focus.
- **Made for every day:** suggestions as you type, pinned tabs, tab search, zoom remembered per site and one-click mute.
- **Everything a keystroke away:** a command palette for tabs, bookmarks, history and commands.
- **Room to work:** workspaces for separate sets of tabs, and two pages side by side.
- **Reader Mode:** articles on their own, with clean typography in light, sepia or dark.
- **Picks up where you left off:** windows and tabs come back when you open Capri again.
- **History and bookmarks:** menus with site icons, a searchable History page, and a Bookmarks page with folders, subfolders and tags.
- **Your bookmarks move with you:** import and export the bookmark files that Safari, Chrome and Firefox use, and sync with iCloud if you want to.
- **Private by default:** tracker and ad blocking with EasyList and EasyPrivacy, Global Privacy Control, HTTPS-Only mode and private windows.
- **Sites ask first:** websites can use the camera, microphone, location and notifications only after you allow them.

## Install

Download the disk image from the [latest release](https://github.com/cheisfiend/capri/releases/latest), open it and drag Capri to Applications. You need **macOS 14 Sonoma or later**.

Capri isn't notarized by Apple yet, so macOS blocks its first launch. Try to open it once, then choose **System Settings › Privacy & Security › Open Anyway**. Do this only with a copy from this page. The `.sha256` file next to the disk image is its checksum.

## Build and run

You need a Mac with **macOS 14 Sonoma or later** and **Xcode 16 or later** (the project uses Xcode 16's folder-synced groups, so new files dropped into `macOS/` or `Shared/` are picked up automatically).

1. Clone the repository and open the project:
   ```sh
   git clone https://github.com/cheisfiend/capri.git
   cd capri
   open Capri.xcodeproj
   ```
2. In Xcode, pick the **Capri** scheme and **My Mac** as the run destination (top of the window).
3. Press **⌘R** to build and run.

No Apple developer account is needed to run it locally: the project signs with an ad-hoc "Sign to Run Locally" identity.
To build from the command line instead, or run the tests:

```sh
xcodebuild -project Capri.xcodeproj -scheme Capri -configuration Debug build
xcodebuild -project Capri.xcodeproj -scheme Capri -destination 'platform=macOS' test
```

To make a disk image to share, run `scripts/package.sh`. [Releasing Capri](docs/RELEASING.md) covers signing, notarization and GitHub Releases.

The **Capri iOS** scheme builds the iPhone and iPad app, for iOS 17 or later. It runs in the simulator without an account; for a device, choose your team in the target's Signing settings.

iCloud sync and passkeys need permissions from Apple, so they are off in a build you make this way. [Setting up iCloud sync](docs/ICLOUD.md) and [Passwords and passkeys](docs/PASSWORDS.md) say how to get them.

Pull requests and `main` are set up to be built and tested with Xcode 16 and Xcode 27 on GitHub (`.github/workflows/ci.yml`), but no run has finished so far, because no Mac runner was free. What has been checked, by hand, is Xcode 27.3 on macOS 27.3.1 and the iOS 27.3 simulator. Treat Xcode 16, macOS 14 to 26 and iOS 17 to 26 as untested until the badge above is green.

Some features use APIs that are only in newer SDKs, and are left out when you build with an older Xcode: HTTPS-Only mode needs Xcode 16.2, Liquid Glass needs Xcode 26, and website location, the `Sec-GPC` header and Enhanced Security need Xcode 27.

## Using Capri

- **Side panel:** move the pointer to the left edge of the window and the panel slides in. Move away from it and it slides back out. It also stays open while you type in the address field and while a tab is empty.
- **Pin the panel:** click the sidebar button in the panel, or press **⌘\\**, to dock it so the page makes room for it. Do it again to go back to auto-hide.
- **Address field:** type a URL, a host like `apple.com`, or anything else to search. The star bookmarks the page; the lock shows the connection, the certificate and how much was blocked on the page, and pauses blocking for a site that doesn't work with it. A crossed-out shield in the field marks such a site. As you type, matching open tabs, bookmarks and pages from your history appear under the field: choose one with the arrow keys or Tab and press Return. Nothing you type is sent anywhere until you do. For text that could be a file name or an address, such as `notes.md`, the list offers both. Private windows suggest only their own tabs and your bookmarks.
- **Tabs:** drag a tab to reorder it. Drop it on the pinned tabs at the top of the panel, or choose **Pin Tab** in its menu, to pin it as just its icon. Pinned tabs come back at every launch, and ⌘W leaves them open. ⇧⌘A searches the open tabs. A speaker shows which tab is playing sound; click it to mute the tab. With the keyboard, Tab moves to the rows and Space or Return chooses one.
- **Command palette:** ⌘K opens one field that finds open tabs in every workspace, bookmarks, pages from your history and commands. Arrow keys and Return choose. Private windows leave history out.
- **Workspaces:** choose **New Workspace…** in the Workspaces menu or the palette. Switch from the row of icons at the foot of the side panel, or with ⌃1 to ⌃9; the first is always the window's own tabs. Pages stay loaded while another workspace is on screen. A workspace is open in one window at a time, and is kept, like a bookmark, until you delete it, also when history is cleared. After deleting one, **Undo** at the top of the page brings it back. Move a tab to another one from its menu.
- **Split view:** ⇧⌘\\ opens a second pane; the next page or tab you choose opens there. Click a pane to work in it. Drag the divider to resize the panes, or double-click it to make them equal.
- **Reader Mode:** a page icon in the address field shows that the page has an article. ⇧⌘R opens it on its own. The button in the corner sets the theme, typeface and text size, and ⌘+ and ⌘- change the size too. Scripts never run in it.
- **Zoom:** ⌘+ and ⌘- change the size of a website, and Capri remembers it for the site. The address field shows the size when it isn't 100%; click it, or press ⌘0, to go back.
- **Context menus:** open a link in a new tab or a private window, copy it, save an image to Downloads or somewhere else, or inspect an element.
- **For developers:** ⌥⌘I opens Web Inspector and ⌥⌘U shows the page's source.
- **Find in page:** ⌘F opens a small bar at the top of the page. Return or ⌘G goes to the next match, ⇧⌘G to the previous one, and Escape closes it.
- **Downloads:** files are saved to your Downloads folder and listed at the bottom of the side panel, which slides in for a moment when one starts. From the list you can stop a download, open the file or show it in the Finder. Capri asks before quitting while something is downloading, and before closing a private window that is.
- **Uploads:** a website's file button opens the standard macOS file picker.
- **Messages from websites:** alerts, confirmations and prompts appear over the page that sent them and name the site. Other tabs keep working, and a page that keeps asking can be silenced.
- **Reopening tabs:** windows and tabs from last time come back at launch, and each tab loads when you first select it. Private windows never come back. You can turn this off in General settings, and it is off while history is cleared on quit.
- **Default browser:** choose **Make Capri the Default…** in General settings. Links from other apps then open in the front window, never in a private one.
- **History:** the History menu lists the last six pages and a Recently Closed submenu. **Show All History** opens a page grouped by day, with search, removing single pages and clearing the last hour, today, today and yesterday, or everything.
- **Bookmarks:** the Bookmarks menu shows every bookmark, with folders as submenus. The Bookmarks page has a folder sidebar and tags, and lets you add, edit, rename, tag, move (menu or drag onto a folder), reorder, sort and delete. ⌘Z on that page brings back what you deleted. **Import Bookmarks…** reads a file exported from another browser into a folder of its own; **Export Bookmarks…** writes one that other browsers can read.
- **Passwords:** Capri keeps no passwords. Click a sign-in field and choose **Edit › AutoFill › Passwords…** to fill one in from Apple Passwords. When a website itself asks for a name and password before showing anything, Capri's own sheet names the website and says so if the connection isn't secure.
- **iCloud sync:** off until you turn it on in Settings, in a build that is set up for it. Bookmarks, history, workspaces and most settings then stay the same on your devices.
- **Private windows:** ⇧⌘N. The panel turns purple. Nothing is saved to history, and cookies and site data live only in memory until the window closes.
- **Settings (⌘,):**
  - *General:* default browser; Light, Dark or Match System; reopen windows and tabs from last time; search engine; start page or homepage for new windows and tabs.
  - *Privacy:* tracker and ad blocking, updating the block lists, Global Privacy Control, clear history on quit, Manage Website Data, Remove All Website Data, and Erase All Browsing Data.
  - *Passwords:* open the Passwords app or AutoFill settings, and allow passkeys.
  - *Websites:* Ask, Allow or Deny for camera, microphone, location and notifications, as a default and per site.
  - *Notifications:* allow websites to ask at all, and per-site answers.
  - *Security:* HTTPS-Only mode, fraudulent website warnings, pop-up blocking and Enhanced Security.
  - *iCloud:* sync, and how it is going.
  - *Advanced:* JavaScript and Web Inspector.

| Shortcut | Action |
| --- | --- |
| ⌘T | New tab |
| ⇧⌘N | New private window |
| ⇧⌘T | Reopen last closed tab |
| ⌘Y | Show all history |
| ⌘D | Add or edit a bookmark for this page |
| ⌥⌘B | Show all bookmarks |
| ⌘, | Settings |
| ⌘W | Close tab (closes the window on the last tab) |
| ⌘L | Focus the address field |
| ⇧⌘C | Copy the page's address |
| ⇧⌘A | Search open tabs |
| ⌘K | Command palette |
| ⇧⌘R | Reader Mode |
| ⇧⌘\\ | Open or close the split view |
| ⌥⌘\\ / ⌃⌘\\ | Swap the panes / go to the other pane |
| ⌃1 to ⌃9 | Go to a workspace (⌃1 is the window's own tabs) |
| ⌃⌘← / ⌃⌘→ | Previous / next workspace |
| ⌘R | Reload |
| ⌥⌘R | Reload without the cache |
| ⌘. | Stop loading |
| ⌘+ / ⌘- / ⌘0 | Zoom in / out / actual size |
| ⌘F | Find in page |
| ⌘G / ⇧⌘G | Next / previous match |
| ⌘P | Print |
| ⌥⌘U | View page source |
| ⌥⌘I | Show or hide Web Inspector |
| ⌘[ / ⌘] | Back / forward |
| ⇧⌘[ / ⇧⌘] | Previous / next tab |
| ⌘1 to ⌘9 | Jump to a tab (⌘9 is the last one) |
| ⌘\\ | Pin or unpin the side panel |

Two-finger swipes go back and forward, and pinch zooms.

## Security and privacy

- **HTTPS-Only mode** (macOS 15.2 or later, on by default): http pages are tried over https first. If a site has no secure version, Capri explains the risk and lets you continue for that site in that tab only. Addresses on your own network are left alone. On older versions of macOS the setting is unavailable and http pages open as they are.
- **Certificates:** a site whose certificate is expired, untrusted or for the wrong name is blocked with no way to continue. The lock popover shows who the certificate was issued to and by, when it expires, and the full certificate.
- **Tracker and ad blocking** with WebKit content rule lists, so blocked requests never leave the Mac and pages can't undo it. Blocking can be paused per site, including its subdomains.
- **Global Privacy Control:** tells sites not to sell or share your data with `navigator.globalPrivacyControl`, and with the `Sec-GPC` header on macOS 27 and later.
- **Fraudulent website warnings** (Safe Browsing), and **pop-ups** only when you click.
- **Enhanced Security** (macOS 26.4+, off by default): runs pages without the JavaScript JIT and with extra memory protection.
- **Permissions:** Capri's own prompt names the site that asks; answers can be remembered per site. Private windows always ask and remember nothing.
- **Sandboxed** with the hardened runtime. Entitlements: outgoing network, user-selected files (to upload, and to save images where you choose), the Downloads folder, printing, camera, microphone and location. App Transport Security is relaxed for web content only (`NSAllowsArbitraryLoadsInWebContent`), so you can choose to open http sites; Capri's own requests stay https-only.
- **iCloud sync** uses your own private iCloud database. What is in bookmarks, history, workspaces and settings goes in encrypted fields. Passwords, cookies, downloads, private windows and website permissions never sync.

### Block lists and licenses

Capri blocks with **[EasyList](https://easylist.to/)** (ads) and **EasyPrivacy** (trackers), by the EasyList authors (https://easylist.to/). They are dual licensed under the GNU GPL v3 or later and CC BY-SA 3.0 or later ([license](https://easylist.to/pages/licence.html)); Capri, itself under the GNU GPL v3, uses them under the GPL. Unmodified copies are in `Shared/Resources/BlockLists`.

- **Converting:** `FilterListConverter` turns about 113,000 blocking filters and 25,000 hiding filters into WebKit's rules, split into lists of up to 50,000 (WebKit's limit is 150,000 a list). It takes a few seconds, once for each version of the lists. Until then a short list of Capri's own is used.
- **What's left out:** fewer than 1% of the filters need something WebKit can't do, such as regular expressions with alternatives, redirects, or hiding by an element's text.
- **Updating:** every four days Capri fetches new lists from easylist.to, without cookies or anything that identifies you. You can turn this off or update by hand in Privacy settings. If a download fails, isn't a filter list or doesn't compile, the current lists stay in use.
- **Refreshing the built-in copies:** run `scripts/update-block-lists.sh`, then the tests.

DuckDuckGo's Tracker Radar (CC BY-NC-SA 4.0) can't be used, because its non-commercial license isn't compatible with the GPL.

### Private WebKit methods

WebKit has no public way to tell that a page is playing sound, to mute it, to open Web Inspector from a menu, or to learn what a content rule list blocked, so Capri uses a few non-public methods for those four things. They are all in `Shared/Utilities/WebKitExtras.swift`, and a feature simply goes away if a future macOS no longer has its method. Apps with such calls aren't accepted in the Mac App Store, so a store version would have to leave these features out.

### Known limits

- macOS can use ⌃1 to ⌃9 for switching desktops. If you turned that on in System Settings, those keys go to macOS and not to Capri's workspaces.
- Reader Mode only sees what is on the page: parts of an article behind a sign-in or on a next page aren't included.
- Websites can ask for your location on macOS 27 and later only (the WebKit API is new there).
- WKWebView has no public Web Notifications API, so Capri provides `window.Notification` with a small page script and posts notifications through macOS. Notification actions, images and the Push API aren't supported.
- The downloads list is kept until Capri quits; the files stay.
- WKWebView has no public API for `window.print()` or for a page's "leave this page?" warning, so neither does anything. ⌘P prints any page.
- Find in page can't show how many matches there are, because WebKit doesn't report it.
- The count of blocked requests doesn't include elements that were only hidden.
- With iCloud sync, a workspace that is open in a window takes over changes from other devices once it is closed there. If two devices change the same bookmark, the later change wins.
- On iPhone and iPad, websites can't send notifications, and split view, tags and pausing blocking for a site are only on the Mac for now. Websites you always allow to use the camera, microphone or location are listed in Settings › Websites, where you can take that back.

## Project layout

```
Capri.xcodeproj         Xcode project (the Mac app, the iPhone and iPad app, and the tests)
Capri.entitlements      App Sandbox: network, files, printing, camera, microphone, location
Capri-Info.plist        Info.plist additions (web content security, web links from other apps, dragged tabs)
Capri-iOS-Info.plist    The same for iPhone and iPad
Signing/                Entitlements for builds with iCloud
Shared/                 Platform-independent code, used by both apps
  Models/BrowserTab     One tab: a WKWebView, its state, navigation and permission handling
  Models/BrowserStores  The stores a window's tabs work with
  Models/TabStore       The ordered tabs of a window, the selection, closed tabs
  Models/WorkspaceStore  Named sets of tabs, shared by all windows
  Models/ReaderMode     Finding a page's article and showing it on its own
  Models/PaletteCommand  A command in the palette, and how it matches
  Models/AddressSuggestions  What the address field suggests, and in which order
  Models/ClickedElement  What was under the pointer when a context menu opened
  Models/PageSource     The source of a page, as the server sent it
  Models/SessionStore   The windows and tabs to reopen at launch
  Models/HistoryStore   Visited pages
  Models/HistorySection  Visits grouped by day
  Models/FaviconStore   Site icons
  Models/SiteIcon       Choosing the best of the icons a page offers
  Models/Downloads      Saving files, and the downloads list
  Models/PageDialog     Alerts, confirmations and prompts from pages
  Models/FindInPage     Searching the text of a page
  Models/BookmarkStore  The bookmark and folder tree, with tags
  Models/BookmarkHTML   Reading and writing other browsers' bookmark files
  Models/BrowserSettings  Every setting, and the shared SettingsStore
  Models/ContentBlockers  Compiling and updating the tracker and ad lists
  Models/FilterListConverter  Turns EasyList's filters into WebKit's rules
  Models/FilterListFiles  The built-in and downloaded lists
  Models/BlockedRequests  What was blocked on a page
  Models/WebNotifications  The Notification page script and system notifications
  Resources/BlockLists  EasyList and EasyPrivacy
  Resources/Reader      Reader Mode's script and style
  Persistence/JSONFileStore  Saves data as JSON in Application Support
  Sync/SyncCoordinator  Finds what changed, and settles it when two devices changed the same thing
  Sync/BookmarkRecord   The bookmark tree as separate records, and back
  Sync/CloudTransport   Sends and fetches records with CloudKit's CKSyncEngine
  Sync/SyncRounds       Whether the last sync really worked
  Sync/CloudSync        Sync as Settings shows it
  Utilities/AppCapabilities  Which permissions from Apple this build has
  Utilities/Passkeys    Asking to use passkeys on websites
  Utilities/AddressResolver  Turns typed text into a URL or a search
  Utilities/TopLevelDomains  Every top-level domain, to tell addresses from file names
  Utilities/UserAgent   The browser version websites see, taken from the installed Safari
  Utilities/PageZoom      Zoom steps, and zoom in private windows
  Utilities/WebKitExtras  Everything Capri does with non-public WebKit methods
  Utilities/WebFeatures   Which WebKit features this Mac and SDK offer
macOS/                  The macOS app
  CapriApp, CapriCommands    App entry point, menus and shortcuts
  Window/                    Panel show/hide logic, pointer tracking, window chrome, context menus, page source
  Views/                     SwiftUI views: browser, side panel, tabs, address field, palette, workspaces, Reader controls, prompts
  Views/Pages/               History, Bookmarks and error pages
  Settings/                  The Settings window
  Resources/                 App icon (AppIcon.icon, and PNGs for Xcode 16) and accent color
iOS/                    The iPhone and iPad app, in SwiftUI
Config/                 Capri.xcconfig, with the version and what else every target shares
Tests/                  Unit tests for Shared/
AppTests/               Tests that run inside the Mac app, with files of their own
MobileTests/            The same for iPhone and iPad
TestSupport/            What the tests share
scripts/                package.sh makes the disk image; render-app-icon.swift redraws the icon PNGs;
                        update-block-lists.sh refreshes the built-in lists
docs/                   How to release, set up iCloud and passkeys, and the release notes
```

The side panel's behaviour lives in `macOS/Window/SidePanelController.swift`. Its tuning values (edge width, hide margin, hide delay) are at the top of that file.

## Status

Early development: version 0.7.1.
