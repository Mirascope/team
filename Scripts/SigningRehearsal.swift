#if DEBUG && MIRA_SIGNING_REHEARSAL
import Foundation

// Compiled only into the temporary Xcode test host. Never set the live
// selection, mark an update as signed or hand this output to the installer.
enum SigningRehearsal {
  static func run(_ candidate: Update) throws {
    let fm = FileManager.default
    let host = Bundle.main.bundleURL
    let root = candidate.dir
    defer { try? fm.removeItem(at: root) }
    let output = Vault.home.appendingPathComponent("rehearsal.ipa")
    if fm.fileExists(atPath: output.path) { try fm.removeItem(at: output) }
    let fixture = try PropertyListDecoder().decode(
      [String: Data].self, from: Data(contentsOf: host.appendingPathComponent("Rehearsal.plist")))
    guard var key = fixture["test.der"] else { throw Problem("No disposable identity.") }
    defer { key.resetBytes(in: 0..<key.count) }
    for name in ["Team.cer", "Issuer.cer", "Team.profile"] {
      guard let value = fixture[name] else { throw Problem("Missing rehearsal material.") }
      try value.write(to: root.appendingPathComponent(name))
    }
    for name in ["Info.plist", "Kit.plist"] {
      try fm.copyItem(at: host.appendingPathComponent(name), to: root.appendingPathComponent(name))
    }
    _ = try key.withUnsafeBytes { bytes in
      try response(team_sign(root.path, root.path, bytes.bindMemory(to: UInt8.self).baseAddress,
                             bytes.count, Vault.target, "TESTSIGN01"))
    }
    try fm.moveItem(at: root.appendingPathComponent("signed.ipa"), to: output)
    try fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: output.path)
  }
}
#endif
