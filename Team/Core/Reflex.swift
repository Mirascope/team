import Foundation

// Wire actions, not SwiftUI gestures, drive the native app and headless runner.
struct Action: Codable, Equatable, Sendable {
  let type: String
  let value: String?
  init(_ type: String, _ value: String? = nil) {
    self.type = type
    self.value = value
  }
}
struct Screen: Codable, Equatable, Sendable {
  enum Layout: String, Codable, Sendable {
    case stack, drawer, columns
    init(viewport: CGSize) {
      if min(viewport.width, viewport.height) < Geometry.split {
        self = .stack
      } else {
        self = viewport.width > viewport.height ? .columns : .drawer
      }
    }
  }
  private(set) var layout = Layout.stack
  private(set) var drawerOpen = true
  var showsList: Bool {
    switch layout {
    case .stack: room == nil
    case .drawer: drawerOpen
    case .columns: true
    }
  }
  enum Overlay: String, Codable { case menu, profile, compose, none }
  private(set) var tab = AppTab.home
  private(set) var overlay = Overlay.none
  private(set) var room: String?
  private(set) var signedIn = false
  var session: String? { tab == .agent ? Geometry.agentSession : room }
  var actions: [String] {
    guard signedIn else { return ["signIn"] }
    switch overlay {
    case .menu: return ["dismiss", "profile", "signOut"]
    case .profile: return ["dismiss", "signOut"]
    case .compose: return ["dismiss", "open"]
    case .none:
      var list = ["tab", "menu"]
      if tab == .chat {
        list += ["compose", "open"]
        if layout == .drawer { list.append(drawerOpen ? "hideList" : "showList") }
        if room != nil { list.append("back") }
      }
      return list
    }
  }
  mutating func send(_ action: Action) {
    if action.type == "layout", let next = Layout(rawValue: action.value ?? "") {
      if next == .drawer && layout != next { drawerOpen = room == nil }
      layout = next
      return
    }
    if action.type == "authenticated" {
      signedIn = true
      overlay = .none
      return
    }
    if action.type == "expired" {
      resetAccount()
      return
    }
    guard actions.contains(action.type) else { return }
    switch action.type {
    case "tab":
      guard let choice = AppTab(rawValue: action.value ?? "") else { return }
      if choice == .chat && tab == .chat {
        if layout == .stack { room = nil }
        if layout == .drawer { drawerOpen = true }
      }
      tab = choice
    case "open":
      guard let id = action.value, !id.isEmpty else { return }
      room = id
      drawerOpen = false
      overlay = .none
    case "back":
      room = nil
      drawerOpen = true
    case "showList": drawerOpen = true
    case "hideList": drawerOpen = false
    case "dismiss": overlay = .none
    case "signOut": resetAccount()
    default: if let next = Overlay(rawValue: action.type) { overlay = next }
    }
  }
  private mutating func resetAccount() {
    let current = layout
    self = Screen()
    layout = current
  }
  // Pin the panorama to the upper right. The Duo cover is slightly taller
  // than the open surface, so retain its scale through that transition.
  static func meadow(in viewport: CGSize) -> CGSize {
    let height = max(
      viewport.height, viewport.width / Geometry.meadowAspect,
      viewport.width >= Geometry.split ? Geometry.coverHeight : 0)
    return CGSize(width: height * Geometry.meadowAspect, height: height)
  }
  static func split(_ width: CGFloat) -> Bool { width >= Geometry.split }
  static func greeting(at date: Date, name: String?, calendar: Calendar = .autoupdatingCurrent) -> String {
    let phrase: String
    switch calendar.component(.hour, from: date) {
    case 5..<12: phrase = "Good morning"
    case 12..<17: phrase = "Good afternoon"
    default: phrase = "Good evening"
    }
    guard let first = name?.split(whereSeparator: { $0.isWhitespace }).first,
      !first.contains("@"), first.count <= 18 else { return phrase }
    return phrase + ", " + first
  }
  static func message(_ text: String) -> String? {
    let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
    return !body.isEmpty && body.utf16.count <= Geometry.maximumCharacters ? body : nil
  }
}

struct Person: Identifiable, Codable, Equatable, Sendable {
  let id: String
  var name: String
  var picture: String?
  var confirmed: Bool?
}
struct Room: Identifiable, Codable, Equatable, Sendable {
  let id: String
  let title: String
  let members: [String]
  let created: Int64
}
struct Post: Identifiable, Codable, Equatable, Sendable {
  var id = UUID().uuidString
  let chat: String
  let sender: String
  let body: String
  var sent = Int64(Date().timeIntervalSince1970 * 1000)
  var seq: Int?
}
struct Page: Codable, Sendable {
  let me: String
  let people: [Person]
  let chats: [Room]
  let messages: [Post]
  let cursor: Int
  let more: Bool
}
struct Inbox: Codable, Sendable {
  var me = ""
  var people: [Person] = []
  var chats: [Room] = []
  var messages: [Post] = []
  var pending: [Post] = []
  // Local-only metadata stays out of Post and the wire protocol.
  var localFiles: [String: [LocalFile]]?
  var cursor = 0
  var profile: Person? { person(me) }
  func person(_ id: String) -> Person? { people.first { $0.id == id } }
  func title(_ chat: Room) -> String {
    chat.title.isEmpty
      ? chat.members.filter { $0 != me }.compactMap { person($0)?.name }.joined(separator: ", ")
      : chat.title
  }
  func thread(_ id: String) -> [Post] { (messages + pending).filter { $0.chat == id } }
  mutating func merge(_ page: Page) {
    if page.me != me { self = Inbox(me: page.me) }
    guard page.cursor >= cursor else { return }
    people = page.people
    chats = page.chats
    let allowed = Set(chats.map(\.id))
    messages.removeAll { !allowed.contains($0.chat) }
    var ids = Set(messages.map(\.id))
    for m in page.messages where allowed.contains(m.chat) && ids.insert(m.id).inserted {
      messages.append(m)
    }
    pending.removeAll { ids.contains($0.id) || !allowed.contains($0.chat) }
    let retained = ids.union(pending.map(\.id))
    localFiles = localFiles?.filter { retained.contains($0.key) }
    cursor = page.cursor
  }
}
