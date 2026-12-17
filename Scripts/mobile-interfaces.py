"""Adapt only staged textual module interfaces for XTool's Swift 6.3 frontend."""
import re
import sys
from pathlib import Path

root = Path(sys.argv[1]).resolve()
if not root.is_relative_to(Path(".build/builder").resolve()) or root.name != "iPhoneOS27.3.sdk":
    raise SystemExit("Expected a private SDK staging directory")

# XTool targets ordinary arm64. The Xcode 27 arm64e.x1 variant flag is unknown
# to the upstream frontend. Retain all target triples and availability metadata.
variant = " -target-arch-variant arm64e.x1"
state_macro = re.compile(
    r'^@attached\([^\n]+ public macro State(?:<Value>)?\([^\n]*\) = #externalMacro\(\n'
    r'    module: "SwiftUIMacros", type: "StateMacro"\n\)\n', re.MULTILINE)
changed = 0
for path in root.rglob("arm64e-apple-ios.swiftinterface"):
    original = path.read_text()
    data = original.replace(variant, "")
    if path.parent.name == "SwiftUICore.swiftmodule":
        # Without a macOS compiler plug-in, ordinary @State should resolve
        # to SwiftUI's public property wrapper as on earlier SDKs.
        if "@propertyWrapper public struct State<Value>" not in data:
            raise SystemExit("Missing SwiftUI.State property wrapper")
        data, count = state_macro.subn("", data)
        if count != 3:
            raise SystemExit("Recheck the SwiftUI.State declarations in this SDK")
        changed += count
    if original != data:
        path.unlink()
        path.write_text(data)
if changed != 3:
    raise SystemExit("Expected one SwiftUICore arm64e module")

# The bundled LLD and Xcode 26 linker read TAPI v4, but reject the x1
# spelling even for an arm64 link. Keep each stub's existing arm64/arm64e
# exports intact. Never rewrite symlink targets outside the staged SDK.
for path in root.rglob("*.tbd"):
    if path.is_symlink():
        continue
    original = path.read_text()
    data = re.sub(r"(?m)^(\s*(?:- )?targets:\s*\[ (?:arm64-ios, )?arm64e-ios), arm64e\.x1-ios( \])",
                  r"\1\2", original)
    if "arm64e.x1-ios" in data:
        raise SystemExit(f"Unrecognized architecture list in {path.name}")
    if original != data:
        path.unlink()
        path.write_text(data)
