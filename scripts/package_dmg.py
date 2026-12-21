#!/usr/bin/env python3
# SPDX-License-Identifier: LicenseRef-KPLNC-1.0

import argparse
import hashlib
from pathlib import Path
import plistlib
import subprocess
from tempfile import TemporaryDirectory


ROOT = Path(__file__).resolve().parent.parent


def package(app_path, output):
    if not app_path.is_dir():
        raise SystemExit(f"{app_path} does not exist. Run scripts/build_app.py first.")

    info_path = app_path / "Contents" / "Info.plist"
    if not info_path.is_file():
        raise SystemExit(f"Missing Info.plist in {app_path}.")
    version = plistlib.loads(info_path.read_bytes())["CFBundleShortVersionString"]

    output.mkdir(parents=True, exist_ok=True)
    dmg_name = f"Allpaper_{version}_arm64.dmg"
    dmg_path = output / dmg_name
    sha_path = output / f"{dmg_name}.sha256"

    dmg_path.unlink(missing_ok=True)
    sha_path.unlink(missing_ok=True)

    with TemporaryDirectory(prefix="allpaper-dmg-", dir=output) as staging:
        stage = Path(staging)
        subprocess.run(["/usr/bin/ditto", str(app_path), str(stage / "Allpaper.app")], check=True)
        (stage / "Applications").symlink_to("/Applications")
        subprocess.run([
            "/usr/bin/hdiutil", "create",
            "-volname", f"Allpaper {version}",
            "-srcfolder", str(stage),
            "-ov",
            "-format", "UDZO",
            str(dmg_path),
        ], check=True)

    with dmg_path.open("rb") as dmg_file:
        digest = hashlib.file_digest(dmg_file, "sha256").hexdigest()
    sha_path.write_text(f"{digest}  {dmg_name}\n", encoding="utf-8")

    print(dmg_path)
    print(f"SHA256: {digest}")


def main():
    parser = argparse.ArgumentParser(description="Package Allpaper.app into a compressed arm64 DMG.")
    parser.add_argument("--app", type=Path, help="Path to Allpaper.app (defaults to <output>/Allpaper.app).")
    parser.add_argument("--output", type=Path, default=ROOT / "dist")
    args = parser.parse_args()
    output = args.output.resolve()
    app_path = args.app.resolve() if args.app else output / "Allpaper.app"
    package(app_path, output)


if __name__ == "__main__":
    main()
