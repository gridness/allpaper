# Allpaper

Allpaper plays a local GIF, MP4, or MOV behind your macOS desktop icons. It runs in the menu bar and can also be controlled from a terminal. Requires an Apple Silicon Mac running macOS 13 or later.

## Install

```sh
brew install gridness/oosama/allpaper
allpaper start
```

Open the Allpaper menu bar icon to choose a wallpaper, pause or resume it, or return to your system wallpaper. Allpaper remembers your last selection and pause state. Quit Allpaper to reveal your system wallpaper.

## Command line

```sh
allpaper set ~/Movies/loop.mp4
allpaper set ~/Pictures/animated.gif
allpaper lock-screen on
allpaper lock-screen status
allpaper lock-screen off
allpaper pause
allpaper resume
allpaper status
allpaper clear
allpaper quit
```

`set` launches Allpaper if needed. `clear` restores the system wallpaper and forgets the selection. The menu and CLI control the same app, so changes made in either are reflected in both.

Homebrew generates and installs Tab completions for Bash, Zsh, and Fish. To generate a script for a manual installation, run `allpaper completions bash`, `allpaper completions zsh`, or `allpaper completions fish`.

## Lock screen

On macOS 26 and 27, turn on **Animate on Lock Screen** in the menu bar or run `allpaper lock-screen on`. It is off by default. Allpaper's wallpaper extension uses one playback timeline for the desktop and lock screen so locking and unlocking can continue from the current frame. Run `allpaper lock-screen status` to check whether the renderer is ready.

Allpaper restores the previous system wallpaper when you turn off the toggle, pause, clear the selection, or quit. The toggle is remembered across launches. The renderer uses macOS's wallpaper extension interface and may need an update after a macOS upgrade.

## Playback

Videos play muted through AVFoundation at their source timing. GIF playback uses each frame's original delay and repeats indefinitely. Allpaper uses 100 ms when a GIF frame has no positive delay. Playback is limited by your display's refresh rate and the Mac's ability to decode and render the file.

Allpaper pauses playback during display sleep. In desktop-only mode, it also pauses playback in inactive sessions and pauses covered wallpaper windows. Allpaper shares a single GIF decoder across displays.

Allpaper reads local files in place in desktop mode. With lock-screen playback enabled, it stages a local copy for the wallpaper extension and removes the copy after restoring the previous wallpaper. GIFs can be up to 128 MiB, 10,000 frames, and 16,777,216 pixels per frame.

## Build from source

Install Apple's Command Line Tools or Xcode with Swift 6, then run the following from the repository directory. Building the lock-screen extension requires the macOS 26 SDK or later.

```sh
python3 scripts/build_app.py
open dist/Allpaper.app
dist/Allpaper.app/Contents/MacOS/allpaper --help
```

## License

Allpaper is licensed under the Mozilla Public License 2.0. [License text](LICENSE)
