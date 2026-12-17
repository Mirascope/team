"""Check the host/extension structure and (for device mode) Apple-signed development profiles."""
from datetime import datetime, timezone
from pathlib import Path
import hashlib
import plistlib
import subprocess
import sys

TEAM = "ZCU5K6F954"
HOST = "com.mirascope.team.installer"
KEY = "com.apple.developer.networking.networkextension"
PROVIDER = "packet-tunnel-provider"
ORIGINAL = Path(".build/Device-Team/Build/Products/Debug-iphoneos/Team.app")


def require(condition, reason):
    if not condition:
        raise SystemExit(reason)


def run(*args):
    return subprocess.check_output(args)


def verify_signed(bundle, identifier, device, tunnel):
    run("codesign", "--verify", "--deep", "--strict", bundle)
    profile = plistlib.loads(run("security", "cms", "-D", "-i", bundle/"embedded.mobileprovision"))
    actual = plistlib.loads(run("codesign", "-d", "--entitlements", "-", "--xml", bundle))
    allowed = profile["Entitlements"]
    require(profile["TeamIdentifier"] == [TEAM] and not profile.get("LocalProvision"), "Expected Mirascope membership.")
    require(device.upper() in {v.upper() for v in profile.get("ProvisionedDevices", [])}, f"{identifier} profile excludes the Duo.")
    require(profile["ExpirationDate"] > datetime.now(timezone.utc).replace(tzinfo=None), "Renew expired profiles.")
    exact = TEAM + "." + identifier
    require(actual["application-identifier"] == exact, f"Wrong signed identity for {identifier}.")
    require(allowed["application-identifier"] in ([exact] if tunnel else [exact, TEAM+".*"]),
            f"Profile does not cover {identifier}.")
    for ent in (actual, allowed):
        require(ent["com.apple.developer.team-identifier"] == TEAM and ent.get("get-task-allow"), "Expected a development profile.")
        if tunnel:
            require(PROVIDER in ent.get(KEY, []), f"Missing Network Extensions permission on {identifier}.")


def check():
    mode, device = sys.argv[1:3]
    require(mode in ("team", "check", "sign", "install"), "Unknown check mode.")
    if mode != "check":
        verify_signed(ORIGINAL, "com.mirascope.team.experiment", device, False)
    if mode == "team":
        return
    host = Path(sys.argv[3])
    ext = host/"PlugIns"/"TeamLocal.appex"
    require(list((host/"PlugIns").glob("*.appex")) == [ext], "Expected just TeamLocal.")
    require((host/"Team.profile").read_bytes() == (ORIGINAL/"embedded.mobileprovision").read_bytes(), "Stale Team profile.")
    require((host/"Team.cer").read_bytes() == Path(".build/installer-mirascope/public0").read_bytes(), "Stale certificate.")
    require(plistlib.loads(Path(".build/installer-mirascope/Local.entitlements").read_bytes()) == {KEY: [PROVIDER]}, "Unexpected tunnel request.")
    for bundle, identifier in [(host, HOST), (ext, HOST+".tunnel")]:
        info = plistlib.loads((bundle/"Info.plist").read_bytes())
        require(info["CFBundleIdentifier"] == identifier, "Unexpected bundle ID.")
        require(info["DTPlatformName"] == "iphoneos", "Expected iPhone binaries.")
        executable = bundle/info["CFBundleExecutable"]
        run("xcrun", "lipo", "-verify_arch", "arm64", executable)
        if bundle == host:
            require(info["SigningTeam"] == TEAM, "Wrong installer signing team.")
            if mode != "check":
                require(info.get("DevelopmentDeviceDigest") == hashlib.sha256(device.upper().encode()).hexdigest(),
                        "Enrollment is for another device.")
            require(info["CFBundleDisplayName"] == "MiraStore", "Wrong app name.")
            require(info["CFBundleIcons"]["CFBundlePrimaryIcon"]["CFBundleIconName"] == "AppIcon", "Missing MiraStore icon.")
            for name in ["Assets.car", "Assets.car.source", "Icons.plist.source", "AppIcon60x60@2x.png.source",
                         "AppIcon76x76@2x~ipad.png.source", "TeamApp.source", "Journal.source", "SceneCards.source",
                         "Agent.source", "AgentMessages.source", "AgentSession.source", "DuoRepository.source", "GitHubWorkspace.source", "MiraGitHub.source", "PiBundle.source", "Workspace.source", "Geometry.source", "Reflex.source", "OAuth.source", "Chats.source",
                         "Composer.source", "Attachments.source", "LocalFile.source",
                         "xtool-mobile.json", "Runtime.tar", "Frameworks/libXToolCompilerEngine.dylib"]:
                require((host/name).is_file() and not (ext/name).exists(), f"Wrong resource layout for {name}.")
            require((host/"Assets.car").read_bytes() != (host/"Assets.car.source").read_bytes(), "Catalog collision.")
        else:
            spec = info["NSExtension"]
            require(spec["NSExtensionPointIdentifier"] == "com.apple.networkextension.packet-tunnel", "Wrong extension point.")
            require(spec["NSExtensionPrincipalClass"] == "TeamLocal.PacketTunnelProvider", "Wrong provider class.")
            binary = ext/"TeamLocal.debug.dylib"
            require(b"PacketTunnelProvider" in run("xcrun", "nm", binary if binary.exists() else executable), "Missing tunnel implementation.")
        if mode != "check":
            verify_signed(bundle, identifier, device, True)
    print("PASS: arm64 MiraStore with TeamLocal.appex", "· unsigned preflight only" if mode == "check" else "· signatures and Duo profiles verified")


if __name__ == "__main__":
    check()
