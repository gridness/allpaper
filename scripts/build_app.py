#!/usr/bin/env python3
# SPDX-License-Identifier: LicenseRef-KPLNC-1.0

import argparse
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import platform
import plistlib
import shutil
import subprocess
from tempfile import TemporaryDirectory


ROOT = Path(__file__).resolve().parent.parent


def build_icons(bundle, staging):
    resources = bundle / "Contents" / "Resources"
    resources.mkdir(parents=True, exist_ok=True)

    iconset = ROOT / "Resources" / "AppIcon.iconset"
    if iconset.is_dir():
        subprocess.run([
            "/usr/bin/iconutil", "--convert", "icns",
            str(iconset), "--output", str(resources / "AppIcon.icns"),
        ], check=True)

    icon_bundle = ROOT / "Resources" / "Allpaper.icon"
    if not icon_bundle.is_dir():
        return
    sdk_version = subprocess.check_output(
        ["/usr/bin/xcrun", "--sdk", "macosx", "--show-sdk-version"], text=True,
    ).strip()
    if int(sdk_version.split(".")[0]) < 26:
        return
    actool_lookup = subprocess.run(
        ["/usr/bin/xcrun", "--find", "actool"], capture_output=True, text=True,
    )
    if actool_lookup.returncode != 0:
        return
    actool = actool_lookup.stdout.strip()
    partial_plist = staging / "icon-info.plist"
    subprocess.run([
        actool, str(icon_bundle),
        "--compile", str(resources),
        "--output-format", "human-readable-text",
        "--notices", "--warnings", "--errors",
        "--output-partial-info-plist", str(partial_plist),
        "--app-icon", "Allpaper",
        "--include-all-app-icons",
        "--enable-on-demand-resources", "NO",
        "--enable-icon-stack-fallback-generation=disabled",
        "--development-region", "en",
        "--target-device", "mac",
        "--minimum-deployment-target", "26.0",
        "--platform", "macosx",
    ], check=True)
    if partial_plist.is_file():
        info_path = bundle / "Contents" / "Info.plist"
        info = plistlib.loads(info_path.read_bytes())
        icon_info = plistlib.loads(partial_plist.read_bytes())
        # Preserve CFBundleIconFile = AppIcon for macOS 13-25 fallback; only adopt CFBundleIconName for Assets.car.
        if "CFBundleIconName" in icon_info:
            info["CFBundleIconName"] = icon_info["CFBundleIconName"]
        info_path.write_bytes(plistlib.dumps(info))


def build_completions(bundle, executable):
    completions = bundle / "Contents" / "Resources" / "completions"
    completions.mkdir(parents=True, exist_ok=True)
    for shell, filename in (
        ("bash", "allpaper.bash"),
        ("zsh", "_allpaper"),
        ("fish", "allpaper.fish"),
    ):
        script = subprocess.check_output([str(executable), "completions", shell], text=True)
        (completions / filename).write_text(script, encoding="utf-8")


def build_skill(bundle):
    source = ROOT / "skills" / "allpaper" / "SKILL.md"
    if not source.is_file():
        raise SystemExit(f"Missing bundled skill file: {source}")
    destination = bundle / "Contents" / "Resources" / "skills" / "allpaper"
    destination.mkdir(parents=True, exist_ok=True)
    shutil.copy2(source, destination / "SKILL.md")


