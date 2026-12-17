"""Stage a simulator-only test project without changing the device compiler template."""
from pathlib import Path
import sys, subprocess
root=Path(__file__).resolve().parents[1]
out=root/".build/Editor/Editor.xcodeproj"
out.mkdir(parents=True,exist_ok=True)
pbx=(root/"Team.xcodeproj/project.pbxproj").read_text().replace('path = Team;', 'path = "../../Team";')
pbx=pbx.replace("targets = (A00000000000000000000005);","targets = (A00000000000000000000005,B00000000000000000000001);")
pbx=pbx.replace("children = (A00000000000000000000008,", "children = (B00000000000000000000002,A00000000000000000000008,").replace("children = (A00000000000000000000009);","children = (A00000000000000000000009,B00000000000000000000003);")
pbx=pbx.replace('objects = {','''objects = {
B00000000000000000000001 = {isa = PBXNativeTarget; buildConfigurationList = B00000000000000000000005; buildPhases = (B00000000000000000000004); dependencies = (B00000000000000000000008); fileSystemSynchronizedGroups = (B00000000000000000000002); name = EditorUITests; productName = EditorUITests; productReference = B00000000000000000000003; productType = "com.apple.product-type.bundle.ui-testing"; };
B00000000000000000000002 = {isa = PBXFileSystemSynchronizedRootGroup; path = "../../Tests/EditorUI"; sourceTree = "<group>"; };
B00000000000000000000003 = {isa = PBXFileReference; explicitFileType = wrapper.cfbundle; path = EditorUITests.xctest; sourceTree = BUILT_PRODUCTS_DIR; };
B00000000000000000000004 = {isa = PBXSourcesBuildPhase; files = (); };
B00000000000000000000005 = {isa = XCConfigurationList; buildConfigurations = (B00000000000000000000006); defaultConfigurationName = Debug; };
B00000000000000000000006 = {isa = XCBuildConfiguration; name = Debug; buildSettings = { GENERATE_INFOPLIST_FILE = YES; IPHONEOS_DEPLOYMENT_TARGET = 17.0; PRODUCT_BUNDLE_IDENTIFIER = com.mirascope.team.EditorUITests; PRODUCT_NAME = EditorUITests; SWIFT_VERSION = 6.0; TEST_TARGET_NAME = Team; TARGETED_DEVICE_FAMILY = 1; }; };
B00000000000000000000008 = {isa = PBXTargetDependency; target = A00000000000000000000005; };
''')
(out/"project.pbxproj").write_text(pbx)
subprocess.run(["xcodebuild","-quiet","-project",str(out),"-scheme","EditorUITests","-destination","platform=iOS Simulator,id="+sys.argv[1],"-parallel-testing-enabled","NO","-derivedDataPath",str(root/".build/editor-tests"),"test",*sys.argv[2:]],check=True)
