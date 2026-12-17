import XCTest

@testable import TeamCore

final class AgentTests: XCTestCase {
  @MainActor func testPi() async throws {
    let loop = PiLoop(
      [["role": "user", "content": "review"]],
      tools: [
        [
          "name": "list", "description": "list",
          "parameters": ["type": "object", "properties": [:], "required": []] as [String: Any],
        ]
      ])
    XCTAssertEqual(try loop.next()["kind"] as? String, "model")
    loop.resume([
      ["type": "toolCall", "name": "list", "id": "call1", "arguments": [:]] as [String: Any]
    ])
    XCTAssertEqual(try loop.next()["kind"] as? String, "tool")
    loop.resume("A.swift")
    let input = try XCTUnwrap(try loop.next()["input"] as? [[String: Any]])
    XCTAssertEqual(input.last?["output"] as? String, "A.swift")
    loop.resume([["type": "text", "text": "Done"]])
    XCTAssertEqual(try loop.next()["kind"] as? String, "done")
  }
}

extension AgentTests {
  func testGit() throws {
    let repo = DuoRepository(
      root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    defer { try? FileManager.default.removeItem(at: repo.root) }
    try repo.prepare(templates: nil)
    XCTAssertThrowsError(try repo.read("../README.md"))
    XCTAssertThrowsError(try repo.read(".git/HEAD"))
    XCTAssertThrowsError(
      try repo.commit(name: "README.md", previous: nil, content: "oops", message: "bad"))
    let sha = try repo.commit(
      name: "Agent.swift", previous: nil, content: "// 🐸\n", message: "Add Agent")
    XCTAssertTrue(try repo.status().contains("clean"))
    #if os(macOS)
      for args in [
        ["fsck", "--full"], ["diff", "--exit-code", "HEAD"],
        ["show", "--format=%H", "HEAD:Agent.swift"],
      ] {
        let git = Process()
        git.currentDirectoryURL = repo.root
        git.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        git.arguments = args
        try git.run()
        git.waitUntilExit()
        XCTAssertEqual(git.terminationStatus, 0)
      }
    #endif
    XCTAssertTrue(try repo.status().contains(sha.prefix(8)))
  }
}

extension AgentTests {
  func testDecisionsAreBounded() {
    XCTAssertEqual(ResponseChoice.parse("SILENT"), .quiet)
    XCTAssertEqual(ResponseChoice.parse("REACT 🎉"), .reaction("🎉"))
    XCTAssertEqual(ResponseChoice.parse("REPLY ❤️\nThank you"), .reply("Thank you", "❤️"))
    XCTAssertEqual(
      ResponseChoice.parse("WORK 👀\nCheck the compiler"), .work("Check the compiler", "👀"))
    for output in [String(repeating: "x", count: 261), "1\n2\n3\n4", "```swift\nlet x = 1\n```"] {
      XCTAssertEqual(ResponseChoice.parse("REPLY\n" + output), .report(output))
    }
  }
  func testQueuedEditAndUndo() throws {
    var state = Conversation()
    state.enqueue("One", files: [], parent: nil)
    let id = try XCTUnwrap(state.turn?.prompt)
    state.edit(id, value: "Two")
    XCTAssertEqual(state.post(id)?.body, "Two")
    state.edit(id, value: nil)
    XCTAssertTrue(state.messages.isEmpty)
    state.enqueue("Three", files: [], parent: nil)
    let committed = try XCTUnwrap(state.turn?.prompt)
    state.turn?.stage = .deciding
    state.edit(committed, value: nil)
    XCTAssertEqual(state.post(committed)?.body, "Three")
  }
  func testSteeringAndLocalContext() throws {
    var state = Conversation()
    state.enqueue("/workspace", files: [], parent: nil)
    state.beginWork("Private project")
    state.updateWork { $0.output = "Private file" }
    let card = try XCTUnwrap(state.turn?.card)
    state.enqueue("Focus", files: [], parent: nil)
    let steer = try XCTUnwrap(state.turn?.prompt)
    state.finish(text: "OK")
    let saved = try JSONDecoder().decode(Conversation.self, from: JSONEncoder().encode(state))
    XCTAssertEqual(saved.note(card).work?.steering, steer)
    XCTAssertEqual(saved.note(card).work?.phase, .steered)
    XCTAssertEqual(saved.note(steer).parent, card)
    XCTAssertEqual(saved.note(try XCTUnwrap(saved.messages.last?.id)).parent, steer)
    XCTAssertEqual(saved.root(steer), saved.messages.first?.id)
    XCTAssertFalse(saved.history.description.contains("Private"))
    XCTAssertEqual(saved.history.count, 2)
  }
  func testExistingSessionsAndInterruption() throws {
    var old = Conversation()
    old.append(Post(chat: "main", sender: "me", body: "Hello"), local: false)
    var state = try JSONDecoder().decode(Conversation.self, from: JSONEncoder().encode(old))
    XCTAssertNil(state.notes)
    state.enqueue("Review", files: [], parent: nil)
    state.beginWork("Review")
    state.updateWork {
      $0.steps.append("Committed abc123")
      $0.output = "Partial"
    }
    let card = try XCTUnwrap(state.turn?.card)
    state.finish(.interrupted)
    XCTAssertTrue(state.interrupted)
    XCTAssertEqual(state.note(card).work?.output, "Partial")
    XCTAssertEqual(state.note(card).work?.phase, .interrupted)
    XCTAssertNil(state.turn)
    let prompt = try XCTUnwrap(state.note(card).parent)
    state.turn = AgentTurn(prompt: prompt, stage: .deciding)
    XCTAssertEqual(state.history.last?["role"], "user")
    XCTAssertEqual(state.history.last?["content"], "Review")
    XCTAssertTrue(state.history.description.contains("Committed abc123"))
  }
}
