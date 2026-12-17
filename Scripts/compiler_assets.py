"""Stage the pinned compiler for private development targets only."""
import hashlib
import shutil
import subprocess
import tempfile
import tarfile
import zipfile
from pathlib import Path


def stage_compiler(project, xtool, root, source):
    expected = "a75d464e0d5e80d47c9086bc243d527d5e0c2b9c"
    if subprocess.check_output(["git", "-C", xtool, "rev-parse", "HEAD"], text=True).strip() != expected:
        raise SystemExit("Expected XTool Mobile revision " + expected)
    if subprocess.check_output(["git", "-C", xtool, "status", "--porcelain", "--",
                                "Sources/XToolMobileCore", "LICENSE.md", "Artifacts/compiler-engine"]):
        raise SystemExit("Compiler sources must match the pinned checkout.")
    source.mkdir(parents=True, exist_ok=True)
    runtime = project / ".build/builder/Runtime.tar"
    if not runtime.exists():
        raise SystemExit("Run Scripts/prepare-sdk.sh first")
    with tarfile.open(runtime) as archive:
        selected = archive.extractfile("XToolMobileRuntime/XToolPreferredSDK.txt")
        if not selected or selected.read().strip() != b"iPhoneOS27.3.sdk":
            raise SystemExit("Run Scripts/prepare-sdk.sh to refresh the mobile SDK")
    digest = hashlib.sha256()
    with runtime.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    (source / "MobileSDKStamp.swift").write_text(f'let mobileSDKHash = "{digest.hexdigest()}"\n')
    shutil.copy2(runtime, source)
    shutil.copy2(project / "Builder/MobileBundledSDK.swift", source)
    for file in (xtool / "Sources/XToolMobileCore").glob("*.swift"):
        shutil.copy2(file, source)
    shutil.copy2(xtool / "LICENSE.md", source / "XTool-License.txt")
    shutil.copy2(project / "Builder/LocalBuild.swift", source)
    shutil.copy2(project / "Builder/Revision.swift", source)
    shutil.copy2(project / "MiniApps/SceneCards.swift", source / "SceneCards.source")
    for file in (project / "Team").rglob("*.swift"):
        shutil.copy2(file, source / (file.stem + ".source"))
    shutil.copy2(project / "xtool-mobile.json", source)
    # The embedded Swift compiler cannot invoke actool. Keep the target app's
    # catalog separate from MiraStore's own resources until the IPA is built.
    with tempfile.TemporaryDirectory(dir=root) as tmp:
        assets = Path(tmp)
        subprocess.run(["xcrun", "actool", project/"Team/Assets.xcassets", "--compile", assets,
                        "--platform", "iphoneos", "--target-device", "iphone", "--target-device", "ipad",
                        "--minimum-deployment-target", "17.0", "--app-icon", "AppIcon",
                        "--output-partial-info-plist", assets/"Icons.plist"], check=True, stdout=subprocess.DEVNULL)
        for file in ["Assets.car", "AppIcon60x60@2x.png", "AppIcon76x76@2x~ipad.png", "Icons.plist"]:
            shutil.copyfile(assets/file, source/(file + ".source"))
    binary = "libXToolCompilerEngine.dylib"
    with zipfile.ZipFile(xtool / "Artifacts/compiler-engine" / (binary + ".zip")) as archive:
        data = archive.read(binary)
    if hashlib.sha256(data).hexdigest() != "5a5d08891aa712661eb602296e4d64acb41b67c0bbccb12c2cd9d9ab186aabfa":
        raise SystemExit("Unexpected compiler checksum")
    (root / binary).write_bytes(data)
    (root / binary).chmod(0o755)


def embed_compiler(pbx):
    pbx = pbx.replace("objects = {", """objects = {
            C00000000000000000000001 = {isa = PBXFileReference; lastKnownFileType = "compiled.mach-o.dylib"; path = libXToolCompilerEngine.dylib; sourceTree = SOURCE_ROOT; };
            C00000000000000000000002 = {isa = PBXBuildFile; fileRef = C00000000000000000000001; settings = {ATTRIBUTES = (CodeSignOnCopy, ); }; };
            C00000000000000000000003 = {isa = PBXCopyFilesBuildPhase; buildActionMask = 2147483647; dstPath = ""; dstSubfolderSpec = 10; files = (C00000000000000000000002); name = "Embed compiler"; runOnlyForDeploymentPostprocessing = 0; };
    """).replace("buildPhases = (A00000000000000000000011,", "buildPhases = (C00000000000000000000003, A00000000000000000000011,")
    pbx = pbx.replace("A00000000000000000000008, A00000000000000000000004);", "C00000000000000000000001, A00000000000000000000008, A00000000000000000000004);")
    return pbx
