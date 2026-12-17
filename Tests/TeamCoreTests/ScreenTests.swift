import Foundation
import Testing

@testable import TeamCore

struct ScreenTests {
  @Test func navigationTracksTheDisplayAndKeepsTheRoom() {
    #expect(Screen.Layout(viewport: CGSize(width: 466, height: 678)) == .stack)
    #expect(Screen.Layout(viewport: CGSize(width: 852, height: 393)) == .stack)
    #expect(Screen.Layout(viewport: CGSize(width: 669, height: 951)) == .drawer)
    #expect(Screen.Layout(viewport: CGSize(width: 951, height: 669)) == .columns)
    var screen = Screen()
    screen.send(Action("authenticated"))
    screen.send(Action("tab", "chat"))
    screen.send(Action("layout", "drawer"))
    #expect(screen.showsList)
    screen.send(Action("open", "room"))
    #expect(!screen.showsList)
    screen.send(Action("showList"))
    #expect(screen.showsList && screen.room == "room")
    screen.send(Action("hideList"))
    #expect(!screen.showsList && screen.room == "room")
    screen.send(Action("layout", "columns"))
    screen.send(Action("hideList"))
    #expect(screen.showsList && !screen.actions.contains("hideList"))
    screen.send(Action("layout", "stack"))
    #expect(!screen.showsList && screen.room == "room")
    screen.send(Action("back"))
    #expect(screen.showsList)
  }
  @Test func geometryAndDraftContract() {
    #expect(!Screen.split(466))
    #expect(Screen.split(669))
    #expect(Screen.split(951))
    #expect(Geometry.target >= 44)
    #expect(Screen.message("  ") == nil)
    #expect(Screen.message("  Hello! ") == "Hello!")
    #expect(Screen.message(String(repeating: "🐸", count: 4001)) == nil)
  }
  @Test func restrictsActionsAndKeepsOneMainline() {
    var state = Screen()
    state.send(Action("tab", "chat"))
    state.send(Action("compose"))
    #expect(state.overlay == .none)
    #expect(state.tab == .home && state.actions == ["signIn"])
    state.send(Action("menu"))
    state.send(Action("tab", "agent"))
    #expect(state == Screen())
    state.send(Action("authenticated"))
    state.send(Action("tab", "chat"))
    state.send(Action("open", "room-1"))
    for _ in 0..<3 {
      state.send(Action("tab", "agent"))
      state.send(Action("open", "room-2"))
      #expect(state.session == "main")
      state.send(Action("tab", "chat"))
      #expect(state.session == "room-1")
    }
    state.send(Action("menu"))
    state.send(Action("signOut"))
    #expect(state == Screen())
  }
  @Test func mergePreservesOutboxAndIsolatesAccounts() {
    let room = Room(id: "d", title: "", members: ["one", "two"], created: 1)
    var inbox = Inbox(me: "one")
    var item = Post(chat: "d", sender: "one", body: "once")
    inbox.pending = [item]
    let stale = Page(me: "one", people: [], chats: [room], messages: [], cursor: 0, more: false)
    inbox.merge(stale)
    #expect(inbox.thread("d").count == 1)
    item.seq = 7
    let result = Page(
      me: "one", people: [], chats: [room], messages: [item, item], cursor: 7, more: false)
    inbox.merge(result)
    inbox.merge(result)
    inbox.merge(stale)
    #expect(inbox.pending.isEmpty && inbox.messages == [item] && inbox.cursor == 7)
    inbox.merge(Page(me: "other", people: [], chats: [], messages: [], cursor: 0, more: false))
    #expect(inbox.chats.isEmpty && inbox.messages.isEmpty && inbox.pending.isEmpty)
  }
}
