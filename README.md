# Capri

Capri is a macOS web browser focused on design and form.

It is built on Apple's system WebKit (`WKWebView`) with a native Swift shell, so pages render with the same engine as Safari while the browser chrome stays minimal and fully native.

## Highlights

- **Native and lightweight:** a Swift app on top of the system WebKit, with no bundled browser engine.
- **Floating side panel:** a side panel that floats over the page and shows or hides itself automatically based on where your mouse is.
- **Design first:** the interface gets out of the way so the web page is the focus.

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

No Apple developer account is needed to run it locally: the project signs with an ad-hoc "Sign to Run Locally" identity. To distribute it later, open the Capri target's **Signing & Capabilities** tab, switch to automatic signing and choose your team.

To build from the command line instead:

```sh
xcodebuild -project Capri.xcodeproj -scheme Capri -configuration Debug build
```

## Using Capri

- **Side panel:** move the pointer to the left edge of the window and the panel slides in. Move away from it and it slides back out. It also stays open while you type in the address field and while a tab is empty.
- **Pin the panel:** click the sidebar button in the panel, or press **⌘\\**, to dock it so the page makes room for it. Do it again to go back to auto-hide.
- **Address field:** type a URL, a host like `apple.com`, or anything else to search.

| Shortcut | Action |
| --- | --- |
| ⌘T | New tab |
| ⌘W | Close tab (closes the window on the last tab) |
| ⌘L | Focus the address field |
| ⌘R | Reload |
| ⌘[ / ⌘] | Back / forward |
| ⇧⌘[ / ⇧⌘] | Previous / next tab |
| ⌘1 to ⌘9 | Jump to a tab (⌘9 is the last one) |
| ⌘\\ | Pin or unpin the side panel |

Two-finger swipes go back and forward, and pinch zooms.

## Project layout

```
Capri.xcodeproj         Xcode project (one macOS app target)
Capri.entitlements      App Sandbox with outgoing network access
Shared/                 Platform-independent code, ready for a future iOS app
  Models/BrowserTab     One tab: a WKWebView and its published state
  Models/TabStore       The ordered tabs of a window and the selection
  Utilities/AddressResolver  Turns typed text into a URL or a search
macOS/                  The macOS app
  CapriApp, CapriCommands    App entry point, menus and shortcuts
  Window/                    Panel show/hide logic, pointer tracking, window chrome
  Views/                     SwiftUI views: browser, side panel, tabs, address field
  Resources/                 Asset catalog (app icon, accent color)
```

The side panel's behaviour lives in `macOS/Window/SidePanelController.swift`. Its tuning values (edge width, hide margin, hide delay) are at the top of that file.

## Status

Early development: version 0.1.
