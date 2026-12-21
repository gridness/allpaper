# Product

<!-- impeccable:product-schema 1 -->

## Platform

ios

## Users

Mac power users and developers on Apple Silicon who want local animated wallpapers without heavy background apps, subscriptions, or noticeable battery drain.

## Product Purpose

Allpaper plays a local GIF, MP4, or MOV file behind macOS desktop icons and, on macOS 26 and 27, across the desktop and lock screen on one continuous playback timeline. Success means the wallpaper plays smoothly, stays invisible in the Dock, stays within a tight power budget, and stays in sync between the menu bar and the terminal.

## Positioning

Native Swift and AVFoundation desktop and lock-screen wallpaper playback with one shared timeline across lock and unlock, CLI control with shell completions, local-only files, and power-conscious pausing (display sleep, covered windows, inactive sessions, and Game Mode on battery, verified against a 0.20 W paired power budget).

## Operating Context

- Runs on Apple Silicon Macs (macOS 13+ for desktop playback; macOS 26–27 for the `com.apple.wallpaper` lock-screen extension).
- Installed via Homebrew cask (`brew install --cask gridness/oosama/allpaper`) or built from source via `python3 scripts/build_app.py`.
- Lives in the menu bar (`LSUIElement = true`, `.accessory` activation policy) and in the terminal (`allpaper set|pause|resume|status|clear|lock-screen|quit`).
- App icon appears in Finder, Spotlight, Activity Monitor, System Settings (Login Items), and `NSAlert` error dialogs; menu bar keeps the system SF Symbol `photo.on.rectangle.angled`.

## Capabilities and Constraints

- Media: local GIF (up to 128 MiB, 10,000 frames, 16,777,216 pixels/frame), MP4, and MOV played muted at source timing.
- Build constraint: `scripts/build_app.py` must remain CLI-only with zero Xcode GUI project requirement and ad-hoc signing. Author a valid `Allpaper.icon` bundle in the repo that `build_app.py` compiles into macOS 26+ Liquid Glass `Assets.car` via `actool` whenever full Xcode is present, and always fall back cleanly to `iconutil` generating `AppIcon.icns` (works on macOS 13–27 with Command Line Tools alone).
- Icon product truth: at 32px in Finder or Spotlight, signal seamless living wallpaper (motion behind desktop, one continuous timeline across desktop and lock screen). Avoid loud RGB gamer / Wallpaper Engine aesthetics, generic stock mountain-landscape tiles, literal play-button clichés, tiny fake desktop UI, and overly abstract geometry that hides what the app does.
- Distribution constraint: source-available under KPLNC-1.0, zero external runtime dependencies.
- Scope constraint for icon work: app bundle icon only; menu bar retains `photo.on.rectangle.angled`.

## Brand Commitments

- Name: Allpaper (bundle ID `com.gridness.allpaper`).
- No pre-existing logo, wordmark, or visual assets to preserve.
- Menu bar icon stays on the system SF Symbol `photo.on.rectangle.angled`.

## Evidence on Hand

- `README.md`, `Info.plist`, `Package.swift`, `scripts/build_app.py`, `scripts/power_benchmark.swift`, and `Sources/` (Swift 6 app, CLI, control socket, and wallpaper extension).
- No pre-existing artwork, screenshots, or marketing assets.

## Product Principles

- Native and quiet: behave like a built-in macOS utility, never a noisy third-party wrapper.
- One timeline, zero seam: desktop and lock screen share playback state and restore cleanly to the system wallpaper.
- Power discipline: pause whenever the wallpaper is unseen or Game Mode runs on battery; never spend energy for decoration.
- Dual fluency: menu bar and CLI are equal controls over the same running app.
- Self-contained CLI builds: source tree builds reproducible `.app` bundles from command-line tools alone.