def build_wallpaper_extension(bundle, staging, module_cache_dir, power_benchmark=False):
    sdk_version = subprocess.check_output(
        ["/usr/bin/xcrun", "--sdk", "macosx", "--show-sdk-version"], text=True,
    ).strip()
    if int(sdk_version.split(".")[0]) < 26:
        if power_benchmark:
            raise SystemExit("The power benchmark requires the macOS 26 SDK or later.")
        return

    source = ROOT / "Sources" / "AllpaperWallpaperExtension"
    shared = ROOT / "Sources" / "AllpaperApp"
    name = "AllpaperWallpaperExtension"
    extension = bundle / "Contents" / "Extensions" / f"{name}.appex"
    macos = extension / "Contents" / "MacOS"
    macos.mkdir(parents=True)
    module_cache_dir.mkdir(parents=True, exist_ok=True)
    swift_flags = ["-DALLPAPER_POWER_BENCHMARK"] if power_benchmark else []
    subprocess.run([
        "/usr/bin/xcrun", "--sdk", "macosx", "swiftc",
        "-O", "-gnone", "-parse-as-library", "-application-extension",
        "-target", "arm64-apple-macosx26.0",
        *swift_flags,
        "-module-cache-path", str(module_cache_dir),
        "-module-name", name, "-import-objc-header", str(source / "WallpaperBridge.h"),
        # Use the system extension entry point to initialize ExtensionFoundation
        # before it calls the Swift AppExtension entry point.
        "-Xlinker", "-e", "-Xlinker", "_NSExtensionMain",
        str(source / "WallpaperExtension.swift"), str(source / "WallpaperPlayback.swift"),
        str(shared / "NativeWallpaperFiles.swift"), str(shared / "Media.swift"),
        str(shared / "GIFPlayback.swift"), str(shared / "LoopingVideo.swift"),
        str(shared / "GamingPause.swift"),
        "-o", str(macos / name),
    ], check=True)

    app_info = plistlib.loads((ROOT / "Info.plist").read_bytes())
    (macos.parent / "Info.plist").write_bytes(plistlib.dumps({
        "CFBundleExecutable": name,
        "CFBundleIdentifier": "com.gridness.allpaper.wallpaper",
        "CFBundleName": "Allpaper Wallpaper",
        "CFBundlePackageType": "XPC!",
        "CFBundleSupportedPlatforms": ["MacOSX"],
        "CFBundleShortVersionString": app_info["CFBundleShortVersionString"],
        "CFBundleVersion": app_info["CFBundleVersion"],
        "LSMinimumSystemVersion": "26.0",
        "EXAppExtensionAttributes": {"EXExtensionPointIdentifier": "com.apple.wallpaper"},
    }))
    entitlements = staging / "WallpaperExtension.entitlements"
    entitlements.write_bytes(plistlib.dumps({
        "com.apple.security.app-sandbox": True,
        "com.apple.security.temporary-exception.files.home-relative-path.read-only": [
            "/Library/Application Support/com.gridness.allpaper/NativeWallpaper/",
        ],
    }))
    subprocess.run([
        "/usr/bin/codesign", "--force", "--sign", "-", "--entitlements", str(entitlements), extension,
    ], check=True)


def find_sparkle_framework(binaries, swift_scratch):
    direct = binaries / "Sparkle.framework"
    if direct.is_dir():
        return direct
    for candidate in sorted(swift_scratch.glob("artifacts/**/Sparkle.xcframework/macos-*/Sparkle.framework")):
        if candidate.is_dir():
            return candidate
    raise SystemExit(f"Could not locate Sparkle.framework in {binaries} or {swift_scratch}.")


def embed_sparkle(bundle, binaries, swift_scratch):
    sparkle_src = find_sparkle_framework(binaries, swift_scratch)
    frameworks = bundle / "Contents" / "Frameworks"
    frameworks.mkdir(parents=True, exist_ok=True)
    sparkle_dst = frameworks / "Sparkle.framework"
    subprocess.run(["/usr/bin/ditto", str(sparkle_src), str(sparkle_dst)], check=True)

    # Ad-hoc sign nested Sparkle components inside-out without clobbering XPC bundle identifiers.
    sparkle_b = sparkle_dst / "Versions" / "B"
    for nested in (
        sparkle_b / "XPCServices" / "Installer.xpc",
        sparkle_b / "XPCServices" / "Downloader.xpc",
        sparkle_b / "Autoupdate",
        sparkle_b / "Updater.app",
        sparkle_dst,
    ):
        if nested.exists():
            subprocess.run(["/usr/bin/codesign", "--force", "--sign", "-", str(nested)], check=True)


def ensure_frameworks_rpath(executable):
    rpath = "@executable_path/../Frameworks"
    load_cmds = subprocess.check_output(["/usr/bin/otool", "-l", str(executable)], text=True)
    if rpath not in load_cmds:
        subprocess.run(
            ["/usr/bin/install_name_tool", "-add_rpath", rpath, str(executable)],
            check=True,
        )


