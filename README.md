# Shveba

Shveba is a native macOS menu bar app that reminds you to rest your eyes and to get up and walk.

*შვება* is Georgian for relief. When it is time for a break, a drop of water spreads over the screen, your wallpaper
appears under rippling water, and a liquid clock counts the break down.

![A Shveba break: a liquid glass clock over rippling water, with a fact about eyes below it](docs/break.jpg)

## Features

- Short breaks to look away and longer breaks to stand up and walk.
- A full-screen break on every connected display, with a clock made of liquid glass.
- Your own wallpaper as the background. Aerial wallpapers keep moving, as they do on the lock screen.
- A different fact about eyes during breaks.
- Skip with the button or Esc, or snooze.
- Pauses by itself during calls and while the screen is shared or recorded.
- Pause for 30 minutes, 1 hour or until tomorrow.
- A soft drop sound at the start and end, so you can keep looking away.
- Optional rain on the glass.
- Respects Reduce Motion.
- No network requests, no statistics and no permission prompts.

## Default Schedule

| Break | Every | For |
| --- | ---: | ---: |
| Look Away | 20 min | 20 sec |
| Stand Up | 90 min | 2 min |

Only time at the Mac counts. After two minutes without keyboard or mouse input the timers stop, and after five minutes
away they start over. An eye break due within two minutes of a stand break is folded into it.

## Install

Shveba needs macOS 27.

1. Download the DMG from the [Releases page](https://github.com/iosebi2899/shveba/releases) and open it.
2. Drag Shveba into Applications and open it from there.
3. macOS says it could not verify Shveba. Click **Done**.
4. Go to **System Settings > Privacy & Security** and click **Open Anyway** next to Shveba.

Or install it with Homebrew, then open it and follow steps 3 and 4:

```sh
brew install --cask iosebi2899/tap/shveba
```

You do steps 3 and 4 once. See [Distribution Notes](#distribution-notes) for the reason.

## Menu

Click the drop in the menu bar to:

- See how long is left until each break.
- Start either break now.
- Pause and resume.
- Turn reminders on or off.
- Open the settings.
- Quit.

## Settings

| Setting | Default |
| --- | ---: |
| Look Away interval | 20 min |
| Look Away duration | 20 sec |
| Stand Up interval | 90 min |
| Stand Up duration | 2 min |
| Background | My Wallpaper |
| Clock | Countdown |
| Eye facts | On |
| Rain on the glass | Off |
| Water drop sounds | On |
| Pause during calls | On |
| Pause while the screen is shared or recorded | On |
| Snooze duration | 5 min |
| Open at login | Off |

## Build

Requirements:

- macOS 27
- Xcode Command Line Tools (Xcode itself is not needed)

Build and run the app:

```sh
./scripts/build.sh
open build/Shveba.app
```

Run the tests:

```sh
swift test
```

## Release DMG

The app version is stored in `Resources/Info.plist`.

```sh
./scripts/release.sh
```

The DMG is written to `dist/`. The script also prints its checksum, which goes into the Homebrew cask in
`packaging/shveba.rb`.

## How It Works

- `Sources/ShvebaCore`: the timing rules, free of clocks and UI, covered by the tests.
- `Sources/Shveba/System`: the timer, preferences, and call and screen sharing detection.
- `Sources/Shveba/Water` and `Resources/Water.metal`: the water, the clock and the wallpaper, drawn with Metal. They
  are loaded just before a break and freed after it.
- `Sources/Shveba/Break` and `Sources/Shveba/Menu`: SwiftUI with the system's Liquid Glass controls.

`./scripts/build.sh --snapshot` makes a build that can write its screens to PNG files; see
`Sources/Shveba/System/Snapshot.swift`.

## Distribution Notes

Shveba is signed ad hoc. It is not registered with Apple's paid developer program or notarized, which is why macOS asks
you to approve it the first time.

## Credits

Shveba was inspired by [Eye Break](https://github.com/davideagostini/eye-break) by
[Davide Agostini](https://github.com/davideagostini). The idea of a quiet menu bar app with short eye breaks and longer
stand breaks comes from there, and this README follows the layout of theirs. Thank you, Davide!

Shveba is a separate project with its own code.

## License

[MIT](LICENSE)
