"""Check the linked executable, not just the SDK name in the staged compiler."""
import hashlib
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path


def verify(ipa):
    with zipfile.ZipFile(ipa) as archive, tempfile.TemporaryDirectory() as folder:
        candidates = [name for name in ("Team", "Installer")
                      if f"Payload/{name}.app/{name}" in archive.namelist()]
        if len(candidates) != 1:
            raise SystemExit(f"{ipa}: expected exactly one private app")
        name = candidates[0]
        executable = Path(folder) / name
        with archive.open(f"Payload/{name}.app/{name}") as src, executable.open("wb") as dst:
            shutil.copyfileobj(src, dst)
        build = subprocess.check_output(["xcrun", "vtool", "-show-build", executable], text=True)
        if not re.search(r"(?m)^\s*platform IOS$", build) or not re.search(r"(?m)^\s*sdk 27\.3$", build):
            raise SystemExit(f"{ipa}: expected the iOS 27.3 SDK in LC_BUILD_VERSION")
        if name == "Team":
            symbols = subprocess.check_output(["xcrun", "nm", "-u", executable])
            imports = subprocess.check_output(["xcrun", "swift-demangle"], input=symbols).decode()
            for symbol in ("ToolbarItemAxisBehavior.verticalPreferred", "ToolbarContent.axisBehavior"):
                if symbol not in imports:
                    raise SystemExit(f"{ipa}: missing native action rail import {symbol}")
        # The next generation must carry the exact SDK it will select at launch.
        prefix = f"Payload/{name}.app/"
        digest = hashlib.sha256()
        with archive.open(prefix + "Runtime.tar") as runtime:
            for chunk in iter(lambda: runtime.read(1024 * 1024), b""):
                digest.update(chunk)
        expected = f'let mobileSDKHash = "{digest.hexdigest()}"'
        if archive.read(prefix + "MobileSDKStamp.source").decode().strip() != expected:
            raise SystemExit(f"{ipa}: embedded runtime does not match its cache fingerprint")
        detail = " with native SwiftUI action rail" if name == "Team" else ""
        print(f"{name}: linked against iOS 27.3{detail}")


if __name__ == "__main__":
    if len(sys.argv) < 2:
        raise SystemExit("Pass a locally built companion IPA")
    for path in sys.argv[1:]:
        verify(path)
