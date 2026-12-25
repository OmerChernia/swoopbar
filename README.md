<img src="Assets/AppIcon.png" width="128" alt="Swoopbar icon">

# Swoopbar

Switch between full-screen Mac apps with one hand. Hold, slide, let go.

![Five swipes to find an app, then one move with Swoopbar. Then flicks, the trackpad and the overview](docs/demo.gif)

*An animated demo with made-up apps, not a screen recording.*

Hold the thumb button of an MX Master mouse, or slide three fingers sideways on the trackpad. A bar of your full-screen apps
appears. Slide to the one you want and let go to land there.

![The bar, with Notes chosen](docs/strip.png)

## Install

There is no download yet. You build the app on your own Mac with five commands in Terminal. You do not need to know Swift.

**1. Check your Mac.** You need macOS 26 or later, and an Apple silicon Mac (M1 or newer). Intel has not been tried.

**2. Install Apple's command line tools.** Skip this if you already have them or Xcode. A window opens; wait until it is done.

```sh
xcode-select --install
```

**3. Download, build and open Swoopbar.** Paste these into Terminal:

```sh
git clone https://github.com/OmerChernia/swoopbar.git
cd swoopbar
scripts/build-app.sh
open /Applications/Swoopbar.app
```

**4. Choose mouse or trackpad.** A welcome window opens and explains each [permission](#permissions) before you allow it.

**5. Free the gesture.** Your Mac or Logi Options+ may already use it. See [Set up](#set-up): it is one setting for the trackpad,
and a few for the mouse.

Then open two or more apps in full screen, and slide three fingers sideways or hold the thumb button.

If the build says that it needs a newer Swift, install the latest Command Line Tools in System Settings > General > Software Update.

**To update,** quit Swoopbar from the menu bar, then run this in the `swoopbar` folder. macOS asks for the permissions again,
unless you [sign the app yourself](#build).

```sh
git pull
scripts/build-app.sh
open /Applications/Swoopbar.app
```

**To remove it,** see [Remove it](#remove-it).

## What it does

- **The bar.** Shows what is full screen now, plus the desktop. Apps keep the order you give them.
- **The overview.** A short click, or a three-finger tap, shows everything that is open. Drag sideways to reorder,
  drag up to make a window full screen, drag down to leave full screen.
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

- macOS 26 or later.
- For the mouse: an MX Master connected over Bluetooth, and Logi Options+ running. A USB receiver does not work.
- For the trackpad: nothing else.

### What was tried

This is a young project, used on one Mac so far.

| | Tried | Not tried |
| --- | --- | --- |
| macOS | 27.2 | 26, and 27 before 27.2 |
| Mac | A MacBook Pro with M1 | Other Macs. Intel has not even been built |
| Mouse | MX Master 3S over Bluetooth | Every other mouse |
| Trackpad | The built-in one | Magic Trackpad |
| Displays | The built-in one with one external, each with its own Spaces | Three or more, one shared set of Spaces, unplugging while in use |

If you use it on something else, please open an issue and say how it went.

## Two displays

![The overview with two displays](docs/overview-two-displays.png)

- The bar opens on the display with the pointer and shows only the apps of that display. The other display stays as it is.
- The overview shows every display in a group of its own, the one with the pointer first. Click an app in another group to go
  there: the pointer moves to that display as well.
- Reordering, full screen, close and minimise work in the first group. Dragging between displays is not possible yet.
- Each display remembers its own order.
- With "Displays have separate Spaces" turned off in macOS, all displays should share one list. This has not been tried yet.

## Permissions

Nothing is asked for at launch. The first window explains each permission, and you choose.

| Permission | Needed for | Without it |
| --- | --- | --- |
| Bluetooth | The mouse's thumb button | Use the trackpad |
| Device Control and Data Access (called Accessibility before macOS 27) | Instant jumps, choosing, closing and minimising windows, full screen by dragging | Jumps use the macOS slide |
| Screen & System Audio Recording | Pictures on tiles | Tiles show a colour |

The second one is broad: macOS has no smaller permission for controlling windows.

## Privacy

- The app has no networking code. No analytics, no update check.
- Pictures stay in memory and go away with the window. No sound, no video.
- Window titles are shown in the overview, and never logged or saved.
- It does not listen to the keyboard. Escape works only while the overview is open.
- A log of at most 200 KB is kept in `~/Library/Logs/Swoopbar/swoopbar.log`. It holds times, app ids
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

There is no notarized build, so macOS has no word from Apple that this app was checked. Read the code, or build only what you trust.

## How it works, and what may break

Swoopbar relies on parts of macOS that Apple does not document, so a macOS update can break it.

- `SystemReaders` reads the list of Spaces through SkyLight. If that fails, the bar shows the usual apps that are running.
- `PanelSpace` keeps the bar in a Space of its own, so it does not blink when the Space under it changes.
- `InstantSpaces` posts Dock swipes with no travel. See [THIRD-PARTY.md](THIRD-PARTY.md).
- `TrackpadSource` reads touches through MultitouchSupport. macOS still gets every touch.
- `WindowPictures` takes window pictures through SkyLight, and the desktop through ScreenCaptureKit.
- `ThumbButtonSource` listens on Logitech's Bluetooth channel. It turns notifications on and sends the mouse no commands.

Debug builds have a few test modes; the installed app does not. `swift run Swoopbar --window-test <file>` and `--jump-test <file>` try
full screen, closing and jumps on windows of their own. They move the screen for up to a minute, any input stops them, and they need the
control permission for your terminal. `--record-touches <file>` saves 75 seconds of trackpad touches for tuning, and
`swift run ReplayTouches <file>` shows what the gesture code makes of them.

## Known limits

- Without the control permission, or when an instant jump fails, the jump uses the macOS slide.
- A window that has no full screen of its own cannot be dragged up.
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
