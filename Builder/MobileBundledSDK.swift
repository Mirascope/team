import Foundation

/// XTool's runtime revision describes the compiler, not the SDK. Keep the
/// compiler-matched Swift module and the selected SDK in one atomic cache.
enum MobileBundledSDK {
  static let version = "27.3"
  private static let name = "iPhoneOS" + version + ".sdk"
  private enum Failure: Error { case unexpectedSDK }

  static func prepare(archive: URL, under support: URL, report: (String) -> Void) throws
    -> PreparedToolchain
  {
    let fm = FileManager.default
    let cache = support.appendingPathComponent("MiraSDK-" + version, isDirectory: true)
    func validated(_ folder: URL) throws -> PreparedToolchain {
      let receipt = try String(contentsOf: folder.appendingPathComponent("archive.sha256"), encoding: .utf8)
      guard receipt == mobileSDKHash else { throw Failure.unexpectedSDK }
      let tc = PreparedToolchain(root: folder.appendingPathComponent("XToolMobileRuntime"))
      try tc.validateBundledRuntime()
      guard tc.preferrediPhoneOSSDKName() == name, try tc.iPhoneOSSDK().lastPathComponent == name
      else {
        throw Failure.unexpectedSDK
      }
      return tc
    }
    if let current = try? validated(cache) { return current }
    report("Preparing the iOS " + version + " SDK…")
    try fm.createDirectory(at: support, withIntermediateDirectories: true)
    let stage = support.appendingPathComponent(".MiraSDK-staging", isDirectory: true)
    // There is only one foreground build at a time per host. Recover interrupted extraction.
    if fm.fileExists(atPath: stage.path) { try fm.removeItem(at: stage) }
    defer { try? fm.removeItem(at: stage) }
    try MobileRuntimeArchive.extractTar(at: archive, to: stage)
    try mobileSDKHash.write(to: stage.appendingPathComponent("archive.sha256"), atomically: true, encoding: .utf8)
    _ = try validated(stage)
    if fm.fileExists(atPath: cache.path) { try fm.removeItem(at: cache) }
    try fm.moveItem(at: stage, to: cache)
    return try validated(cache)
  }
}
