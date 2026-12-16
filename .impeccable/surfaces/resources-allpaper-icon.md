---
version: 1
slug: "resources-allpaper-icon"
primary_target: "Resources/Allpaper.icon"
related_targets: ["Resources/AppIcon.iconset","Info.plist","scripts/build_app.py"]
---

# Surface brief: Allpaper App Icon

## Scope & mode

- **Primary target:** `Resources/Allpaper.icon`
- **Related targets:** `Resources/AppIcon.iconset`, `Info.plist`, `scripts/build_app.py`
- **Mode:** Experience (standalone brand/identity artifact; comp-led)

## Audience, job & constraints

- **Audience:** Apple Silicon Mac power users and developers seeing Allpaper in Finder, Spotlight, Activity Monitor, Login Items, and `NSAlert` dialogs.
- **Job:** Signal seamless living wallpaper (motion behind desktop, one continuous timeline across desktop and lock screen) at 32px and hold tactile craft at 1024px.
- **Constraints:** App bundle icon only (menu bar keeps SF Symbol `photo.on.rectangle.angled`). `build_app.py` stays CLI-only: compiles `Allpaper.icon` via `actool` into macOS 26+ Liquid Glass `Assets.car` when full Xcode is installed, and falls back cleanly to `iconutil` generating `AppIcon.icns` on Command Line Tools alone. Avoid RGB gamer aesthetics, generic stock mountain tiles, play-button clichés, tiny fake desktop UI, and overly abstract geometry.

## Direction contract

- **THESIS:** Allpaper's icon owns two deliberately misregistered risograph spot-ink planes on uncoated warm rag paper — refusing both glowing Wallpaper-Engine swirls and sterile flat window clichés by turning ink offset itself into continuous motion.
- **OWN-WORLD:** Uncoated warm rag paper squircle (`#DDD7C9`) carrying fluorescent rose (`#E95782`) and medium cobalt (`#1E52A8`) spot inks that overprint into deep plum-violet (`#6B3E8C`) with visible open halftone dots; two shifted translucent planes express both "paper" and frame-to-frame desktop/lock continuity.
- **STORY:** Seeing Allpaper at 32px in Spotlight or 512px in Finder, a Mac developer recognizes a quiet, crafted native animated-wallpaper utility that stands apart from Apple's built-in icons without shouting.
- **FIRST VIEWPORT:** One centered macOS continuous squircle tile carrying two offset overlapping ink frames and an unbroken fluid wave across their violet overprint zone — crisp at 16px, 32px, and 1024px, with zero text, zero play triangles, and zero fake UI chrome.
- **FORM:** Offset Print (`posters-covers-sleeves-risograph-zine-cover`), competitive challenger chosen by user; `seed:927f2b0bf18397ad`.
- **FINISH:** "unreviewed and undocumented is unfinished; this build ends with the finish review, the verdict, DESIGN.md, and every shipping raster carrying its provenance"

## Approved comp

- **Approved comp path:** `.impeccable/mocks/decision/challenger-risograph.png` (Option 1: Angled Dual Frames; `"approved": true` recorded in `.impeccable/mocks/decision/challenger-risograph.png.json`).
- **Carry forward verbatim:** Two tilted rounded frames shifted slightly out of register on warm uncoated rag paper stock, rose and cobalt risograph spot inks overprinting into deep plum-violet along a sweeping wave curve, subtle open halftone dot grain, zero text, zero play-button cliché.
- **Do not literalize:** The `#ECEEF2` studio showcase backdrop and baked square canvas around the icon tile — shipping assets must use clean transparent margins + Apple macOS continuous squircle silhouette for `AppIcon.icns`, and clean separated foreground/background layers inside `Allpaper.icon`.
