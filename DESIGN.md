---
name: Allpaper
description: Offset-print two-ink risograph app identity and native macOS menu-bar utility for continuous animated wallpapers.
colors:
  cobalt-ink: "#26569e"
  rose-ink: "#d85f81"
  overprint-plum: "#3f3675"
  cobalt-plate: "#2c6cda"
  rose-plate: "#fc6c9e"
  rag-paper: "#ddd7c9"
  rag-paper-dark: "#c8c0b0"
  paper-fiber: "#4a3f31"
  playback-black: "#000000"
rounded:
  frame: "36px"
  squircle: "184px"
spacing:
  stroke: "18px"
  offset-y: "85px"
  offset-x: "100px"
components:
  app-icon-tile:
    backgroundColor: "{colors.rag-paper}"
    rounded: "{rounded.squircle}"
    padding: "{spacing.offset-x}"
    size: "1024px"
  app-icon-tile-dark:
    backgroundColor: "{colors.rag-paper-dark}"
  ink-frame-front:
    backgroundColor: "{colors.cobalt-plate}"
    rounded: "{rounded.frame}"
    width: "669px"
    height: "652px"
  ink-frame-back:
    backgroundColor: "{colors.rose-plate}"
    rounded: "{rounded.frame}"
    width: "670px"
    height: "653px"
  menu-bar-status-item:
    size: "22px"
  wallpaper-stage:
    backgroundColor: "{colors.playback-black}"
---

# Design System: Allpaper

## Overview

**Creative North Star: "The Offset Print"**

Allpaper's visual identity draws from small-press two-ink risograph printing pulled deliberately out of register (`posters-covers-sleeves-risograph-zine-cover`). Two translucent spot-ink wallpaper frames, fluorescent rose and medium cobalt, print slightly shifted across uncoated warm rag paper. Where the two passes overlap, multiply ink blending creates deep plum-violet along a continuous sweeping wave, turning ink misregistration itself into frame-to-frame motion across desktop and lock screen.

Outside the app icon, Allpaper stays invisible and native. It runs as a background accessory utility (`LSUIElement = true`, `.accessory` activation policy) with no Dock icon, no settings window, and no custom UI stylesheets. The menu bar keeps the monochrome macOS template SF Symbol `photo.on.rectangle.angled`, menus and file pickers come straight from AppKit, and the playback stage sits borderless behind desktop icons on pure black.

This identity rejects glowing RGB wallpaper-engine swirls, dark gamer backdrops, generic stock mountain tiles, play-button triangles, and fake miniature desktop chrome. The icon ships as both a layered macOS 26+ Liquid Glass bundle (`Resources/Allpaper.icon`) compiled via `actool` into `Assets.car` and a 10-size fallback raster set (`Resources/AppIcon.iconset`) compiled via `iconutil` into `AppIcon.icns`, so Xcode-free Command Line Tools builds and macOS 13 through 27 stay aligned.

**Key Characteristics:**
- Uncoated warm rag paper stock (`#ddd7c9` light, `#c8c0b0` dark) carrying organic umber fiber grain (`#4a3f31`).
- Two shifted risograph ink plates (`#fc6c9e` rose, `#2c6cda` cobalt) composited in `multiply` mode to print as `#d85f81`, `#26569e`, and emergent `#3f3675` overprint plum.
- Bold vertically sheared dual frames (`-13.2°` rail slope, `18px` stroke on `1024px` canvas) engineered to stay crisp at `16px` Finder list and `32px` Spotlight sizes.
- Strictly zero typography, zero play triangles, and zero fake UI chrome on the icon tile.
- Pure native AppKit chrome (`NSMenu`, `NSOpenPanel`, `NSAlert`) paired with a monochrome menu bar template symbol and an unstyled UTF-8 CLI.

## Colors

A tactile paper-and-spot-ink palette where two primary ink passes generate a third overprint color through multiply absorption rather than flat fills.

### Primary
- **Cobalt Ink** (`#26569e`): Front printed frame color as perceived on warm rag paper in `Resources/AppIcon.iconset`, carrying the forward desktop plane and solid lower horizon anchor.
- **Cobalt Plate** (`#2c6cda`): Pre-lifted source ink stored in `Resources/Allpaper.icon/Assets/cobalt-frame.png`. Brighter than the printed appearance so `multiply` compositing over `#ddd7c9` rag paper settles onto Cobalt Ink (`#26569e`).

### Secondary
- **Rose Ink** (`#d85f81`): Back printed frame color as perceived on warm rag paper in `Resources/AppIcon.iconset`, carrying the trailing motion plane and upper halftone wave.
- **Rose Plate** (`#fc6c9e`): Pre-lifted source ink stored in `Resources/Allpaper.icon/Assets/rose-frame.png`. Brighter than the printed appearance so `multiply` compositing over `#ddd7c9` rag paper settles onto Rose Ink (`#d85f81`).

