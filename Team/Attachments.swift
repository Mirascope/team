import CryptoKit
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

extension LocalFile {
  static func folder(owner: String) -> URL {
    let key = SHA256.hash(data: Data(owner.utf8)).map { String(format: "%02x", $0) }.joined()
    return URL.applicationSupportDirectory.appendingPathComponent("files-" + key, isDirectory: true)
  }

  static func pick(_ urls: [URL], owner: String) async throws -> [LocalFile] {
    try await Task.detached(priority: .userInitiated) {
      let folder = Self.folder(owner: owner)
      var files = [Self]()
      do {
        for url in urls {
          let scoped = url.startAccessingSecurityScopedResource()
          defer { if scoped { url.stopAccessingSecurityScopedResource() } }
          let coordinator = NSFileCoordinator()
          var issue: NSError?
          var result: Result<Self, Error>?
          coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &issue) {
            source in
            result = Result { try Self.store(source, in: folder) }
          }
          if let issue { throw issue }
          guard let result else { throw Failure.missing }
          files.append(try result.get())
        }
        return files
      } catch {
        for file in files { try? FileManager.default.removeItem(at: file.url(in: folder)) }
        throw error
      }
    }.value
  }

  // Materialize only files explicitly approved for this turn, never historical refs.
  func modelPart(owner: String) throws -> [String: String] {
    let data = try read(in: Self.folder(owner: owner))
    let type = UTType(filenameExtension: (name as NSString).pathExtension)
    if let type, [UTType.png, .jpeg, .gif, .webP].contains(type), let mime = type.preferredMIMEType
    {
      return [
        "type": "input_image",
        "image_url": "data:" + mime + ";base64," + data.base64EncodedString(),
      ]
    }
    if type == .pdf {
      return [
        "type": "input_file", "filename": name,
        "file_data": "data:application/pdf;base64," + data.base64EncodedString(),
      ]
    }
    guard bytes <= 128 * 1024, let contents = String(data: data, encoding: .utf8),
      !contents.contains("\0")
    else {
      throw Notice(
        "Choose a PNG, JPEG, GIF, WebP, PDF or UTF-8 text file up to 128 KB for ChatGPT.")
    }
    return ["type": "input_text", "text": "Attached document “" + name + "”\n" + contents]
  }
}

struct FileChip: View {
  @EnvironmentObject var store: Workspace
  let file: LocalFile
  var remove: (() -> Void)?
  @State private var preview: URL?
  @State private var folder: URL?
  @State private var error: String?
  var body: some View {
    HStack(spacing: 3) {
      Button {
        do {
          let root = LocalFile.folder(owner: store.inbox.me)
          let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
          try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
          folder = directory
          let target = directory.appendingPathComponent((file.name as NSString).lastPathComponent)
          try FileManager.default.linkItem(at: file.url(in: root), to: target)
          preview = target
        } catch { self.error = LocalFile.Failure.missing.localizedDescription }
      } label: {
        Label(file.name, systemImage: "doc").lineLimit(1).truncationMode(.middle)
          .frame(maxWidth: 200, alignment: .leading).fixedSize(horizontal: false, vertical: true)
          .padding(.leading, 12).padding(.trailing, remove == nil ? 12 : 0).frame(minHeight: 40)
      }
      if let remove {
        Button(action: remove) {
          Image(systemName: "xmark.circle.fill").frame(width: 40, height: 40)
        }
        .accessibilityLabel("Remove " + file.name)
      }
    }.font(.subheadline).foregroundStyle(Color.ink).background(
      Color.lavenderPaper, in: Capsule()
    )
    .quickLookPreview($preview)
    .onChange(of: preview) { _, next in
      if next == nil, let folder {
        try? FileManager.default.removeItem(at: folder)
        self.folder = nil
      }
    }
    .alert(
      "Attachment", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })
    ) {
      Button("OK") { error = nil }
    } message: {
      Text(error ?? "")
    }
  }
}
