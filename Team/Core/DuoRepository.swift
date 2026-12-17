import CryptoKit
import Foundation

/// A private, flat source checkout. No shell, arbitrary paths, shared credentials or remote.
struct DuoRepository: Sendable {
  let root: URL
  private var fm: FileManager { .default }
  private var git: URL { root.appendingPathComponent(".git") }
  private var branch: URL { git.appendingPathComponent("refs/heads/main") }
  enum Failure: LocalizedError {
    case invalidFile, oversized, conflict
    var errorDescription: String? {
      switch self {
      case .invalidFile: "Choose a text file in the Duo workspace."
      case .oversized: "This change exceeds the workspace limit."
      case .conflict: "The workspace changed. Review the file again before saving."
      }
    }
  }
  private func file(_ name: String) throws -> URL {
    guard
      name.range(
        of: #"^[A-Za-z0-9_][A-Za-z0-9_.-]{0,94}\.(swift|md|txt|json|ts|js|css|html)$"#,
        options: .regularExpression) != nil,
      !name.contains("\n"), !name.contains("\r")
    else { throw Failure.invalidFile }
    let url = root.appendingPathComponent(name)
    if (try? fm.destinationOfSymbolicLink(atPath: url.path)) != nil { throw Failure.invalidFile }
    return url
  }
  private func store(_ bytes: Data, _ url: URL) throws {
    try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try bytes.write(to: url, options: [.atomic, .completeFileProtection])
  }
  func prepare(templates: URL?) throws {
    if fm.fileExists(atPath: branch.path) { return }
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    if let templates,
      let data = try? Data(contentsOf: templates.appendingPathComponent("Kit.plist")),
      let kit = try PropertyListSerialization.propertyList(from: data, format: nil)
        as? [String: Any],
      let names = kit["team"] as? [String]
    {
      for name in names {
        let bytes = try Data(contentsOf: templates.appendingPathComponent(name + ".source"))
        try store(bytes, file(name + ".swift"))
      }
    }
    try store(
      Data("Local Mirascope working copy. Changes stay on this device.\n".utf8), file("README.md"))
    try store(Data("ref: refs/heads/main\n".utf8), git.appendingPathComponent("HEAD"))
    _ = try snapshot("Start Duo workspace")
  }
  func files() throws -> [String] {
    try fm.contentsOfDirectory(atPath: root.path).filter { (try? file($0)) != nil }.sorted()
  }
  func read(_ name: String) throws -> String {
    try String(contentsOf: file(name), encoding: .utf8)
  }
  private var head: String? {
    (try? String(contentsOf: branch, encoding: .utf8))?.trimmingCharacters(
      in: .whitespacesAndNewlines)
  }
  func status() throws -> String {
    let committed = try Data(contentsOf: git.appendingPathComponent("index"))
    let working = try indexAndTree(write: false).0
    return "main · " + String((head ?? "").prefix(8))
      + (working == committed ? " · clean" : " · modified") + "\n"
      + (try files()).joined(separator: "\n")
  }
  func commit(name: String, previous: String?, content: String, message: String) throws -> String {
    let url = try file(name)
    guard content.utf8.count <= 128 * 1024, (try files()).count < 128 || previous != nil else {
      throw Failure.oversized
    }
    guard (try? read(name)) == previous else { throw Failure.conflict }
    try store(Data(content.utf8), url)
    return try snapshot(
      String(message.split(whereSeparator: \.isNewline).first?.prefix(96) ?? "Update file"))
  }
  // Git loose objects use SHA-1 as a format identifier. Foundation emits raw DEFLATE.
  private func object(_ type: String, _ data: Data, write: Bool = true) throws -> Data {
    let raw = Data("\(type) \(data.count)\0".utf8) + data
    let digest = Data(Insecure.SHA1.hash(data: raw))
    if write {
      let hex = digest.hexString
      let url = git.appendingPathComponent("objects/" + hex.prefix(2) + "/" + hex.dropFirst(2))
      if !fm.fileExists(atPath: url.path) {
        var a: UInt32 = 1
        var b: UInt32 = 0
        for byte in raw {
          a = (a + UInt32(byte)) % 65521
          b = (b + a) % 65521
        }
        var bytes = Data([0x78, 0x9c])
        bytes.append(try (raw as NSData).compressed(using: .zlib) as Data)
        bytes.appendWord(b << 16 | a)
        try store(bytes, url)
      }
    }
    return digest
  }
  private func indexAndTree(write: Bool) throws -> (Data, Data) {
    let names = try files()
    var index = Data("DIRC".utf8)
    var tree = Data()
    index.appendWord(2)
    index.appendWord(UInt32(names.count))
    for name in names {
      let data = try Data(contentsOf: file(name))
      let blob = try object("blob", data, write: write)
      tree += Data("100644 \(name)\0".utf8) + blob
      var entry = Data(count: 24)
      entry.appendWord(0o100644)
      entry.append(Data(count: 8))
      entry.appendWord(UInt32(data.count))
      entry += blob + Data([0, UInt8(name.utf8.count)]) + Data(name.utf8) + Data([0])
      while entry.count % 8 != 0 { entry.append(0) }
      index += entry
    }
    index += Data(Insecure.SHA1.hash(data: index))
    return (index, tree)
  }
  private func snapshot(_ message: String) throws -> String {
    let (index, tree) = try indexAndTree(write: true)
    let treeID = try object("tree", tree).hexString
    let parent = head.map { "parent \($0)\n" } ?? ""
    let author = "Mira <agent@localhost> \(Int(Date().timeIntervalSince1970)) +0000"
    let text = "tree \(treeID)\n\(parent)author \(author)\ncommitter \(author)\n\n\(message)\n"
    let sha = try object("commit", Data(text.utf8)).hexString
    try store(index, git.appendingPathComponent("index"))
    try store(Data((sha + "\n").utf8), branch)
    return sha
  }
}
extension Data {
  fileprivate var hexString: String { map { String(format: "%02x", $0) }.joined() }
  fileprivate mutating func appendWord(_ word: UInt32) {
    Swift.withUnsafeBytes(of: word.bigEndian) { append(contentsOf: $0) }
  }
}