### Tertiary
- **Overprint Plum** (`#3f3675`): Emergent deep plum-violet formed strictly where `Front Frame` multiplies over `Back Frame` in the central wave overlap. Halftone dot falloff bridges this core overlap through mid-plum tones (`#6b3e8c`) back into warm paper.

### Neutral
- **Warm Rag Paper** (`#ddd7c9`): Normative light-mode tile fill (`srgb:0.86667,0.84314,0.78824,1.00000` in `Resources/Allpaper.icon/icon.json`).
- **Warm Rag Paper Dark** (`#c8c0b0`): Attenuated macOS Dark Mode tile fill (`srgb:0.78431,0.75294,0.69020,1.00000` in `Resources/Allpaper.icon/icon.json`) that dims the paper base without muting ink contrast.
- **Paper Fiber** (`#4a3f31`): Fine dark-umber cellulose speckle pigment in `Resources/Allpaper.icon/Assets/paper-grain.png`, composited at `0.65` opacity in light mode and `0.50` in Dark Mode.
- **Playback Black** (`#000000`): Backing layer (`NSColor.black.cgColor` in `DesktopWallpaper.swift` and `WallpaperPlayback.swift`) beneath borderless desktop and lock-screen media so aspect-ratio boundaries or cold starts never flash light.

Note on direction-contract landing: the initial brief targeted `#e95782` rose, `#1e52a8` cobalt, and `#6b3e8c` plum on `#ddd7c9` paper. In the shipped build, rag paper landed exact (`#ddd7c9` light, `#c8c0b0` dark), while multiply absorption on uncoated stock pulled the dense printed inks slightly deeper (`#d85f81` rose, `#26569e` cobalt, `#3f3675` dense overprint), with `#6b3e8c` appearing across the halftone midtones.

### Named Rules
**The Two-Ink Overprint Rule.** Never introduce a fourth chromatic accent or paint plum as an isolated flat fill. Every purple tone in the system must arise physically from overlapping the rose and cobalt passes in `multiply` mode.

**The Multiply Lift Rule.** Any raster ink plate authored for a `multiply` group inside `Resources/Allpaper.icon/icon.json` must use lifted plate values (`#2c6cda` cobalt, `#fc6c9e` rose) instead of the printed hexes (`#26569e`, `#d85f81`), compensating for the roughly 15% luminance absorbed by `#ddd7c9` rag paper.

## Typography

Allpaper defines no custom font tokens in code, so `typography` is omitted from frontmatter. The app icon carries zero text, native AppKit chrome inherits macOS system typography (SF Pro defaults with zero `NSFont` overrides in `Sources/AllpaperApp/AllpaperApp.swift`), and the `allpaper` CLI prints plain unstyled UTF-8 text in the user's terminal monospace face.

### Hierarchy
- **Menu Bar Commands** (`NSMenu`, system default weight and size): Five concise action labels (`Choose Wallpaper…`, `Pause` or `Resume`, `Animate on Lock Screen`, `Use System Wallpaper`, and `Quit Allpaper` with `⌘Q`).
- **Warning Dialog Title and Body** (`NSAlert`, `.warning` style): Fixed `"Allpaper"` title in `messageText` paired with a single localized sentence in `informativeText`.
- **CLI Status Report** (`allpaper status`, unstyled terminal monospace): Plain multi-line output reporting playback state (`Playing`, `Paused`, `Paused for Game Mode on battery`, `Idle`), active file path, and lock-screen state with no ANSI escape codes or box borders.

### Named Rules
**The Mute Icon Rule.** Keep all app icon tiles and emblem derivatives completely free of letterforms, monograms, and version badges; the dual-frame silhouette must read cleanly at `16px` without a single character.

## Elevation & Depth

Depth separates physical paper stock from translucent ink planes while keeping the playback runtime completely flat behind desktop icons.

- **macOS 26+ Liquid Glass Stack (`Resources/Allpaper.icon/icon.json`):** Three ordered layer groups stack over the solid rag paper base. `Paper Grain` stays flat against the stock (`glass: false`, `specular: false`, `shadow.kind: "none"`). Both `Back Frame` (`rose-frame.png`) and `Front Frame` (`cobalt-frame.png`) run in `multiply` blend mode with `glass: true`, `lighting: "individual"`, and `specular: true`, separated by gentle neutral drop shadows and low translucency (`0.10` back, `0.12` front) so system lighting grazes the frame borders without glossing over the matte paper.
- **Fallback Icon Raster (`Resources/AppIcon.iconset`):** Flattened continuous squircle seated on a single soft downward contact shadow, preserving tactile lift on macOS 13 through 25 Finder and Spotlight rows.
- **Desktop and Lock-Screen Stage:** Zero elevation chrome. The borderless `NSWindow` sits at `CGWindowLevelForKey(.desktopIconWindow) - 1` directly beneath macOS desktop icons.

