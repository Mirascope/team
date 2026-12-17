"""Prepare the private installer without including any private key in its bundle."""
import hashlib, os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess

repo = Path(__file__).resolve().parents[1]
embedded = os.environ.get("TEAM_EMBEDDED") == "1"
if embedded:
    if os.environ.get("TEAM_PERSONAL_ID") or os.environ.get("TEAM_PROFILE"):
        raise SystemExit("Unset Personal Team and profile overrides for the Mirascope installer.")
    team, prefix, folder = "ZCU5K6F954", "com.mirascope.team", "Device"
    root = repo/".build/installer-mirascope"
else:
    team, suffix = os.environ["TEAM_PERSONAL_ID"], os.environ["TEAM_TEST_SUFFIX"]
    if team == "ZCU5K6F954" or not re.fullmatch("[A-Z0-9]{10}",team) or not re.fullmatch("[a-z0-9]{2,20}",suffix):
        raise SystemExit("Specify the Personal Team and the same test suffix as Team.")
    prefix = "com.mirascope.team.duotest."+suffix
    folder = f"Personal-{team}-{suffix}"
    root = repo/".build/installer"
source = root/"Installer"
source.mkdir(exist_ok=True,parents=True)
base = repo/f".build/{folder}-Team/Build/Products/Debug-iphoneos/Team.app"
subprocess.run(["codesign","--verify","--deep","--strict",base],check=True)
ent = plistlib.loads(subprocess.check_output(["codesign","-d","--entitlements","-","--xml",base]))
if ent["application-identifier"] != team+"."+prefix+".experiment":
    raise SystemExit("Team signing identity mismatch")
subprocess.run(["codesign","-d","--extract-certificates="+str(root/"public"),base],check=True)
shutil.copyfile(root/"public0",source/"Team.cer")
shutil.copyfile(root/"public1",source/"Issuer.cer")
shutil.copyfile(base/"embedded.mobileprovision",source/"Team.profile")
for swift in (repo/"Installer/App").glob("*.swift"):
    shutil.copyfile(swift,source/swift.name)
shutil.copyfile(repo/"Installer/Bridge.h",root/"Bridge.h")
info = dict(CFBundleDisplayName="MiraStore", SigningTeam=team,
            NSLocalNetworkUsageDescription="Find this iPhone’s developer service to update Mirascope on this device.",
            NSBonjourServices=["_remotepairing-pairable-host._tcp","_remotepairing._tcp"],
            NSFaceIDUsageDescription="Authorize use of the development signing identity for Mirascope.",
            UIFileSharingEnabled=True,LSSupportsOpeningDocumentsInPlace=True)
if embedded and os.environ.get("MIRA_ENROLL_DEVICE"):
    info["DevelopmentDeviceDigest"]=hashlib.sha256(os.environ["MIRA_ENROLL_DEVICE"].upper().encode()).hexdigest()
(root/"Info.plist").write_bytes(plistlib.dumps(info))
project=(repo/"Team.xcodeproj/project.pbxproj").read_text().replace("Team","Installer")
project=project.replace("INFOPLIST_KEY_CFBundleDisplayName = Mirascope;", "")
project=project.replace("com.mirascope.team.experiment",prefix+".installer").replace("ZCU5K6F954",team)
project=project.replace("SWIFT_VERSION = 6.0;", """SWIFT_VERSION = 5.0;
            INFOPLIST_FILE = Info.plist;
            SWIFT_OBJC_BRIDGING_HEADER = Bridge.h;
            OTHER_LDFLAGS = ("$(inherited)", "$(SRCROOT)/../installer-target/aarch64-apple-ios/release/libteam_install.a", "-framework", Security, "-framework", SystemConfiguration, "-lz");""")
from compiler_assets import stage_compiler, embed_compiler
xtool = Path(os.environ.get("TEAM_XTOOL", repo/".build/xtool")).resolve()
if not xtool.is_dir():
    raise SystemExit("Set TEAM_XTOOL to the pinned XTool Mobile checkout or prepare .build/xtool.")
shutil.copytree(repo/"Installer/Assets.xcassets", source/"Assets.xcassets", dirs_exist_ok=True)
stage_compiler(repo, xtool, root, source)
if embedded:
    from embedded_target import embed
    project = embed(project, root, repo, team, prefix+".installer")
project = embed_compiler(project)
dest = root/"Installer.xcodeproj"
dest.mkdir(exist_ok=True)
(dest/"project.pbxproj").write_text(project)
