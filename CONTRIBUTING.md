# Contributing

Reports from other Macs, mice and macOS versions help most: the app has been used on very few so far.

## Before you send a change

- Run `scripts/test.sh`. For changes to the overview, also run `swift run OverviewCheck`.
- For changes to a view, run `swift run RenderSamples` and look at the images in `build/samples`.
- Say which Mac, macOS version and mouse or trackpad you tried it on. Say so too if you could not try it.
- For anything large, open an issue first.

## Where things are

- `SwoopbarCore`: the logic, with no macOS calls. New logic goes here, with a test.
- `SwoopbarUI`: the views.
- `Swoopbar`: everything that talks to macOS, the mouse and the trackpad.
- `CDockSwipe`: adapted code, see [THIRD-PARTY.md](THIRD-PARTY.md).

## What the app keeps to

- No networking, and no new permission without a very good reason.
- Window titles and pictures are never logged or saved.
- Every undocumented macOS call is looked up at run time, and the app goes on without it when it is missing.
- It sends the mouse no commands.
- Do not copy code from a project whose license does not allow it. Name the source of anything adapted in THIRD-PARTY.md.

## Private data

Please keep it out of issues, tests and images: window titles, screenshots of your own windows, app lists, touch recordings.
Use made-up data. The log holds the ids of your apps, so read it before you attach any of it.
