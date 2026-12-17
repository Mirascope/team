import Foundation
import Testing
@testable import TeamCore

@MainActor
struct JournalTests {
    private func run(_ body: (URL) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try body(dir.appendingPathComponent("journal.json"))
    }

    @Test func updateKeepsConversationAndQueuedWork() throws {
        try run { url in
            let a = try Journal(url: url)
            let id = try a.enqueue("Keep this", build: "A", kind: .checkpoint)
            let b = try Journal(url: url)
            #expect(b.state == a.state)
            try b.restoreCheckpoint(in: "A")
            #expect(b.state.tasks.first?.phase == .queued)
            try b.restoreCheckpoint(in: "B")
            try b.restoreCheckpoint(in: "C")
            let c = try Journal(url: url)
            #expect(c.state.tasks.first?.result == "Restored in build B")
            #expect(c.state.tasks.first?.origin == "A")
            #expect(throws: Journal.Failure.invalidTransition) { try c.transition(id, to: .running) }
        }
    }

    @Test func buildUpdatesLeaveRealToolsQueued() throws {
        try run { url in
            let a = try Journal(url: url)
            try a.enqueue("Deploy", build: "A")
            let b = try Journal(url: url)
            try b.restoreCheckpoint(in: "B")
            #expect(a.state == b.state)
        }
    }

    @Test func interruptedToolsNeedReviewAndApprovalsStayPending() throws {
        try run { url in
            let a = try Journal(url: url)
            let first = try a.enqueue("Deploy", build: "A")
            let second = try a.enqueue("Send email", build: "A")
            try a.transition(first, to: .running)
            try a.transition(second, to: .awaitingApproval)
            let b = try Journal(url: url)
            #expect(b.state.tasks.map(\.phase) == [.needsReview, .awaitingApproval])
            #expect(throws: Journal.Failure.invalidTransition) { try b.transition(first, to: .running) }
            try b.transition(first, to: .completed, result: "Verified remotely")
            #expect(try Journal(url: url).state == b.state)
        }
    }

    @Test func deduplicateAndRejectConflictingIDs() throws {
        try run { url in
            let a = try Journal(url: url)
            let id = try a.enqueue("Deploy", build: "A")
            _ = try a.enqueue("Deploy", build: "A", id: id)
            #expect(a.state.tasks.count == 1)
            #expect(throws: Journal.Failure.invalidTransition) { _ = try a.enqueue("Send", build: "B", id: id) }
        }
    }

    @Test func failureNeverPublishesOrOverwritesBadData() throws {
        try run { url in
            let a = try Journal(url: url)
            let dir = url.deletingLastPathComponent()
            try Data("blocked".utf8).write(to: dir)
            #expect(throws: (any Error).self) { _ = try a.enqueue("Change", build: "A") }
            #expect(a.state.tasks.isEmpty)
            try FileManager.default.removeItem(at: dir)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let broken = Data("broken".utf8)
            try broken.write(to: url)
            #expect(throws: (any Error).self) { _ = try Journal(url: url) }
            #expect(try Data(contentsOf: url) == broken)
        }
    }
}