**Shadow Vocabulary:**
- `icon-contact`: `0 10px 24px rgba(19, 19, 13, 0.31)` at `1024px` canvas scale, feathering `33px` below the bottom edge of the flattened `AppIcon.iconset` squircle tile.
- `glass-front-frame`: `kind: "neutral", opacity: 0.22` in `icon.json`, lifting `Front Frame` (`cobalt-frame.png`) subtly above the rose overprint plane.
- `glass-back-frame`: `kind: "neutral", opacity: 0.18` in `icon.json`, lifting `Back Frame` (`rose-frame.png`) subtly above the dry rag paper base.

### Named Rules
**The Dry Paper Rule.** `Paper Grain` never receives glass refraction, specular highlights, or shadows (`glass: false`, `specular: false`, `shadow.kind: "none"`). Glass depth belongs solely to the two ink frames so the tile reads as ink over uncoated rag paper rather than sealed acrylic.

## Shapes

- **Outer Tile Silhouette:** Standard Apple macOS continuous squircle (`824px` by `824px` inside a `1024px` master canvas, `100px` transparent safe margin on all four edges, `184px` continuous corner radius equal to `22.3%` of tile width). `Resources/Allpaper.icon/icon.json` declares `supported-platforms.squares: ["macOS"]` so macOS 26+ applies the system squircle mask natively.
- **Dual Sheared Ink Frames:** Two matched rounded-rectangle frames (`670px` by `653px` back rose frame, `669px` by `652px` front cobalt frame, `36px` outer corner radius, `18px` perimeter stroke weight). Left and right vertical rails stay strictly upright (`0°`), while top and bottom rails shear upward left-to-right at `-13.2°`. `Front Frame` offsets `+100px` right (`+9.8%`) and `+85px` down (`+8.3%`) from `Back Frame`.
- **Internal Wave and Halftone Fill:** Each frame contains a smooth S-curve horizon wave anchored by a solid ink base band and topped by diagonal open halftone dots that fade toward the top rail, letting warm rag paper breathe through the upper half of each plane.
- **Menu Bar Symbol:** Native macOS template SF Symbol `photo.on.rectangle.angled` (`isTemplate = true`, Unicode fallback `◫`), echoing the angled overlapping frames in 1-bit system monochrome.

## Components

### App Icon: Liquid Glass Stack (`Resources/Allpaper.icon`)
Layered risograph tile compiled via `actool` into `Assets.car` (`CFBundleIconName = Allpaper`) on macOS 26+ SDKs with Xcode installed.
- **Shape and canvas:** `1024px` square source layers masked natively to the macOS squircle (`supported-platforms.squares: ["macOS"]`).
- **Color roles and layers:** Base fill `#ddd7c9` (light) and `#c8c0b0` (Dark Mode). `Paper Grain` at `0.65` opacity (light) and `0.50` (Dark Mode), non-glass. `Back Frame` (`#fc6c9e` plate) and `Front Frame` (`#2c6cda` plate) in `multiply` mode with `glass: true`, `lighting: "individual"`, and `specular: true`.
- **States:** Automatic macOS Light Mode and Dark Mode appearance specializations via `fill-specializations` and `opacity-specializations`, plus system Liquid Glass specular response.

### App Icon: Fallback Raster Set (`Resources/AppIcon.iconset`)
Ten pre-composited RGBA PNGs (`16x16` through `512x512@2x`) compiled via `iconutil` into `AppIcon.icns` (`CFBundleIconFile = AppIcon`) for macOS 13 through 25 and Command Line Tools builds.
- **Shape and padding:** `824px` continuous squircle (`184px` radius) centered on `1024px` with `100px` transparent margin and `icon-contact` shadow (`rgba(19, 19, 13, 0.31)` max alpha beneath bottom edge).
- **Color roles:** Baked printed tones (`#ddd7c9` paper, `#d85f81` rose, `#26569e` cobalt, `#3f3675` overprint plum).
- **States:** Static single appearance (`.icns` does not carry Dark Mode fill switching; light rag paper tile holds strong contrast against both Finder light and dark surfaces).

### Dual Ink Frames (`Back Frame` and `Front Frame`)
Signature graphic motif representing paper and unbroken frame-to-frame wallpaper playback.
- **Shape:** Vertically sheared (`-13.2°`) rounded rectangles (`670px` by `653px` back, `669px` by `652px` front, `36px` corner radius, `18px` stroke), offset by `(+100px, +85px)`.
- **Color roles:** `Back Frame` carries Rose Plate (`#fc6c9e`), `Front Frame` carries Cobalt Plate (`#2c6cda`), and their overlap produces Overprint Plum (`#3f3675`) in `multiply` mode.
- **Layer depth:** `Back Frame` uses neutral shadow `0.18` and translucency `0.10`; `Front Frame` uses neutral shadow `0.22` and translucency `0.12`.

