import CryptoKit
import Security
import SwiftUI

struct Notice: LocalizedError {
  let text: String
  init(_ text: String) { self.text = text }
  var errorDescription: String? { text }
}

enum PrivateStore {
  static func query(_ name: String) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: name,
      kSecAttrService as String: Bundle.main.bundleIdentifier! + ".sessions",
    ]
  }
  static func read(_ name: String) -> Data? {
    var q = query(name)
    q[kSecReturnData as String] = true
    var result: CFTypeRef?
    guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess else { return nil }
    return result as? Data
  }
  static func save(_ data: Data, _ name: String) throws {
    let q = query(name)
    let fields = [
      kSecValueData as String: data as Any,
      kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
    ]
    let update = SecItemUpdate(q as CFDictionary, fields as CFDictionary)
    let result =
      update == errSecItemNotFound
      ? SecItemAdd(q.merging(fields) { _, b in b } as CFDictionary, nil) : update
    guard result == errSecSuccess else { throw Notice("Unlock the phone to save this session.") }
  }
  static func remove(_ name: String) { SecItemDelete(query(name) as CFDictionary) }
}
enum API {
  static let base = URL(
    string: "https://mirascopeteam-api-duo-2giesirbmwftxyel.mirascope.workers.dev/v1/")!
  struct Config: Decodable { let googleClientID: String? }
  struct Auth: Codable {
    let token: String
    var person: Person?
  }
  struct Confirmation: Encodable {
    let name: String
    let usePhoto: Bool
  }
  struct Created: Decodable { let id: String }
  struct OK: Decodable { let ok: Bool }
  struct Members: Encodable {
    let members: [String]
    let title: String
  }
  struct Unauthorized: Error {}
  static func get<T: Decodable>(_ path: String, token: String = "", body: Data? = nil) async throws
    -> T
  {
    var request = URLRequest(url: URL(string: path, relativeTo: base)!.absoluteURL)
    request.timeoutInterval = 18
    if !token.isEmpty { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
    if let body {
      request.httpMethod = "POST"
      request.httpBody = body
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    }
    let (data, response) = try await URLSession.shared.data(for: request)
    let status = (response as? HTTPURLResponse)?.statusCode
    if status == 401 { throw Unauthorized() }
    guard status == 200 else {
      throw Notice(
        (try? JSONDecoder().decode([String: String].self, from: data))?["error"]
          ?? "The workspace is unavailable.")
    }
    return try JSONDecoder().decode(T.self, from: data)
  }
}

@MainActor final class Workspace: ObservableObject {
  @Published var screen = Screen()
  @Published var inbox = Inbox()
  @Published var warning: String?
  @Published var online = false
  @Published var authBusy = false
  @Published var syncing = false
  @Published var drafts: [String: Draft] = [:]
  @Published var agent = Mainline()
  @Published var checkpoint: Journal.TaskRecord?
  private var session = ""
  private var socket: URLSessionWebSocketTask?
  private var reader: Task<Void, Never>?
  private var resync = false
  private var active = false
  private var generation = UUID()
  private var cache: URL {
    let key = SHA256.hash(data: Data(session.utf8)).prefix(12).map { String(format: "%02x", $0) }
      .joined()
    return URL.applicationSupportDirectory.appendingPathComponent("inbox-" + key + ".json")
  }
  func dispatch(_ a: Action) {
    if a.type == "signOut" {
      logOut()
      return
    }
    screen.send(a)
  }
  func start(_ revision: String) {
    do {
      let journal = try Journal(
        url: URL.applicationSupportDirectory.appendingPathComponent("team-journal.json"))
      #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--seed-checkpoint"),
          journal.state.tasks.isEmpty
        {
          try journal.enqueue("Hello from the first build", build: revision, kind: .checkpoint)
        }
        let bootstrap = URL.documentsDirectory.appendingPathComponent("development.session")
        if FileManager.default.fileExists(atPath: bootstrap.path) {
          let data = try Data(contentsOf: bootstrap)
          defer { try? FileManager.default.removeItem(at: bootstrap) }
          if data.count == 64, PrivateStore.read("workspace") == nil {
            try PrivateStore.save(data, "workspace")
          }
        }
      #endif
      try journal.restoreCheckpoint(in: revision)
      checkpoint = journal.state.tasks.last
      if let key = PrivateStore.read("workspace"), let value = String(data: key, encoding: .utf8) {
        load(value)
      }
      agent.restore(owner: inbox.me)
    } catch { warning = error.localizedDescription }
    foreground(true)
  }
  private func load(_ value: String) {
    session = value
    if let data = try? Data(contentsOf: cache),
      let cached = try? JSONDecoder().decode(Inbox.self, from: data)
    {
      inbox = cached
    }
    screen.send(Action("authenticated"))
  }
  func foreground(_ isActive: Bool) {
    active = isActive
    reader?.cancel()
    socket?.cancel(with: .goingAway, reason: nil)
    socket = nil
    online = false
    guard active, !session.isEmpty else { return }
    let current = generation
    reader = Task {
      var delay = 1
      while !Task.isCancelled && current == generation {
        await refresh()
        guard !Task.isCancelled, current == generation else { return }
        if inbox.profile?.confirmed == false { return }
        var url = URLComponents(
          url: API.base.appendingPathComponent("live"), resolvingAgainstBaseURL: true)!
        url.scheme = "wss"
        var request = URLRequest(url: url.url!)
        request.setValue("Bearer " + session, forHTTPHeaderField: "Authorization")
        let connection = URLSession.shared.webSocketTask(with: request)
        socket = connection
        connection.resume()
        do {
          while !Task.isCancelled {
            let message = try await connection.receive()
            guard current == generation, !Task.isCancelled else { return }
            if case .string("sync") = message {
              online = true
              delay = 1
              await refresh()
            }
          }
        } catch {
          guard current == generation, !Task.isCancelled else { return }
          online = false
          try? await Task.sleep(for: .seconds(delay))
          delay = min(delay * 2, 30)
        }
      }
    }
  }
  private func commit(_ next: Inbox) throws {
    try FileManager.default.createDirectory(
      at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
    try JSONEncoder().encode(next).write(to: cache, options: [.atomic, .completeFileProtection])
    inbox = next
  }
  func refresh() async {
    guard !session.isEmpty else { return }
    if syncing {
      resync = true
      return
    }
    let current = generation
    syncing = true
    defer {
      if current == generation {
        syncing = false
        if resync {
          resync = false
          Task { await refresh() }
        }
      }
    }
    do {
      for post in inbox.pending {
        guard current == generation else { return }
        let _: Post = try await API.get(
          "messages", token: session, body: JSONEncoder().encode(post))
      }
      while current == generation {
        let page: Page = try await API.get("sync?after=" + String(inbox.cursor), token: session)
        guard current == generation else { return }
        var next = inbox
        next.merge(page)
        try commit(next)
        if agent.owner != next.me { agent.restore(owner: next.me) }
        if !page.more { break }
      }
      #if DEBUG
        try? Data(
          "synced \(inbox.people.count) \(inbox.chats.count) \(inbox.messages.count) \(inbox.pending.count) \(online)"
            .utf8
        ).write(
          to: URL.applicationSupportDirectory.appendingPathComponent("sync-status.txt"),
          options: .atomic)
      #endif
    } catch is API.Unauthorized {
      if current == generation {
        logOut(revoke: false)
        warning = "Your session expired. Please sign in again."
      }
    } catch {
      if !Task.isCancelled && current == generation { online = false }
    }
  }
  @discardableResult func send(_ text: String, room: String, files: [LocalFile] = []) -> Bool {
    guard let body = Screen.message(text), inbox.chats.contains(where: { $0.id == room }) else {
      return false
    }
    var next = inbox
    let post = Post(chat: room, sender: inbox.me, body: body)
    next.pending.append(post)
    if !files.isEmpty {
      if next.localFiles == nil { next.localFiles = [:] }
      next.localFiles?[post.id] = files
    }
    do {
      try commit(next)
      drafts[room] = nil
      Task { await refresh() }
      return true
    } catch {
      warning = "Couldn’t save this message on the phone."
      return false
    }
  }
  func create(_ ids: [String], title: String) async {
    let current = generation
    do {
      let chat: API.Created = try await API.get(
        "chats", token: session, body: JSONEncoder().encode(API.Members(members: ids, title: title))
      )
      guard current == generation else { return }
      await refresh()
      if current == generation { dispatch(Action("open", chat.id)) }
    } catch { warning = error.localizedDescription }
  }
  func signIn() async {
    guard !authBusy else { return }
    authBusy = true
    defer { authBusy = false }
    do {
      let config: API.Config = try await API.get("config")
      guard let client = config.googleClientID, !client.isEmpty else {
        throw Notice(
          "Google sign-in isn’t set up for this build yet. A development account requires a separate test session."
        )
      }
      let auth = try await OAuth.google(client)
      let result: API.Auth = try await API.get(
        "google", body: JSONEncoder().encode(API.Auth(token: auth)))
      try PrivateStore.save(Data(result.token.utf8), "workspace")
      load(result.token)
      if let person = result.person {
        inbox = Inbox(me: person.id, people: [person])
        try? commit(inbox)
        agent.restore(owner: person.id)
      }
      foreground(true)
    } catch is API.Unauthorized {
      warning = "Google couldn’t verify this sign-in. Try again."
    } catch { warning = error.localizedDescription }
  }

  func confirmProfile(name: String, usePhoto: Bool) async {
    guard !authBusy, let pending = inbox.profile, pending.confirmed == false else { return }
    let current = generation
    authBusy = true
    defer { authBusy = false }
    do {
      let profile: Person
      #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--profile-fixture") && session.isEmpty {
          profile = Person(
            id: pending.id, name: name, picture: usePhoto ? pending.picture : nil, confirmed: true)
        } else {
          profile = try await saveProfile(name: name, usePhoto: usePhoto)
        }
      #else
        profile = try await saveProfile(name: name, usePhoto: usePhoto)
      #endif
      guard current == generation, profile.id == pending.id, profile.confirmed == true else {
        return
      }
      var next = inbox
      next.people = next.people.map { $0.id == profile.id ? profile : $0 }
      if session.isEmpty {
        inbox = next
        return
      }
      try commit(next)
      foreground(true)
    } catch is API.Unauthorized {
      if current == generation {
        logOut(revoke: false)
        warning = "Sign in again to finish your profile."
      }
    } catch { if current == generation { warning = error.localizedDescription } }
  }
  private func saveProfile(name: String, usePhoto: Bool) async throws -> Person {
    try await API.get(
      "profile", token: session,
      body: JSONEncoder().encode(API.Confirmation(name: name, usePhoto: usePhoto)))
  }
  private func logOut(revoke: Bool = true) {
    let old = session
    if !old.isEmpty { try? FileManager.default.removeItem(at: cache) }
    PrivateStore.remove("workspace")
    generation = UUID()
    session = ""
    foreground(false)
    syncing = false
    resync = false
    inbox = Inbox()
    drafts = [:]
    screen.send(Action("expired"))
    agent.disconnect()
    if revoke && !old.isEmpty {
      Task { let _: API.OK? = try? await API.get("signout", token: old, body: Data("{}".utf8)) }
    }
  }
}
