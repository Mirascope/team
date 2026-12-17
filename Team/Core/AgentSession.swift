import Foundation
import JavaScriptCore

enum ResponseChoice: Equatable {
  case quiet
  case reaction(String)
  case reply(String, String?)
  case work(String, String?)
  case report(String)
  static let reactions = ["❤️", "👍", "👎", "😂", "‼️", "❓", "🎉", "👀"]
  static func parse(_ raw: String) -> Self {
    let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    let lines = value.split(maxSplits: 1, whereSeparator: \.isNewline)
    let header = lines.first?.split(separator: " ").map(String.init) ?? []
    let text =
      lines.dropFirst().first.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
    let emoji = header.count == 2 && reactions.contains(header[1]) ? header[1] : nil
    switch header.first {
    case "SILENT" where header.count == 1 && text.isEmpty: return .quiet
    case "REACT" where text.isEmpty:
      return emoji.map(ResponseChoice.reaction) ?? .quiet
    case "WORK":
      return .work(String((text.isEmpty ? "Working on your request" : text).prefix(70)), emoji)
    default:
      let body = header.first == "REPLY" && !text.isEmpty ? text : value
      if reactions.contains(body) { return .reaction(body) }
      return body.count > 260 || body.split(separator: "\n").count > 3 || body.contains("```")
        ? .report(body) : .reply(body, emoji)
    }
  }
}

