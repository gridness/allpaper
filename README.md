# Allpaper

Allpaper plays a local GIF, MP4, or MOV behind your macOS desktop icons. It runs in the menu bar and can also be controlled from a terminal. Requires an Apple Silicon Mac running macOS 13 or later.

## Install

```sh
brew install --cask gridness/oosama/allpaper
xattr -dr com.apple.quarantine /Applications/Allpaper.app
allpaper start
```

This installs `/Applications/Allpaper.app`, the `allpaper` CLI, and shell completions for Bash, Zsh, and Fish. Because builds are ad-hoc signed without an Apple Developer certificate, clearing the quarantine attribute avoids Gatekeeper prompts on first launch. You can also open Allpaper from Applications or Spotlight, or download the DMG from [GitHub Releases](https://github.com/gridness/allpaper/releases).

Open the Allpaper menu bar icon to choose a wallpaper, pause or resume it, check for updates, or return to your system wallpaper. Allpaper checks for EdDSA-signed updates automatically via Sparkle and remembers your last selection and pause state. Quit Allpaper to reveal your system wallpaper.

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

The Homebrew cask installs Tab completions for Bash, Zsh, and Fish. To generate a script for a manual installation, run `allpaper completions bash`, `allpaper completions zsh`, or `allpaper completions fish`.

## Agent skill

Allpaper includes an agent skill at [`skills/allpaper/SKILL.md`](skills/allpaper/SKILL.md). Give your coding agent a static image or prompt, and it inspects the image, suggests subtle loopable motions for you to pick from, renders a muted HEVC or H.264 video tuned for Apple Silicon hardware decoding, and applies it with `allpaper set`.

Install or remove it directly from the CLI (defaults to `~/.agents/skills/allpaper/SKILL.md`):

```sh
allpaper skill install
allpaper skill uninstall
```

Pass `--dir <path>` to target another skill directory (for example `allpaper skill install --dir ~/.claude/skills` or `--dir .agents/skills`), and pass `--force` to replace an existing file or symlink. To inspect the bundled file without writing it, run `allpaper skill print` (or `allpaper --skill`).

You can also install it with the [Skills CLI](https://github.com/vercel-labs/skills):

```sh
npx skills add gridness/allpaper
```

## Lock screen

On macOS 26 and 27, turn on **Animate on Lock Screen** in the menu bar or run `allpaper lock-screen on`. It is off by default. Allpaper's wallpaper extension uses one playback timeline for the desktop and lock screen so locking and unlocking can continue from the current frame. Run `allpaper lock-screen status` to check whether the renderer is ready.

Allpaper restores the previous system wallpaper when you turn off the toggle, pause, clear the selection, or quit. The toggle is remembered across launches. The renderer uses macOS's wallpaper extension interface and may need an update after a macOS upgrade.

## Playback

Videos play muted through AVFoundation at their source timing. GIF playback uses each frame's original delay and repeats indefinitely. Allpaper uses 100 ms when a GIF frame has no positive delay. Playback is limited by your display's refresh rate and the Mac's ability to decode and render the file.

Allpaper pauses playback during display sleep. In desktop-only mode, it also pauses playback in inactive sessions and pauses covered wallpaper windows. Allpaper shares a single GIF decoder across displays.

On macOS 14 or later, Allpaper pauses desktop and lock-screen animation while Game Mode is active and the Mac is running on battery. Playback resumes when Game Mode ends or the Mac switches to AC power. A manual pause stays in effect until you resume it.

Allpaper reads local files in place in desktop mode. With lock-screen playback enabled, it stages a local copy for the wallpaper extension and removes the copy after restoring the previous wallpaper. GIFs can be up to 128 MiB, 10,000 frames, and 16,777,216 pixels per frame.

## Build from source

Install Apple's Command Line Tools or Xcode with Swift 6, then run the following from the repository directory. Building the lock-screen extension requires the macOS 26 SDK or later.

```sh
python3 scripts/build_app.py
python3 scripts/package_dmg.py
open dist/Allpaper.app
dist/Allpaper.app/Contents/MacOS/allpaper --help
```

## Measure wallpaper power

Build the test bundle and the Swift sampler.

```sh
python3 scripts/build_app.py --power-benchmark --output dist/power
xcrun swiftc -swift-version 6 -O -parse-as-library scripts/power_benchmark.swift -o dist/power/power-benchmark
```

Use `dist/power/power-benchmark check desktop` to check battery and display conditions before switching to the test bundle. Quit any running copy of Allpaper, launch the test bundle, and select the movie with animated lock-screen wallpapers enabled. The test build can display the first frame of the selected movie through the wallpaper extension without keeping a video player running.

Run `dist/power/power-benchmark pair dist/power/Allpaper.app desktop 1 desktop-1.json` on battery. Use pair numbers 1 through 3 in each mode. For a lock-screen pair, replace `desktop` with `lock` and use a separate output name. Start with the display awake. When prompted, lock the Mac within two minutes and leave it locked until the pair ends. Keep displays and background activity fixed within each pair. Use fixed brightness for both windows. On displays with ambient light compensation, turn off **Automatically adjust brightness** in Displays settings during the pair. The sampler keeps an awake display from idling to sleep during full runs, switches between playback and the still frame, and restores the movie. Allow a little over 30 minutes per pair.

The sampler reads whole-Mac power from IOKit in the same process as the display checks. It uses the battery's publication timestamps to build each 900-second window and records the raw intervals in the result. If the last publication crosses the end of the window, its average contributes in proportion to the time inside the window. An interrupted pair keeps any completed window in a `.partial` file.

Use the same test bundle for all six pairs. The report checks the recorded app and renderer hashes before combining results. Use `baseline APP desktop|lock OUTPUT` to measure the still frame alone. Add `--pilot` to a baseline or pair for a short diagnostic run. Run `dist/power/power-benchmark report desktop-*.json lock-*.json` to calculate the median of the three full paired differences in each mode and compare it with the 0.20 W limit.

## License

Allpaper is licensed under the King Public License No Claude 1.0 (KPLNC-1.0). [License text](LICENSE)
