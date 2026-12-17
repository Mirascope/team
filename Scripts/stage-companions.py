"""Create the two private, mutually rebuildable Personal Team targets."""
import base64, os, plistlib, re, shutil, subprocess, tempfile
from pathlib import Path
from compiler_assets import stage_compiler, embed_compiler

repo = Path(__file__).resolve().parents[1]
team, suffix = os.environ["TEAM_PERSONAL_ID"], os.environ["TEAM_TEST_SUFFIX"]
if team == "ZCU5K6F954" or not re.fullmatch("[A-Z0-9]{10}",team) or not re.fullmatch("[a-z0-9]{2,20}",suffix):
    raise SystemExit("Specify the original Personal Team and test suffix.")
prefix = "com.mirascope.team.duotest." + suffix
targets = {"Team": ("Mirascope","experiment","MiraDuo"), "Installer": ("MiraStore","installer","installer-product")}
out = repo/".build/companions"
out.mkdir(exist_ok=True)
xtool = Path(os.environ.get("TEAM_XTOOL", repo/".build/xtool")).resolve()
archive = repo/".build/installer-target/aarch64-apple-ios/release/libteam_install.a"
with tempfile.TemporaryDirectory(dir=out) as tmp:
    root=Path(tmp)
    kit=root/"kit"
    stage_compiler(repo,xtool,root,kit)
    for file in (repo/"Installer/App").glob("*.swift"):
        shutil.copy2(file,kit)
    sources=sorted(kit.glob("*.swift"))
    for file in sources:
        file.rename(file.with_suffix(".source"))
    # The build graph is regenerated per target and is not a runtime resource.
    (kit/"xtool-mobile.json").unlink()
    for name in ["Assets.car", "AppIcon60x60@2x.png", "AppIcon76x76@2x~ipad.png", "Icons.plist"]:
        (kit/(name+".source")).unlink()
    # Xcode strips a raw .a copied as a bundle resource. Keep the exact
    # linker input byte-for-byte so Swift and Rust symbols survive staging.
    (kit/"Native.b64").write_bytes(base64.b64encode(archive.read_bytes()))
    shutil.copy2(repo/"Installer/Bridge.h",kit/"Bridge.source")
    for product,(title,ending,derived) in targets.items():
        app=repo/f".build/{derived}/Build/Products/Debug-iphoneos/{product}.app"
        subprocess.run(["codesign","--verify","--deep","--strict",app],check=True)
        ent=plistlib.loads(subprocess.check_output(["codesign","-d","--entitlements","-","--xml",app]))
        if ent["application-identifier"] != team+"."+prefix+"."+ending:
            raise SystemExit("Incorrect bootstrap signing identity")
        subprocess.run(["codesign","-d","--extract-certificates="+str(root/product),app],check=True)
        shutil.copy2(app/"embedded.mobileprovision",kit/(product+".profile"))
        for n in ["Assets.car","AppIcon60x60@2x.png","AppIcon76x76@2x~ipad.png"]:
            shutil.copy2(app/n,kit/(product+"-"+n+".source"))
        original=plistlib.loads((app/"Info.plist").read_bytes())
        info={k:original[k] for k in ["CFBundleIcons","CFBundleIcons~ipad"] if k in original}
        info.update(CFBundleDisplayName=title,SigningTeam=team,
                    NSLocalNetworkUsageDescription="Find this iPhone’s developer service to update its companion app.",
                    NSBonjourServices=["_remotepairing-pairable-host._tcp","_remotepairing._tcp"],
                    NSFaceIDUsageDescription="Approve signing the companion app on this iPhone.")
        if product=="Installer":
            info.update(UIFileSharingEnabled=True,LSSupportsOpeningDocumentsInPlace=True)
        (kit/(product+"-Info.source")).write_bytes(plistlib.dumps(info))
    for i,n in enumerate(["Team.cer","Issuer.cer"]):
        if (root/f"Team{i}").read_bytes() != (root/f"Installer{i}").read_bytes():
            raise SystemExit("The original developer identities differ.")
        shutil.copy2(root/f"Team{i}",kit/n)
    swift=sorted((repo/"Team").rglob("*.swift"))
    files=sorted(f.name for f in kit.iterdir())+["Kit.plist"]
    manifest=dict(resources=files,shared=[f.stem for f in sources],team=[f.stem for f in swift],
                  editable=[f.stem for f in swift+list((repo/"Installer/App").glob("*.swift"))]+["LocalBuild","Revision"],
                  frameworks=["SwiftUI","UIKit","Foundation","CoreText","Security","CryptoKit","JavaScriptCore","AuthenticationServices",
                              "Network","UniformTypeIdentifiers","QuickLook","SystemConfiguration"])
    (kit/"Kit.plist").write_bytes(plistlib.dumps(manifest))
    for product,(title,ending,_) in targets.items():
        dst=out/product
        src=dst/product
        src.mkdir(parents=True,exist_ok=True)
        # Remove obsolete generated sources only inside this private staging tree.
        for f in src.iterdir():
            if f.is_file() and f.name not in files: f.unlink()
        shutil.copytree(kit,src,dirs_exist_ok=True)
        for name in manifest["shared"]+(manifest["team"] if product=="Team" else []):
            shutil.copy2(kit/(name+".source"),src/(name+".swift"))
        shutil.copytree(repo/product/"Assets.xcassets",src/"Assets.xcassets",dirs_exist_ok=True)
        shutil.copy2(repo/"Installer/Bridge.h",dst)
        shutil.copy2(root/"libXToolCompilerEngine.dylib",dst)
        info=plistlib.loads((kit/(product+"-Info.source")).read_bytes())
        (dst/"Info.plist").write_bytes(plistlib.dumps({k:v for k,v in info.items() if not k.startswith("CFBundleIcons")}))
        project=(repo/"Team.xcodeproj/project.pbxproj").read_text().replace("Team",product)
        project=project.replace("INFOPLIST_KEY_CFBundleDisplayName = Mirascope;","")
        project=project.replace("com.mirascope.team.experiment",prefix+"."+ending).replace("ZCU5K6F954",team)
        flags="DUO_WORKBENCH"+(" DUO_TEAM" if product=="Team" else "")
        # The fixture is deliberately outside Kit.plist. It never travels in
        # a phone-built package and does not use an Apple developer identity.
        if product=="Installer" and os.environ.get("MIRA_SIGNING_REHEARSAL")=="1":
            fixture=root/"rehearsal"
            fixture.mkdir()
            subprocess.run(["bash","Scripts/disposable-signing.sh",fixture,"Team",prefix+".experiment"],check=True)
            (src/"Rehearsal.plist").write_bytes(plistlib.dumps({
                f:(fixture/f).read_bytes() for f in ["test.der","Team.cer","Issuer.cer","Team.profile"]
            }))
            shutil.copy2(repo/"Scripts/SigningRehearsal.swift",src)
            flags+=" MIRA_SIGNING_REHEARSAL"
        project=project.replace("SWIFT_VERSION = 6.0;",f'''SWIFT_VERSION = 5.0;
            SWIFT_ACTIVE_COMPILATION_CONDITIONS = "$(inherited) {flags}";
            INFOPLIST_FILE = Info.plist;
            SWIFT_OBJC_BRIDGING_HEADER = Bridge.h;
            OTHER_LDFLAGS = ("$(inherited)", "$(SRCROOT)/../../installer-target/aarch64-apple-ios/release/libteam_install.a", "-framework", Security, "-framework", SystemConfiguration, "-lz");''')
        proj=dst/(product+".xcodeproj")
        proj.mkdir(exist_ok=True)
        (proj/"project.pbxproj").write_text(embed_compiler(project))