### Menu Bar Status Item (`NSStatusItem`)
Quiet monochrome entry point living permanently in the macOS menu bar while Allpaper runs.
- **Shape and size:** `NSStatusItem.squareLength` (system `22px` bar height), rendering `photo.on.rectangle.angled` (`isTemplate = true`) with Unicode `"◫"` fallback and `"Allpaper"` tooltip.
- **States:** Standard macOS template tinting across light menu bars, dark menu bars, tinted wallpaper backdrops, and pressed menu-open highlights.

### Status Dropdown Menu (`NSMenu`)
Five-action native utility menu controlling playback without opening a window.
- **Items:** `Choose Wallpaper…`, `Pause` (toggles label to `Resume`), `Animate on Lock Screen`, `Use System Wallpaper`, system separator, and `Quit Allpaper` (`⌘Q`).
- **States:** `autoenablesItems = false`. `Pause`/`Resume` and `Use System Wallpaper` disable when no wallpaper is selected (`selection == nil`). `Animate on Lock Screen` disables on macOS `< 26` (`!LockScreenWallpaper.supported`), shows a native `.on`/`.off` checkmark for preference state, and exposes live extension status in `toolTip`.

### Wallpaper Picker and Warning Alert (`NSOpenPanel` and `NSAlert`)
System modal sheets invoked only on explicit selection or unrecoverable error.
- **File picker:** Single-file `NSOpenPanel` titled `"Choose Wallpaper"` with `"Set Wallpaper"` primary action, restricted to `.gif`, `.mpeg4Movie`, and `.quickTimeMovie`, reopening the last selected directory.
- **Warning dialog:** Modal `NSAlert` (`.warning` style) displaying the Allpaper app icon, `"Allpaper"` heading, and single-sentence localized error text.

### Desktop and Lock-Screen Playback Stage
Zero-chrome media canvas behind desktop icons and across the macOS 26+ lock screen.
- **Color role and placement:** Solid Playback Black (`#000000`) layer inside a borderless screen-sized `NSWindow` at `CGWindowLevelForKey(.desktopIconWindow) - 1`, paired with `AllpaperWallpaperExtension.appex` (`com.apple.wallpaper`) on a shared playback clock.
- **States:** Playing at source timing, user-paused, or auto-paused immediately on display sleep, covered windows, inactive sessions, or Game Mode on battery.

## Do's and Don'ts

### Do:
- **Do** keep the uncoated rag paper base at `#ddd7c9` in light mode and `#c8c0b0` in Dark Mode (`Resources/Allpaper.icon/icon.json`), with `Paper Grain` at `0.65` light and `0.50` dark opacity.
- **Do** author `Allpaper.icon` multiply layers with lifted plate colors (`#2c6cda` cobalt, `#fc6c9e` rose) so composite printing over `#ddd7c9` lands near `#26569e` cobalt, `#d85f81` rose, and `#3f3675` overprint plum.
- **Do** preserve the Apple macOS icon grid (`824px` continuous squircle, `184px` radius, `100px` safe margin on `1024px`) and build both `AppIcon.icns` and `Allpaper.icon` in `scripts/build_app.py`.
- **Do** maintain strict vertical side rails (`0°`), `-13.2°` top and bottom rail shear, `18px` frame strokes, and the `(+100px, +85px)` misregistration offset so the dual-frame overlap stays recognizable down to `16px` and `32px`.
- **Do** keep the menu bar on the system template SF Symbol `photo.on.rectangle.angled` (`isTemplate = true`) and delegate all menus, file pickers, and warning dialogs to standard AppKit controls.

### Don't:
- **Don't** place text, monograms, play-button triangles, fake desktop icons, or miniature UI chrome anywhere on the app icon.
- **Don't** introduce glowing RGB swirls, dark gamer aesthetics, neon drop shadows, or generic stock mountain landscapes into Allpaper branding.
- **Don't** enable `glass: true`, `specular: true`, or shadows on `Paper Grain`; glass refraction belongs exclusively on `Back Frame` and `Front Frame`.
- **Don't** paint Overprint Plum (`#3f3675`) as an independent ink pass outside the rose-and-cobalt overlap zone, or remove `CFBundleIconFile = AppIcon` when injecting `CFBundleIconName = Allpaper` during `actool` builds.
- **Don't** replace the monochrome menu bar template glyph with custom color artwork, add a custom settings window without clear product need, or disable `LSUIElement = true`.
