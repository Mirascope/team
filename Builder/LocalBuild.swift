import CryptoKit
import Foundation

func compileProject(
  _ revision: String, project: LocalProject = .mirascope,
  report: @escaping @Sendable (String) -> Void
) throws -> (file: URL, hash: String) {
  let app = Bundle.main.bundleURL
  let support = URL.applicationSupportDirectory
  #if DUO_WORKBENCH
    let outputName = project == .mirascope ? CompanionKit.title : project.rawValue
  #else
    let outputName = project.rawValue
  #endif
  let log = URL.documentsDirectory.appendingPathComponent(
    project == .mirascope ? "last-build.txt" : "last-scene-build.txt")
  func stage(_ line: String) {
    try? Data(line.utf8).write(to: log, options: .atomic)
    report(line)
  }
  do {
    let tc = try MobileBundledSDK.prepare(
      archive: app.appendingPathComponent("Runtime.tar"), under: support, report: stage)
    stage("Opening the Swift compiler…")
    let engine = try MobileCompilerEngine.loadFromApplicationBundle()
    let root = URL.documentsDirectory.appendingPathComponent("Builds")
    let src: URL
    #if DUO_WORKBENCH
      if project == .mirascope {
        src = root.appendingPathComponent(UUID().uuidString)
        try CompanionKit.read().prepare(revision, at: src)
      } else {
        src = try Revision.prepare(
          revision, templates: app, output: root,
          builderID: Bundle.main.bundleIdentifier ?? "", project: project)
      }
    #else
      src = try Revision.prepare(
        revision, templates: app, output: root,
        builderID: Bundle.main.bundleIdentifier ?? "", project: project)
    #endif
    defer { try? FileManager.default.removeItem(at: src) }
    stage("Compiling \(outputName) \(revision) · iOS \(MobileBundledSDK.version)…")
    let product = try MobileProjectBuilder.build(
      project: MobileProject(root: src), toolchain: tc,
      engine: engine, outputDirectory: root,
      log: { line in
        if line.hasPrefix("Build progress:") { report(line) }
      })
    defer { try? FileManager.default.removeItem(at: product.ipaURL) }
    let data = try Data(contentsOf: product.ipaURL, options: .mappedIfSafe)
    let file = URL.documentsDirectory.appendingPathComponent(
      "\(outputName)-\(revision)-unsigned.ipa")
    try data.write(to: file, options: [.atomic, .completeFileProtection])
    let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    stage("Ready: \(file.lastPathComponent)\nSHA-256: \(hash)")
    return (file, hash)
  } catch {
    stage("Build stopped: " + String(describing: error))
    throw error
  }
}
