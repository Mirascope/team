import Foundation

/// Tiny single-writer store for the first conversation. Publish after the atomic replace.
@MainActor
final class Journal {
    enum Phase: String, Codable {
        case queued, running, awaitingApproval, needsReview, completed
    }

    enum Kind: String, Codable { case checkpoint, tool }

    struct TaskRecord: Identifiable, Codable, Equatable {
        let id: UUID
        let instruction: String
        let kind: Kind
        let origin: String
        let started: Date
        var phase: Phase
        var result: String?
    }

    struct State: Codable, Equatable {
        var version = 1
        var conversation = UUID()
        var tasks: [TaskRecord] = []
    }

    enum Failure: Error { case unsupportedVersion, invalidTransition, emptyInput }
    private let url: URL
    private(set) var state: State

    init(url: URL) throws {
        self.url = url
        if FileManager.default.fileExists(atPath: url.path) {
            state = try JSONDecoder().decode(State.self, from: Data(contentsOf: url))
            guard state.version == 1 else { throw Failure.unsupportedVersion }
            // A tool may have committed an external effect before we recorded its result.
            // Keep the original operation ID and require reconciliation, never blindly retry.
            if state.tasks.contains(where: { $0.phase == .running }) {
                try commit { next in
                    for index in next.tasks.indices where next.tasks[index].phase == .running {
                        next.tasks[index].phase = .needsReview
                    }
                }
            }
        } else {
            state = State()
        }
    }

    private func commit(_ change: (inout State) throws -> Void) throws {
        var next = state
        try change(&next)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(next).write(to: url, options: .atomic)
        state = next
    }

    @discardableResult
    func enqueue(_ text: String, build: String, kind: Kind = .tool, id: UUID = UUID()) throws -> UUID {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { throw Failure.emptyInput }
        if let prior = state.tasks.first(where: { $0.id == id }) {
            guard prior.instruction == input, prior.kind == kind else { throw Failure.invalidTransition }
            return id
        }
        try commit {
            $0.tasks.append(TaskRecord(id: id, instruction: input, kind: kind, origin: build,
                                       started: Date(), phase: .queued))
        }
        return id
    }

    /// Only the deterministic local checkpoint uses this operation. Its observation and
    /// result are committed together. A failed commit leaves the task safely queued.
    func restoreCheckpoint(in build: String) throws {
        guard let task = state.tasks.last, task.kind == .checkpoint, task.origin != build, task.phase == .queued else { return }
        try commit { next in
            let i = next.tasks.count - 1
            next.tasks[i].phase = .completed
            next.tasks[i].result = "Restored in build " + build
        }
    }

    func transition(_ id: UUID, to phase: Phase, result: String? = nil) throws {
        try commit { next in
            guard let i = next.tasks.firstIndex(where: { $0.id == id }) else { throw Failure.invalidTransition }
            switch (next.tasks[i].phase, phase) {
            case (.queued, .awaitingApproval), (.queued, .running), (.awaitingApproval, .running),
                 (.running, .completed), (.needsReview, .completed), (.needsReview, .queued):
                break
            default: throw Failure.invalidTransition
            }
            guard phase != .completed || result?.isEmpty == false else { throw Failure.invalidTransition }
            next.tasks[i].phase = phase
            next.tasks[i].result = phase == .completed ? result : nil
        }
    }
}
