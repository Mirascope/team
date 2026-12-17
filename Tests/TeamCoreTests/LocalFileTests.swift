import Foundation
import Testing

@testable import TeamCore

struct LocalFileTests {
  @Test func foldRevealsMoreOfTheSameDrawing() {
    let cover = Screen.meadow(in: CGSize(width: 466, height: 678))
    let wide = Screen.meadow(in: CGSize(width: 951, height: 669))
    #expect(cover.width == wide.width && cover.height == wide.height)
    #expect(wide.width >= 951 && wide.height >= 669)
    #expect(wide.width / wide.height == 1.5)
  }
  @Test func referencesStayLocalAcrossDelivery() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let source = root.appendingPathComponent("notes.txt")
    let body = Data("private content".utf8)
    try body.write(to: source)
    let folder = root.appendingPathComponent("user")
    let reference = try LocalFile.store(source, in: folder)
    try FileManager.default.removeItem(at: source)
    #expect(try reference.read(in: folder) == body)
    #expect(throws: LocalFile.Failure.self) { try reference.read(in: root) }
    #expect(throws: LocalFile.Failure.self) { try LocalFile.store(folder, in: folder) }
    let room = Room(id: "chat", title: "", members: ["a", "b"], created: 1)
    let post = Post(chat: room.id, sender: "a", body: "Hello")
    var box = Inbox(me: "a", pending: [post], localFiles: [post.id: [reference]])
    let wire = String(decoding: try JSONEncoder().encode(box.pending), as: UTF8.self)
    #expect(!wire.contains(reference.name) && !wire.contains(reference.id.uuidString))
    var restored = try JSONDecoder().decode(Inbox.self, from: JSONEncoder().encode(box))
    restored.merge(
      Page(me: "a", people: [], chats: [room], messages: [post], cursor: 1, more: false))
    #expect(restored.localFiles?[post.id] == [reference])
    box.merge(Page(me: "b", people: [], chats: [], messages: [], cursor: 2, more: false))
    #expect(box.localFiles == nil)
  }
}
