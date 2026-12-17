"""Generate a separate local development target. Never ship the SDK or compiler with Team."""
from pathlib import Path
import shutil
import sys
from compiler_assets import stage_compiler, embed_compiler

project = Path(__file__).resolve().parents[1]
xtool = Path(sys.argv[1]).resolve()
root = project / ".build/builder"
source = root / "Builder"
stage_compiler(project, xtool, root, source)
shutil.copy2(project / "Builder/Builder.swift", source)
# Keep the compiler out of the production app and out of version control.
pbx = (project / "Team.xcodeproj/project.pbxproj").read_text()
pbx = pbx.replace("INFOPLIST_KEY_CFBundleDisplayName = Mirascope;", "").replace("ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;", "")
pbx = pbx.replace("Team", "Builder").replace("com.mirascope.team.experiment","com.mirascope.team.builder")
pbx = pbx.replace("SWIFT_VERSION = 6.0;", """SWIFT_VERSION = 5.0;
            INFOPLIST_KEY_CFBundleDisplayName = "Team Builder";
            INFOPLIST_KEY_UIFileSharingEnabled = YES;
            INFOPLIST_KEY_LSSupportsOpeningDocumentsInPlace = YES;""")
pbx = embed_compiler(pbx)
dest = root / "Builder.xcodeproj"
dest.mkdir(exist_ok=True)
(dest / "project.pbxproj").write_text(pbx)
print(dest)
