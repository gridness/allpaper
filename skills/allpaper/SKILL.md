---
name: allpaper
description: Animate a static image or generate a looping wallpaper and control Allpaper on macOS. Use when the user asks to animate a wallpaper, create a looping desktop or lock-screen background, or set, pause, resume, clear, or inspect wallpapers with Allpaper.
license: LicenseRef-KPLNC-1.0
compatibility: macOS 13+ on Apple Silicon with the allpaper CLI installed.
---

# Allpaper

Allpaper plays a muted, looping local `mp4`, `mov`, or `gif` behind macOS desktop icons and, on macOS 26 and 27, across the desktop and lock screen on one timeline.

## Quick control path

When the user only wants to set an existing file or control playback, inspect `allpaper --help` for exact syntax and run the command directly. Skip the animation workflow below.

CLI facts worth knowing:

- `allpaper set <file>` launches `Allpaper.app` if it is stopped.
- Desktop mode reads the file in place; moving or deleting it breaks playback on the next launch.
- `allpaper lock-screen on` stages a full copy inside `~/Library/Application Support/com.gridness.allpaper/NativeWallpaper/` on macOS 26 and 27.
- If `allpaper` is not on `PATH`, check `/Applications/Allpaper.app/Contents/MacOS/allpaper` or tell the user to install via `brew install --cask gridness/oosama/allpaper` and stop.

## Animate a wallpaper

### 1. Inspect input and display

- Verify `command -v allpaper` succeeds (or resolve the binary path above).
- If the user passed an image path, view it directly and note its subject, composition, palette, aspect ratio, and calm focal elements.
- If the user wants a wallpaper generated from scratch, note the requested scene, mood, and palette.
- Check the main display resolution (for example with `system_profiler SPDisplaysDataType`) so the output aspect ratio matches `AVPlayerLayer`'s `resizeAspectFill` framing without awkward cropping.
- Done when you have the target resolution and either visually inspected the source image or captured the prompt.

### 2. Propose motions and wait for a choice

- Suggest 2 to 4 concrete, subtle, loopable motions grounded in the actual image or prompt (such as drifting clouds, slow water ripples, breathing lamp glow, soft mist, light rain, floating dust, rising steam, swaying foreground leaves, or slight ambient sway). Keep desktop icons and windows easy to read.
- For each option, note the visual feel and whether it runs cleanly offline or calls a cloud video model.
- Invite the user to pick one, combine options, or suggest their own idea.
- If the user already specified the exact motion, skip brainstorming and move to step 3.
- Done only after the user confirms what to animate.

### 3. Pick a backend and confirm cost

Probe local tools first:

```sh
command -v ffmpeg
xcrun --find swift
command -v python3
```

Choose the lightest backend that achieves the chosen motion:

1. **Local deterministic code (default, free, offline).** Best for procedural loops, parallax, drift, ripples, lighting shifts, snow, rain, dust, steam, and grain.
   - `ffmpeg` (install with `brew install ffmpeg` if missing) or `python3` with Pillow, NumPy, or OpenCV.
   - Swift with `CoreImage`, `Metal`, `CoreGraphics`, and `AVAssetWriter` when `ffmpeg` is absent and Command Line Tools or Xcode are installed.
2. **Local AI depth or segmentation models (opt-in).** Useful for 2.5D parallax only when the user already has the tools and weights installed. Confirm before downloading multi-gigabyte weights or video diffusion models.
3. **BYOK cloud image-to-video APIs (opt-in).** Best for realistic fire, foliage, fabric, or complex water when the user has their own API key set:
   - Luma AI Ray: `keyframes.frame0` and `keyframes.frame1` with `loop: true`.
   - Google Veo 3.1 (Gemini API): pass the same still image as both first and last frame.
   - Runway API: `promptImage` with start and end frame controls on supported models.
   - Check the provider's current pricing, state the rough cost and duration, and warn when a 720p or 1080p output will scale onto a 4K or 5K display. Wait for explicit approval before calling a paid API.

Done when backend, resolution, fps, and duration are agreed.

### 4. Render, encode, and verify the seam

- Keep loops concise, typically 4 to 12 seconds, so motion feels natural and lock-screen staged copies stay around 5 to 30 MB.
- Make the loop seamless:
  - For procedural or scripted motion, use exact periodic phase so frame `N` matches frame `0`, and export frames `0..N-1` (omitting the duplicate final frame avoids a stutter).
  - For generated clips, anchor first and last frames to the source still, apply a short symmetric crossfade over the loop seam, or use smooth ping-pong playback for gentle oscillating motion.
- Keep scratch frames in `/tmp` (or a `mktemp -d` directory) and remove them after encoding.
- Write the final clip to a persistent folder such as `~/Pictures/Allpaper/<slug>.mp4` (create the directory if needed) so it survives reboots.
- Inspect the rendered output (using `mdls` if `ffprobe` is absent) and confirm the loop seam looks smooth, extracting and comparing boundary frames when unsure:

```sh
ffprobe -v error -select_streams v:0 \
  -show_entries stream=codec_name,codec_tag_string,pix_fmt,width,height,r_frame_rate,duration \
  -of default=nw=1 ~/Pictures/Allpaper/<slug>.mp4
ffprobe -v error -select_streams a -show_entries stream=index -of csv=p=0 ~/Pictures/Allpaper/<slug>.mp4
```

Done when the final file sits in a persistent path, matches the encoding rules below, contains zero audio streams, and loops cleanly.

### 5. Apply and report

- Run `allpaper set ~/Pictures/Allpaper/<slug>.mp4` and check `allpaper status`.
- Report the saved path, resolution, fps, duration, codec, and file size.
- If relevant, note `allpaper lock-screen on` for macOS 26 and 27 lock-screen playback and `allpaper clear` to restore the previous system wallpaper.
- Done when `allpaper status` confirms the wallpaper is active.

## Encoding rules for Apple Silicon

Allpaper targets a 0.20 W battery power budget across M1 through M4+ Macs. Target fixed-function hardware decoding on every Apple Silicon chip:

- **Container.** `.mp4` or `.mov` (prefer video over `.gif`; GIF is capped at 128 MiB, 10,000 frames, and 16,777,216 pixels per frame). Avoid containers with external asset references because Allpaper loads movies with `AVAssetReferenceRestrictions.forbidAll`.
- **Codec and pixel format.** HEVC tagged `hvc1` (or H.264 as fallback) in 8-bit 4:2:0 `yuv420p` with even width and height. Prefer HEVC/H.264 over AV1 because M1 and M2 lack hardware AV1 decode. Keep 8-bit unless the user specifically asks for HDR.
- **Frame rate.** 24 or 30 fps for calm ambient motion; use 60 fps only when the user asks or motion needs it.
- **Resolution.** Match the display aspect ratio, typically 1080p to 4K rather than unbounded 6K or 8K.
- **Audio and faststart.** Strip audio (`-an`) and place metadata up front (`-movflags +faststart`).

Reference `ffmpeg` command (HEVC via VideoToolbox; swap `-c:v h264_videotoolbox` and drop `-tag:v hvc1` for H.264):

```sh
ffmpeg -hide_banner -y -framerate 24 -i "$tmp/frame_%04d.png" \
  -vf "scale=trunc(iw/2)*2:trunc(ih/2)*2" \
  -c:v hevc_videotoolbox -q:v 65 -tag:v hvc1 -pix_fmt yuv420p \
  -an -movflags +faststart ~/Pictures/Allpaper/<slug>.mp4
```

Tune `-q:v` (higher is better quality and larger file) if banding appears on smooth gradients.
