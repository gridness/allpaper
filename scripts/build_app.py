#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0

import argparse
from pathlib import Path
import platform
import plistlib
import shutil
import subprocess
from tempfile import TemporaryDirectory


ROOT = Path(__file__).resolve().parent.parent


def build_wallpaper_extension(bundle, staging):
    sdk_version = subprocess.check_output(
        ["/usr/bin/xcrun", "--sdk", "macosx", "--show-sdk-version"], text=True,
    ).strip()
    if int(sdk_version.split(".")[0]) < 26:
        return

    source = ROOT / "Sources" / "AllpaperWallpaperExtension"
    shared = ROOT / "Sources" / "AllpaperApp"
    name = "AllpaperWallpaperExtension"
    extension = bundle / "Contents" / "Extensions" / f"{name}.appex"
    macos = extension / "Contents" / "MacOS"
    macos.mkdir(parents=True)
    subprocess.run([
        "/usr/bin/xcrun", "--sdk", "macosx", "swiftc",
        "-O", "-gnone", "-parse-as-library", "-application-extension",
        "-target", "arm64-apple-macosx26.0",
        "-module-cache-path", str(staging / "extension-modules"),
        "-module-name", name, "-import-objc-header", str(source / "WallpaperBridge.h"),
        # Use the system extension entry point to initialize ExtensionFoundation
        # before it calls the Swift AppExtension entry point.
        "-Xlinker", "-e", "-Xlinker", "_NSExtensionMain",
        str(source / "WallpaperExtension.swift"), str(source / "WallpaperPlayback.swift"),
        str(shared / "NativeWallpaperFiles.swift"), str(shared / "Media.swift"), str(shared / "GIFPlayback.swift"),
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


def build(output):
    if platform.machine() != "arm64":
        raise SystemExit("Build Allpaper in a native arm64 shell on an Apple Silicon Mac.")
    output.mkdir(parents=True, exist_ok=True)
    # ASVS 5.3.2. Bundle paths use fixed names inside a generated build directory.
    with TemporaryDirectory(prefix="allpaper-build-", dir=output) as staging:
        staging = Path(staging)
        # ASVS 1.2.5. Pass paths as arguments without evaluating shell code.
        swift_build = [
            "/usr/bin/xcrun", "swift", "build", "--configuration", "release",
            "--arch", "arm64",
            "--build-system", "native", "--scratch-path", str(staging / "swift"),
            "--disable-sandbox", "-Xswiftc", "-gnone",
        ]
        subprocess.run(swift_build, cwd=ROOT, check=True)
        binaries = Path(subprocess.check_output(
            swift_build + ["--show-bin-path"], cwd=ROOT, text=True,
        ).strip())

        bundle = staging / "Allpaper.app"
        macos = bundle / "Contents" / "MacOS"
        macos.mkdir(parents=True)
        shutil.copy2(ROOT / "Info.plist", macos.parent / "Info.plist")
        for name in ("AllpaperApp", "allpaper"):
            executable = macos / name
            shutil.copy2(binaries / name, executable)
            subprocess.run(["/usr/bin/codesign", "--force", "--sign", "-", executable], check=True)
        build_wallpaper_extension(bundle, staging)
        subprocess.run(["/usr/bin/codesign", "--force", "--sign", "-", bundle], check=True)

        destination = output / bundle.name
        if destination.exists() or destination.is_symlink():
            raise SystemExit(f"{destination} already exists. Choose a new output directory.")
        bundle.rename(destination)
        print(destination)


def main():
    parser = argparse.ArgumentParser(description="Build and ad-hoc sign Allpaper.app.")
    parser.add_argument("--output", type=Path, default=ROOT / "dist")
    args = parser.parse_args()
    build(args.output.resolve())


if __name__ == "__main__":
    main()
