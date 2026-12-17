"""Add the private packet tunnel to the development installer only."""
from pathlib import Path
import plistlib
import shutil


def embed(project, root, repo, team, bundle):
    def write(name, content):
        (root / name).write_bytes(plistlib.dumps(content))

    write("Local.entitlements", {
        "com.apple.developer.networking.networkextension": ["packet-tunnel-provider"]
    })
    write("TunnelInfo.plist", {
        "CFBundleDisplayName": "MiraStore Local",
        "NSExtension": {
            "NSExtensionPointIdentifier": "com.apple.networkextension.packet-tunnel",
            "NSExtensionPrincipalClass": "$(PRODUCT_MODULE_NAME).PacketTunnelProvider",
        },
    })
    for directory, target in [("Embedded", "Installer"), ("Tunnel", "Tunnel")]:
        dest = root / target
        dest.mkdir(exist_ok=True)
        for item in (repo / "Installer" / directory).glob("*.swift"):
            shutil.copy2(item, dest / item.name)

    project = project.replace("SWIFT_VERSION = 5.0;", """SWIFT_VERSION = 5.0;
            CODE_SIGN_ENTITLEMENTS = Local.entitlements;
            SWIFT_ACTIVE_COMPILATION_CONDITIONS = "$(inherited) TEAM_EMBEDDED";""")
    for before, after in [
        ("targets = (A00000000000000000000005)", "targets = (A00000000000000000000005, B00000000000000000000001)"),
        ("children = (A00000000000000000000008,", "children = (B00000000000000000000002, A00000000000000000000008,"),
        ("children = (A00000000000000000000009)", "children = (A00000000000000000000009, B00000000000000000000003)"),
        ("A00000000000000000000013);", "A00000000000000000000013, B00000000000000000000004);"),
        ("dependencies = ();", "dependencies = (B00000000000000000000005);"),
    ]:
        if project.count(before) != 1:
            raise SystemExit("Unexpected host project structure: " + before)
        project = project.replace(before, after)
    objects = """
        B00000000000000000000001 = {
            isa = PBXNativeTarget;
            buildConfigurationList = B00000000000000000000006;
            buildPhases = (B00000000000000000000007, B00000000000000000000008);
            buildRules = ();
            dependencies = ();
            fileSystemSynchronizedGroups = (B00000000000000000000002);
            name = TeamLocal;
            productName = TeamLocal;
            productReference = B00000000000000000000003;
            productType = "com.apple.product-type.app-extension";
        };
        B00000000000000000000002 = {isa = PBXFileSystemSynchronizedRootGroup; path = Tunnel; sourceTree = "<group>"; };
        B00000000000000000000003 = {isa = PBXFileReference; explicitFileType = "wrapper.app-extension"; path = TeamLocal.appex; sourceTree = BUILT_PRODUCTS_DIR; };
        B00000000000000000000004 = {isa = PBXCopyFilesBuildPhase; buildActionMask = 2147483647; dstPath = ""; dstSubfolderSpec = 13; files = (B00000000000000000000009); name = "Embed App Extensions"; runOnlyForDeploymentPostprocessing = 0; };
        B00000000000000000000005 = {isa = PBXTargetDependency; target = B00000000000000000000001; targetProxy = B00000000000000000000010; };
        B00000000000000000000006 = {isa = XCConfigurationList; buildConfigurations = (B00000000000000000000011, B00000000000000000000012); defaultConfigurationName = Release; };
        B00000000000000000000007 = {isa = PBXSourcesBuildPhase; files = (); buildActionMask = 2147483647; runOnlyForDeploymentPostprocessing = 0; };
        B00000000000000000000008 = {isa = PBXFrameworksBuildPhase; files = (); buildActionMask = 2147483647; runOnlyForDeploymentPostprocessing = 0; };
        B00000000000000000000009 = {isa = PBXBuildFile; fileRef = B00000000000000000000003; settings = {ATTRIBUTES = (RemoveHeadersOnCopy, ); }; };
        B00000000000000000000010 = {isa = PBXContainerItemProxy; containerPortal = A00000000000000000000001; proxyType = 1; remoteGlobalIDString = B00000000000000000000001; remoteInfo = TeamLocal; };
    """
    for number, name in [(11, "Debug"), (12, "Release")]:
        objects += f"""
        B000000000000000000000{number} = {{isa = XCBuildConfiguration; name = {name}; buildSettings = {{
            APPLICATION_EXTENSION_API_ONLY = YES;
            CODE_SIGN_STYLE = Automatic;
            CODE_SIGN_ENTITLEMENTS = Local.entitlements;
            CURRENT_PROJECT_VERSION = 1;
            DEVELOPMENT_TEAM = {team};
            GENERATE_INFOPLIST_FILE = YES;
            INFOPLIST_FILE = TunnelInfo.plist;
            IPHONEOS_DEPLOYMENT_TARGET = 17.0;
            MARKETING_VERSION = 0.1.0;
            PRODUCT_BUNDLE_IDENTIFIER = {bundle}.tunnel;
            PRODUCT_NAME = TeamLocal;
            SKIP_INSTALL = YES;
            SUPPORTED_PLATFORMS = "iphoneos iphonesimulator";
            SWIFT_VERSION = 5.0;
            TARGETED_DEVICE_FAMILY = 1;
        }}; }};
        """
    return project.replace("objects = {", "objects = {" + objects)