struct AgentWork: Codable, Equatable {
  enum Phase: String, Codable {
    case working, waiting, stopped, steered, complete, interrupted, failed
  }
  var phase: Phase = .working
  var steps: [String] = []
  var output = ""
  var steering: String?
  var progress: String {
    switch phase {
    case .working: steps.last ?? "Starting on this device"
    case .waiting: "Needs your approval"
    case .stopped: "Stopped"
    case .steered: "Steered"
    case .interrupted: "Interrupted"
    case .failed: "Couldn’t finish"
    case .complete: "Completed"
    }
  }
}
struct AgentNote: Codable {
  var parent: String?
  var mine: String?
  var theirs: String?
  var edited = false
  var work: AgentWork?
}
struct AgentTurn: Codable {
  enum Stage: String, Codable { case queued, deciding, typing, working }
  let prompt: String
  var stage: Stage = .queued
  var card: String?
}
struct Conversation: Codable {
  var session = UUID()
  var messages: [Post] = []
  var interrupted = false
  var files: [String: [LocalFile]]?
  var localOnly: Set<String>?
  // Optional fields keep existing single-session transcripts decodable.
  var notes: [String: AgentNote]?
  var turn: AgentTurn?
  static let commands: Set<String> = ["/status", "/time", "/files", "/workspace"]
  func post(_ id: String?) -> Post? { messages.last { $0.id == id } }
  func note(_ id: String) -> AgentNote { notes?[id] ?? AgentNote() }
  mutating func annotate(_ id: String, _ change: (inout AgentNote) -> Void) {
    var n = note(id)
    change(&n)
    if notes == nil { notes = [:] }
    notes?[id] = n
  }
  func root(_ id: String) -> String {
    var id = id
    var seen = Set<String>()
    while let parent = note(id).parent, seen.insert(id).inserted { id = parent }
    return id
  }
  mutating func append(_ post: Post, local: Bool, parent: String? = nil) {
    messages.append(post)
    if let parent { annotate(post.id) { $0.parent = parent } }
    if local {
      if localOnly == nil { localOnly = [] }
      localOnly?.insert(post.id)
    }
  }
  mutating func enqueue(_ value: String, files attachments: [LocalFile], parent: String?) {
    let post = Post(chat: Geometry.agentSession, sender: "me", body: value)
    let target = turn?.card ?? parent ?? turn?.prompt
    if let card = turn?.card {
      annotate(card) {
        $0.work?.phase = .steered
        $0.work?.steering = post.id
      }
    }
    append(post, local: Self.commands.contains(value), parent: target)
    if !attachments.isEmpty {
      if files == nil { files = [:] }
      files?[post.id] = attachments
    }
    turn = AgentTurn(prompt: post.id)
    interrupted = true
  }
  func editable(_ id: String) -> Bool {
    turn?.prompt == id && turn?.stage == .queued
  }
  mutating func edit(_ id: String, value: String?) {
    guard editable(id), let old = messages.last, old.id == id else { return }
    if let value {
      messages[messages.count - 1] = Post(
        id: id, chat: old.chat, sender: old.sender, body: value, sent: old.sent)
      annotate(id) { $0.edited = true }
    } else {
      if let parent = note(id).parent, note(parent).work?.steering == id {
        annotate(parent) {
          $0.work?.steering = nil
          $0.work?.phase = .stopped
        }
      }
      messages.removeLast()
      notes?[id] = nil
      files?[id] = nil
      localOnly?.remove(id)
      turn = nil
      interrupted = false
    }
  }
  mutating func beginWork(_ title: String) {
    guard let prompt = turn?.prompt, turn?.card == nil else { return }
    let card = Post(chat: Geometry.agentSession, sender: "agent", body: title)
    append(card, local: localOnly?.contains(prompt) == true, parent: prompt)
    annotate(card.id) { $0.work = AgentWork() }
    turn?.card = card.id
    turn?.stage = .working
  }
  mutating func updateWork(_ change: (inout AgentWork) -> Void) {
    guard let card = turn?.card, var w = note(card).work else { return }
    change(&w)
    annotate(card) { $0.work = w }
  }
  mutating func finish(_ phase: AgentWork.Phase = .complete, text: String? = nil) {
    if let prompt = turn?.prompt, let text {
      append(
        Post(chat: Geometry.agentSession, sender: "agent", body: text),
        local: localOnly?.contains(prompt) == true, parent: prompt)
    }
    updateWork { $0.phase = phase }
    interrupted = phase == .interrupted || phase == .failed
    turn = nil
  }
  var history: [[String: String]] {
    // Keep the initiating user message last when retrying a failed card. Include
    // previous effects so the model can reconcile work instead of repeating it.
    var context = messages.filter { localOnly?.contains($0.id) != true && $0.id != turn?.card }
    if let prompt = turn?.prompt, let index = context.lastIndex(where: { $0.id == prompt }),
      index != context.indices.last
    {
      context.append(context.remove(at: index))
    }
    return context.suffix(50).map { post in
      let meta = note(post.id)
      var body = post.body
      if let parent = self.post(meta.parent), localOnly?.contains(parent.id) != true {
        body = "[Reply to \(parent.sender): \(parent.body.prefix(220))]\n" + body
      }
      if let w = meta.work {
        let steps = w.steps.suffix(12).map { String($0.prefix(120)) }.joined(separator: " · ")
        body += "\n[\(w.progress)] " + steps + "\n" + w.output.prefix(3200)
      }
      if let emoji = meta.mine { body += "\n[User reacted \(emoji)]" }
      if let emoji = meta.theirs { body += "\n[Mira reacted \(emoji)]" }
      return ["role": post.sender == "me" ? "user" : "assistant", "content": body]
    }
  }
}

// One JS VM per work run. Pi controls tool sequencing and follow-up model requests.
// No eval of model content, filesystem, networking or credentials in the JS environment.
@MainActor final class PiLoop {
  enum Failure: Error { case invalidEvent }
  private let js = JSContext()!
  init(_ history: [[String: String]], tools: [[String: Any]]) {
    js.evaluateScript(piBundle)
    js.objectForKeyedSubscript("start")?.call(withArguments: [history, tools])
  }
  func next() throws -> [String: Any] {
    guard let value = js.objectForKeyedSubscript("pending")?.call(withArguments: [])?.toString(),
      let event = try JSONSerialization.jsonObject(with: Data(value.utf8)) as? [String: Any]
    else { throw Failure.invalidEvent }
    return event
  }
  func resume(_ result: Any) {
    js.objectForKeyedSubscript("resume")?.call(withArguments: [result])
  }
}