def run_swift_build(swift_scratch, configuration, power_benchmark=False):
    # ASVS 1.2.5. Pass paths as arguments without evaluating shell code.
    swift_build = [
        "/usr/bin/xcrun", "swift", "build", "--configuration", configuration,
        "--arch", "arm64",
        "--build-system", "native", "--scratch-path", str(swift_scratch),
        "--disable-sandbox", "--disable-index-store",
    ]
    if configuration == "release":
        swift_build.extend(["-Xswiftc", "-gnone"])
    if power_benchmark:
        swift_build.extend(["-Xswiftc", "-DALLPAPER_POWER_BENCHMARK"])
    subprocess.run(swift_build, cwd=ROOT, check=True)
    candidate = swift_scratch / "arm64-apple-macosx" / configuration
    if (candidate / "AllpaperApp").is_file() and (candidate / "allpaper").is_file():
        return candidate
    return Path(subprocess.check_output(
        swift_build + ["--show-bin-path"], cwd=ROOT, text=True,
    ).strip())


def build(output, power_benchmark=False, scratch_path=None, configuration="release"):
    if platform.machine() != "arm64":
        raise SystemExit("Build Allpaper in a native arm64 shell on an Apple Silicon Mac.")
    subprocess.run(["/usr/bin/plutil", "-lint", str(ROOT / "Info.plist")], check=True, stdout=subprocess.DEVNULL)
    output.mkdir(parents=True, exist_ok=True)
    # ASVS 5.3.2. Bundle paths use fixed names inside a generated build directory.
    with TemporaryDirectory(prefix="allpaper-build-", dir=output) as staging:
        staging = Path(staging)
        swift_scratch = scratch_path.resolve() if scratch_path else staging / "swift"
        ext_module_cache = swift_scratch / "extension-modules"

        bundle = staging / "Allpaper.app"
        macos = bundle / "Contents" / "MacOS"
        macos.mkdir(parents=True)
        shutil.copy2(ROOT / "Info.plist", macos.parent / "Info.plist")

        # Run independent build phases concurrently: SwiftPM targets, icon/Assets.car compilation, and appex.
        with ThreadPoolExecutor(max_workers=3) as pool:
            swift_future = pool.submit(run_swift_build, swift_scratch, configuration, power_benchmark)
            icons_future = pool.submit(build_icons, bundle, staging)
            ext_future = pool.submit(
                build_wallpaper_extension, bundle, staging, ext_module_cache, power_benchmark,
            )
            binaries = swift_future.result()
            icons_future.result()
            ext_future.result()

        embed_sparkle(bundle, binaries, swift_scratch)
        for name in ("AllpaperApp", "allpaper"):
            executable = macos / name
            shutil.copy2(binaries / name, executable)
            if name == "AllpaperApp":
                ensure_frameworks_rpath(executable)
            subprocess.run(["/usr/bin/codesign", "--force", "--sign", "-", executable], check=True)
        build_completions(bundle, macos / "allpaper")
        build_skill(bundle)
        subprocess.run(["/usr/bin/codesign", "--force", "--sign", "-", bundle], check=True)
        subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", bundle], check=True)

        destination = output / bundle.name
        if destination.exists() or destination.is_symlink():
            raise SystemExit(f"{destination} already exists. Choose a new output directory.")
        bundle.rename(destination)
        print(destination)


def main():
    parser = argparse.ArgumentParser(description="Build and ad-hoc sign Allpaper.app.")
    parser.add_argument("--output", type=Path, default=ROOT / "dist")
    parser.add_argument("--scratch-path", type=Path, default=None, help="Persistent SwiftPM scratch path for build caching.")
    parser.add_argument("--configuration", choices=("release", "debug"), default="release")
    parser.add_argument("--power-benchmark", action="store_true", help="Enable the static-frame test fixture.")
    args = parser.parse_args()
    build(args.output.resolve(), args.power_benchmark, args.scratch_path, args.configuration)


if __name__ == "__main__":
    main()
