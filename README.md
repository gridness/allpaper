# Allpaper

Allpaper plays a local GIF, MP4, or MOV behind your macOS desktop icons. It runs in the menu bar and can also be controlled from a terminal. Requires macOS 13 or later.

## Install

```sh
brew install gridness/tap/allpaper
allpaper start
```

Open the Allpaper menu bar icon to choose a wallpaper, pause or resume it, or return to your system wallpaper. Allpaper remembers your last selection and pause state. Quit Allpaper to reveal your system wallpaper.

## Command line

```sh
allpaper set ~/Movies/loop.mp4
allpaper set ~/Pictures/animated.gif
allpaper pause
allpaper resume
allpaper status
allpaper clear
allpaper quit
```

`set` launches Allpaper if needed. `clear` restores the system wallpaper and forgets the selection. The menu and CLI control the same app, so changes made in either are reflected in both.

## Playback

Videos play muted through AVFoundation at their source timing. GIF playback uses each frame's original delay and repeats indefinitely. Allpaper uses 100 ms when a GIF frame has no positive delay. Playback is limited by your display's refresh rate and the Mac's ability to decode and render the file.

Allpaper suspends playback during display sleep and inactive user sessions. It uses macOS window visibility to pause covered wallpaper windows and shares a single GIF decoder across displays. Animation runs on the desktop while Allpaper is open.

Allpaper reads local files in place. GIFs can be up to 128 MiB, 10,000 frames, and 16,777,216 pixels per frame.

## Build from source

Install Apple's Command Line Tools or Xcode with Swift 6, then run the following from the repository directory.

```sh
python3 scripts/build_app.py
open dist/Allpaper.app
dist/Allpaper.app/Contents/MacOS/allpaper --help
```

## License

Allpaper is licensed under the Mozilla Public License 2.0. [License text](LICENSE)
