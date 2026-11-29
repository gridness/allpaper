#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0

import argparse
from pathlib import Path
import platform
import shutil
import subprocess
from tempfile import TemporaryDirectory


ROOT = Path(__file__).resolve().parent.parent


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
