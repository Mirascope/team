import Foundation

/// Only generated identifiers address files. Names are presentation metadata.
/// No URL supplied in a message is ever resolved as a local reference.
struct LocalFile: Identifiable, Codable, Equatable, Sendable {
  let id: UUID
  let name: String
  let bytes: Int
  static let limit = 8 * 1024 * 1024
  static let maxCount = 4

  enum Failure: LocalizedError {
    case notFile, tooLarge, missing
    var errorDescription: String? {
      switch self {
      case .notFile: "Choose an individual file."
      case .tooLarge: "Choose a file of 8 MB or less."
      case .missing: "This attachment is no longer available on this device."
      }
    }
  }

  func url(in folder: URL) -> URL {
    folder.appendingPathComponent(id.uuidString)
  }

  static func store(_ source: URL, in folder: URL) throws -> Self {
    let values = try source.resourceValues(forKeys: [
      .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
    ])
    guard values.isRegularFile == true, values.isSymbolicLink != true else { throw Failure.notFile }
    guard let size = values.fileSize, size <= limit else { throw Failure.tooLarge }
    let stream = try FileHandle(forReadingFrom: source)
    defer { try? stream.close() }
    let data = try stream.read(upToCount: limit + 1) ?? Data()
    guard data.count <= limit else { throw Failure.tooLarge }
    let ref = Self(id: UUID(), name: source.lastPathComponent, bytes: data.count)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var target = ref.url(in: folder)
    try data.write(to: target, options: [.atomic, .completeFileProtection])
    #if os(iOS)
      var flags = URLResourceValues()
      flags.isExcludedFromBackup = true
      try target.setResourceValues(flags)
    #endif
    return ref
  }

  func read(in folder: URL) throws -> Data {
    guard bytes >= 0, bytes <= Self.limit, let data = try? Data(contentsOf: url(in: folder)),
      data.count == bytes
    else { throw Failure.missing }
    return data
  }
}
