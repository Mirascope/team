#if DUO_WORKBENCH
  import Foundation
  import SwiftUI

  // Both hosts carry the same finite source kit. Neither embeds the other app.
  struct CompanionKit: Decodable {
    let resources: [String]
    let shared: [String]
    let team: [String]
    let editable: [String]
    let frameworks: [String]
    #if os(macOS)
      static let host = Bundle(
        url: URL(fileURLWithPath: ProcessInfo.processInfo.environment["MIRASTORE_APP"]!))!
    #else
      static let host = Bundle.main
    #endif
    static let hostIsTeam = host.bundleIdentifier?.hasSuffix(".experiment") == true
    static let product = hostIsTeam ? "Installer" : "Team"
    static let title = hostIsTeam ? "MiraStore" : "Mirascope"
    static let target =
      (host.bundleIdentifier! as NSString).deletingPathExtension
      + (hostIsTeam ? ".installer" : ".experiment")
    static var overrides: URL {
      #if os(macOS)
        host.bundleURL.deletingLastPathComponent().appendingPathComponent("ValidationEdits")
      #else
        URL.applicationSupportDirectory.appendingPathComponent("DeveloperEdits")
      #endif
    }
    static func read() throws -> Self {
      try PropertyListDecoder().decode(
        Self.self,
        from: Data(
          contentsOf:
            Self.host.bundleURL.appendingPathComponent("Kit.plist")))
    }
    var sources: [String] { shared + (Self.hostIsTeam ? [] : team) }
    var files: [String] { sources.filter { editable.contains($0) }.sorted() }
    func source(_ name: String) throws -> URL {
      guard sources.contains(name) else { throw Problem("Unknown source file.") }
      let override = Self.overrides.appendingPathComponent(name)
      if files.contains(name), FileManager.default.fileExists(atPath: override.path) {
        return override
      }
      return Self.host.bundleURL.appendingPathComponent(name + ".source")
    }
    func prepare(_ build: String, at root: URL) throws {
      guard let version = Int(build), (2...99_999_999).contains(version), String(version) == build
      else { throw Problem("Enter a build number from 2 to 99999999.") }
      let fm = FileManager.default
      let code = root.appendingPathComponent("Sources")
      try fm.createDirectory(at: code, withIntermediateDirectories: true)
      let app = Self.host.bundleURL
      for name in sources {
        try fm.copyItem(at: source(name), to: code.appendingPathComponent(name + ".swift"))
      }
      let assets = ["Assets.car", "AppIcon60x60@2x.png", "AppIcon76x76@2x~ipad.png"]
      var mapping: [[String: String]] = []
      for file in resources + assets {
        let from: URL
        if assets.contains(file) {
          from = app.appendingPathComponent(Self.product + "-" + file + ".source")
        } else if file.hasSuffix(".source"), sources.contains(String(file.dropLast(7))) {
          from = try source(String(file.dropLast(7)))
        } else {
          from = app.appendingPathComponent(file)
        }
        try fm.copyItem(at: from, to: root.appendingPathComponent(file))
        mapping.append(["path": file, "destination": file])
      }
      // The private linker and SDK are pinned bootstrap inputs. No signing key,
      // pairing record, session, or writable app directory is a build resource.
      let input = try Data(contentsOf: root.appendingPathComponent("Native.b64"), options: .mappedIfSafe)
      guard let native = Data(base64Encoded: input) else { throw Problem("Invalid linker archive.") }
      try native.write(to: root.appendingPathComponent("libteam_install.a"), options: .atomic)
      let flags =
        ["-D", "DUO_WORKBENCH", "-import-objc-header", "${PROJECT}/Bridge.source"]
        + (Self.hostIsTeam ? [] : ["-D", "DUO_TEAM"])
      let target: [String: Any] = [
        "name": Self.product, "sources": ["Sources"],
        "swiftFlags": flags, "parseAsLibrary": true,
      ]
      let manifest: [String: Any] = [
        "schemaVersion": 1, "name": Self.product, "executableTarget": Self.product,
        "bundleIdentifier": Self.target, "targets": [target], "deploymentTarget": "17.0",
        "frameworks": frameworks, "libraries": ["z", "compression"],
        "linkFiles": ["libteam_install.a"],
        "reuseCompilerEngine": true, "resources": mapping,
        "shortVersion": "0.1.0", "buildVersion": build, "infoPlist": Self.product + "-Info.source",
      ]
      try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys)
        .write(to: root.appendingPathComponent("xtool-mobile.json"), options: .atomic)
    }
  }

  #if os(iOS)
    struct SourceEditor: View {
      @Environment(\.dismiss) private var dismiss
      let kit: CompanionKit
      let file: String
      let changed: () -> Void
      @State private var source = ""
      @State private var issue = ""
      @State private var loaded = false
      var body: some View {
        NavigationStack {
          VStack {
            if !issue.isEmpty { Text(issue).foregroundStyle(.red) }
            TextEditor(text: $source).font(.system(.footnote, design: .monospaced))
              .autocorrectionDisabled().textInputAutocapitalization(.never)
              .disabled(!loaded)
          }.navigationTitle(file + ".swift").navigationBarTitleDisplayMode(.inline)
            .toolbar {
              ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
              ToolbarItem(placement: .bottomBar) {
                Button("Load bundled source") {
                  do {
                    source = try String(
                      contentsOf: Bundle.main.bundleURL
                        .appendingPathComponent(file + ".source"), encoding: .utf8)
                    loaded = true
                    issue = ""
                  } catch { issue = error.localizedDescription }
                }
              }
              ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                  do {
                    try FileManager.default.createDirectory(
                      at: CompanionKit.overrides, withIntermediateDirectories: true)
                    try Data(source.utf8).write(
                      to: CompanionKit.overrides.appendingPathComponent(file),
                      options: [.atomic, .completeFileProtection])
                    changed()
                    dismiss()
                  } catch { issue = error.localizedDescription }
                }.disabled(!loaded || source.isEmpty || source.utf8.count > 512 * 1024)
              }
            }
            .task {
              do {
                source = try String(contentsOf: kit.source(file), encoding: .utf8)
                loaded = true
              } catch { issue = error.localizedDescription }
            }
        }
      }
    }
  #endif
#endif
