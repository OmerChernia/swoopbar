<img src="Assets/AppIcon.png" width="128" alt="Swoopbar icon">

# Swoopbar

Switch between full-screen Mac apps with one hand. Hold, slide, let go.

![Five swipes to find an app, then one move with Swoopbar. Then flicks, the trackpad and the overview](docs/demo.gif)

*An animated demo with made-up apps, not a screen recording.*

Hold the thumb button of an MX Master or M720 mouse, or slide three fingers sideways on the trackpad. A bar of your full-screen apps
appears. Slide to the one you want and let go to land there.

![The bar, with Notes chosen](docs/strip.png)

## Install

You need an Apple silicon Mac (M1 or newer) with macOS 26 or later. Paste this into Terminal:

```sh
curl -fsSL https://raw.githubusercontent.com/OmerChernia/swoopbar/main/scripts/install.sh | bash
```

It downloads Swoopbar, checks the file, puts it in Applications and opens it. It asks for no password.
You can [read the script](scripts/install.sh) first.

**Apple has not checked this app.** That needs a paid developer account, which this project does not have. macOS warns about such an app
when it comes from a browser, but not when it comes this way. So install it only if you trust this project, or
[build it yourself](#build-it-yourself).

### First steps

1. **Choose mouse or trackpad.** A welcome window opens and explains each [permission](#permissions) before you allow it.
2. **Free the gesture.** Your Mac or Logi Options+ may already use it. See [Set up](#set-up): it is one setting for the trackpad,
   and a few for the mouse.
3. **Try it.** Open two or more apps in full screen, and slide three fingers sideways or hold the thumb button.

**To update,** quit Swoopbar from the menu bar and run the same command again. macOS should keep the permissions.
**To remove it,** see [Remove it](#remove-it).

### Download it in the browser

1. Get **Swoopbar-0.2.3.zip** from [Releases](https://github.com/OmerChernia/swoopbar/releases). Double-click it if your browser has not
   unpacked it, and drag Swoopbar to Applications.
2. Open Swoopbar. macOS says that it could not check the app, and does not open it. Click **Done**, not Move to Trash.
3. Within an hour, go to **System Settings > Privacy & Security**, scroll down to **Security**, and click **Open Anyway** next to the
   message about Swoopbar. Confirm with your login password. Expect this for each version you download.

Apple describes these steps, and the risk, in
[Open a Mac app from an unknown developer](https://support.apple.com/guide/mac-help/mh40616/mac).

### Build it yourself

You do not need to know Swift. First install Apple's command line tools, unless you have them or Xcode. A window opens; wait until it
is done.

```sh
xcode-select --install
```

Then download, build and open Swoopbar:

```sh
git clone https://github.com/OmerChernia/swoopbar.git
cd swoopbar
scripts/build-app.sh
open /Applications/Swoopbar.app
```

If the build says that it needs a newer Swift, install the latest Command Line Tools in System Settings > General > Software Update.

To update, quit Swoopbar, run `git pull` in the `swoopbar` folder, and then the last two commands again. macOS asks for the permissions
again, unless you [sign the app yourself](#build).

## What it does

- **The bar.** Shows what is full screen now, plus the desktop. Apps keep the order you give them.
- **The overview.** A short click, or a three-finger tap, shows everything that is open. Drag sideways to reorder,
  drag up to make a window full screen, drag down to leave full screen.
- **Two apps on one screen.** In the overview, drag an app onto the half of another one where you want it. That takes about a
  second. If macOS refuses, Swoopbar opens Mission Control behind the overview and drags one thumbnail onto the other for you, which takes
  three to six seconds. For that time it holds the pointer; a click stops it.
  An app that is not full screen yet becomes so first. **Split** on a shared tile gives each app its own screen again.
- **Close and minimise.** Point at an app or a window for its buttons, or click it with the wheel to close it.
  Closing presses the window's own red button, so apps still ask about unsaved work.
- **Instant jumps** (optional). Skips the macOS slide between Spaces.
- **Pictures** (optional). Shows a small still picture of each window on its tile.
- **Colours.** Each tile takes its colour from the app's icon. Right-click a tile to choose another.

![The overview](docs/overview.png)

With pictures turned on:

![The bar with window pictures](docs/strip-pictures.png)

The still images are drawn by `swift run RenderSamples`, with made-up windows.

## What you need

- macOS 26 or later. Instant jumps need macOS 27; on macOS 26 every jump uses the macOS slide.
- For the mouse: an MX Master or M720 Triathlon connected over Bluetooth, and Logi Options+ running. A USB receiver does not work.
  The M720 needs 0.2.2 or later.
- For the trackpad: nothing else.

### What was tried

This is a young project, used on two Macs so far. The first has macOS 27.2 and an MX Master 3S, the second
macOS 26.6.2 and an M720. On the second one, installing, the trackpad and the thumb button worked. Window pictures and two
displays were tried only on the first. Joining two apps and moving between displays
are new in 0.2.3 and were tried only there, joining mostly with empty test windows. That Mac has System Integrity Protection (SIP) turned
off. The fast way has not been tried with SIP on, as it is on nearly every Mac; if it fails there, the slower way takes over.

| | Tried | Not tried |
| --- | --- | --- |
| macOS | 27.2 and 26.6.2 | Other versions |
| Mac | MacBook Pro with M1 and with M1 Pro | Other Macs. Intel has not even been built |
| Mouse | MX Master 3S and M720 Triathlon over Bluetooth | Every other mouse |
| Trackpad | The built-in one | Magic Trackpad |
| Displays | The built-in one with one external, each with its own Spaces | Three or more, one shared set of Spaces, displays with different scales, unplugging while in use |

If you use it on something else, please open an issue and say how it went.

## Two displays

![The overview with two displays](docs/overview-two-displays.png)

- The bar opens on the display with the pointer and shows only the apps of that display. The other display stays as it is.
- The overview opens on every display, each with its own apps and windows. A click on an app goes there; a click beside the apps or Esc
  closes all of them.
- Drag an app or a window from one display to another. Dropped in the top row it opens there in full screen; dropped below the row it
  becomes a window there. It keeps its size if it fits. If a step fails, it goes back to where it was.
- Two apps that share a screen move together, in the top row. To move only one of them, split them first.
- Drop a full-screen app on a full-screen app of the other display and the two share that screen.
- Each display remembers its own order.
- With "Displays have separate Spaces" turned off in macOS, the overview opens only on the display with the pointer. This has not been tried yet.

## Permissions

Nothing is asked for at launch. The first window explains each permission, and you choose.

| Permission | Needed for | Without it |
| --- | --- | --- |
| Bluetooth | The mouse's thumb button | Use the trackpad |
| Device Control and Data Access (called Accessibility before macOS 27) | Instant jumps, choosing, closing and minimising windows, full screen by dragging, joining two apps | Jumps use the macOS slide, as they always do on macOS 26 |
| Screen & System Audio Recording | Pictures on tiles | Tiles show a colour |

The second one is broad: macOS has no smaller permission for controlling windows.

## Privacy

- The app has no networking code. No analytics, no update check.
- Pictures stay in memory and go away with the window. No sound, no video.
- Window titles are shown in the overview, and never logged or saved.
- It does not listen to the keyboard. Escape works only while the overview is open.
- A log of at most 200 KB is kept in `~/Library/Logs/Swoopbar/swoopbar.log`. It holds times, app ids, the mouse model
  and results, so it shows when you switched to which app. It never leaves your Mac by itself.

## Set up

**Mouse.** In Logi Options+, choose the thumb button, pick Gestures > Custom, and set the click and all four directions to
Do Nothing. Do the same for every app that has its own profile there, such as Chrome or Safari.
Otherwise Logi Options+ also acts on the button in those apps.

**Trackpad.** macOS may use three fingers too. In System Settings > Trackpad > More Gestures, set "Swipe between spaces"
to four fingers.

## Build

Needs Swift 6.2. The Command Line Tools are enough, Xcode is not required.

```sh
scripts/build-app.sh            # builds and installs /Applications/Swoopbar.app
scripts/build-app.sh ~/some/dir # or puts it in a folder of your choice
scripts/test.sh                 # unit tests
swift run RenderSamples         # draws the views to build/samples, opens no window
swift run OverviewCheck         # checks clicks and drags in the overview
```

Builds are signed ad hoc by default, so macOS asks for the permissions again after each build. To keep them, put the name or
SHA-1 of a code signing certificate of your own in `SIGN_ID`, or in a file called `.signing-id`.

`scripts/make-release.sh` builds the ZIP for a release. There is no notarized build, so macOS has no word from Apple that this app was
checked.

## How it works, and what may break

Swoopbar relies on parts of macOS that Apple does not document, so a macOS update can break it.

- `SystemReaders` reads the list of Spaces through SkyLight. If that fails, the bar shows the usual apps that are running.
- `PanelSpace` keeps the bar in a Space of its own, so it does not blink when the Space under it changes.
- `InstantSpaces` posts Dock swipes with no travel. See [THIRD-PARTY.md](THIRD-PARTY.md).
- `TrackpadSource` reads touches through MultitouchSupport. macOS still gets every touch.
- `WindowPictures` takes window pictures through SkyLight, and the desktop through ScreenCaptureKit.
- `SpaceOperations` also asks the window manager to join two full-screen apps, to take the empty Space away that one of them left, and to
  give both the same width. If macOS does not join them, `SpacesJoiner` does it by hand: it opens Mission Control through the Dock, reads its thumbnails with
  Accessibility, and drags one onto the other. It holds mouse moves and clicks back only for that time.
- `SpaceOperations` asks the window manager to take a full-screen Space to another display, through SkyLight. If macOS does not do it,
  `WindowMover` takes the window out of full screen, moves it, and makes it full screen again.
- `ThumbButtonSource` listens on Logitech's Bluetooth channel. It turns notifications on and sends the mouse no commands.

Debug builds have a few test modes; the installed app does not. `swift run Swoopbar --window-test <file>` and `--jump-test <file>` try
full screen, closing and jumps on windows of their own. They move the screen for up to a minute, any input stops them, and they need the
control permission for your terminal. `--record-touches <file>` saves 75 seconds of trackpad touches for tuning, and
`swift run ReplayTouches <file>` shows what the gesture code makes of them.

## Known limits

- On macOS 26, without the control permission, or when an instant jump fails, the jump uses the macOS slide.
- A window that has no full screen of its own cannot be dragged up.
- An app can be joined only to one that fills a screen. How they join is not documented by Apple, and newer versions of macOS are
  reported to refuse it to ordinary apps. Where macOS refuses the request, both also have to be on the same display and show in
  Mission Control's row without scrolling, and two apps on one screen cannot move to another display together. Joining was tried
  on macOS 27.2, not on macOS 26.
- Two joined apps get equal halves if their least widths allow it. Where macOS refuses requests, it may give one of them more.
- If the display you drag to shows a full-screen app, instant jumps must be on, so that Swoopbar can bring up its desktop first.
- Some windows forbid pictures. Their tiles keep the colour.
- A tile stands for an app. If an app has several full-screen windows, you cannot choose which one yet.

## Remove it

Quit it from the menu bar and delete the app. Settings are in `~/Library/Preferences/io.github.omerchernia.swoopbar.plist`
and the log in `~/Library/Logs/Swoopbar`. Its permissions can be removed in System Settings > Privacy & Security.

## Security

Found a security problem? Please report it privately, see [SECURITY.md](SECURITY.md).

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE). The Dock swipe code in `Sources/CDockSwipe` is adapted from
[InstantSpaceSwitcher](https://github.com/jurplel/InstantSpaceSwitcher), Copyright (c) 2026 jurplel, also MIT.
Its notice is in [THIRD-PARTY.md](THIRD-PARTY.md).

---

Swoopbar is not affiliated with Apple or Logitech.
