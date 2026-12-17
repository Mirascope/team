import SwiftUI

struct Chats: View {
  @EnvironmentObject var store: Workspace
  @Environment(\.hasActionRail) private var rail
  @State private var query = ""
  @FocusState private var searching: Bool
  var layout: Screen.Layout { store.screen.layout }
  var body: some View {
    Group {
      if layout == .stack {
        NavigationStack(
          path: Binding(
            get: { store.screen.room.map { [$0] } ?? [] },
            set: { if $0.isEmpty && layout == .stack { store.dispatch(Action("back")) } }
          )
        ) {
          list.ignoresSafeArea(.container, edges: rail ? .top : [])
            .toolbar(rail ? .visible : .hidden, for: .navigationBar)
            .accountToolbar(.chat).navigationDestination(for: String.self) { id in
              if let room = store.inbox.chats.first(where: { $0.id == id }) {
                RoomView(room: room).accountToolbar(.chat, thread: true)
              } else {
                ProgressView().task { await store.refresh() }
              }
            }
        }
      } else {
        AccountSurface(tab: .chat) {
          HStack(spacing: 0) {
            if store.screen.showsList {
              list.frame(width: Geometry.sidebar)
                .overlay(alignment: .trailing) { Divider() }
                .transition(.move(edge: .leading).combined(with: .opacity))
            }
            Group {
              if let room = current {
                RoomView(room: room).id(room.id)
              } else {
                VStack(spacing: 0) {
                  ThreadBar { EmptyView() }
                  Spacer()
                  Button {
                    if layout == .drawer && !store.screen.showsList {
                      store.dispatch(Action("showList"))
                    } else {
                      store.dispatch(Action("compose"))
                    }
                  } label: {
                    Label(
                      layout == .drawer && !store.screen.showsList
                        ? "Conversations" : "New message",
                      systemImage:
                        layout == .drawer && !store.screen.showsList
                        ? "sidebar.left" : "square.and.pencil"
                    )
                    .font(.pencil(25))
                  }
                  Spacer()
                }.frame(maxWidth: .infinity)
              }
            }
            .overlay(alignment: .leading) {
              if layout == .drawer && !store.screen.showsList {
                Color.clear.frame(width: 18).contentShape(Rectangle())
                  .gesture(
                    DragGesture(minimumDistance: 16).onEnded { drag in
                      if drag.translation.width > 42
                        && abs(drag.translation.height) < drag.translation.width
                      {
                        store.dispatch(Action("showList"))
                      }
                    }
                  ).accessibilityHidden(true)
              }
            }
          }.animation(.snappy(duration: 0.28), value: store.screen.showsList)
        }
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity).background { Paper() }
  }
  var current: Room? { store.inbox.chats.first { $0.id == store.screen.room } }
  var rooms: [Room] {
    store.inbox.chats.filter { room in
      query.isEmpty || store.inbox.title(room).localizedCaseInsensitiveContains(query)
        || store.inbox.thread(room.id).contains { $0.body.localizedCaseInsensitiveContains(query) }
    }.sorted {
      (store.inbox.thread($0.id).last?.sent ?? $0.created)
        > (store.inbox.thread($1.id).last?.sent ?? $1.created)
    }
  }
  var list: some View {
    ScrollView {
      LazyVStack(spacing: 0) {
        ForEach(rooms) { room in
          Button {
            searching = false
            store.dispatch(Action("open", room.id))
          } label: {
            RoomRow(room: room, post: store.inbox.thread(room.id).last)
          }.buttonStyle(.plain)
          Divider().padding(.leading, 78)
        }
        if rooms.isEmpty {
          VStack(spacing: 16) {
            Image(systemName: query.isEmpty ? "paperplane" : "magnifyingglass").font(.largeTitle)
              .foregroundStyle(Color.mirple)
            Text(query.isEmpty ? "Start a conversation" : "No matches").font(.pencil(24))
            if query.isEmpty {
              Button("New message") { store.dispatch(Action("compose")) }.buttonStyle(
                .borderedProminent
              ).buttonBorderShape(.capsule).tint(Color(hex: "5652CD")).foregroundStyle(.white)
            }
          }.padding(.top, 58)
        }
      }.padding(.horizontal, 12).padding(.vertical, 10)
    }.refreshable { await store.refresh() }.scrollDismissesKeyboard(.immediately)
      .floatingBars {
        VStack(spacing: 4) {
          PageHeader {
            Text("Chat").font(.pencil(32))
          } trailing: {
            if layout == .drawer { SidebarButton() }
          }
          if !store.online && !store.syncing {
            Button("Reconnecting · Try now") { store.foreground(true) }.font(.footnote)
          }
        }
      } bottom: {
        HStack(spacing: 10) {
          HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
            TextField("Search", text: $query).textInputAutocapitalization(.never)
              .autocorrectionDisabled().focused($searching).submitLabel(.search)
            if !query.isEmpty {
              Button {
                query = ""
              } label: {
                Image(systemName: "xmark.circle.fill")
              }
              .accessibilityLabel("Clear search")
            }
          }.padding(.horizontal, 14).frame(height: 46).glass(Capsule())
          if searching {
            Button {
              query = ""
              searching = false
            } label: {
              Image(systemName: "xmark").frame(width: 44, height: 44).glass(Circle())
            }.accessibilityLabel("Cancel search")
          } else {
            NewChatButton()
          }
        }.padding(.horizontal, 14).padding(.vertical, 10)
      }
      .background { Paper() }
  }
}

struct NewChatButton: View {
  @EnvironmentObject var store: Workspace
  var body: some View {
    Button {
      store.dispatch(Action("compose"))
    } label: {
      Image(systemName: "square.and.pencil").font(.title3).frame(width: 44, height: 44).glass(
        Circle())
    }.accessibilityLabel("New conversation")
  }
}

struct SidebarButton: View {
  @EnvironmentObject var store: Workspace
  var body: some View {
    Button {
      store.dispatch(Action(store.screen.showsList ? "hideList" : "showList"))
    } label: {
      Image(systemName: "sidebar.left").font(.title3).frame(width: 44, height: 44).glass(Circle())
    }.accessibilityLabel(store.screen.showsList ? "Hide conversations" : "Show conversations")
  }
}

struct ThreadBar<Title: View>: View {
  @Environment(\.hasActionRail) private var rail
  @EnvironmentObject var store: Workspace
  @Environment(\.headerInset) private var inset
  @ViewBuilder var title: () -> Title
  var body: some View {
    let solo = store.screen.layout == .drawer && !store.screen.showsList
    // The portrait status controls occupy the upper trailing corner.
    title()
      .padding(.horizontal, solo ? 3 * (Geometry.target + Geometry.stack) : 0)
      .frame(maxWidth: .infinity, minHeight: Geometry.target)
      .overlay(alignment: .topLeading) {
        if solo {
          HStack(spacing: Geometry.stack) {
            Color.clear.frame(width: Geometry.target)
            SidebarButton()
            NewChatButton()
          }
        }
      }
      .padding(.horizontal, Geometry.gutter)
      .padding(
        .top, rail && store.screen.layout == .stack ? inset - Geometry.foldedAvatarLift : inset)
  }
}

struct RoomIcon: View {
  @EnvironmentObject var store: Workspace
  let room: Room
  var size: CGFloat = 48
  var body: some View {
    if room.members.count > 2 {
      Image(systemName: "person.2.fill").font(.system(size: size * 0.42)).foregroundStyle(Color.ink)
        .frame(width: size, height: size).background(Color.mintPaper, in: Circle())
    } else {
      Avatar(
        person: store.inbox.person(room.members.first(where: { $0 != store.inbox.me }) ?? ""),
        size: size)
    }
  }
}
struct RoomRow: View {
  @EnvironmentObject var store: Workspace
  let room: Room
  let post: Post?
  var body: some View {
    HStack(spacing: 12) {
      RoomIcon(room: room)
      VStack(alignment: .leading, spacing: 5) {
        HStack {
          Text(store.inbox.title(room)).font(.headline).lineLimit(1)
          Spacer()
          if let post {
            Text(Date(timeIntervalSince1970: Double(post.sent) / 1000), style: .time).font(.caption)
              .foregroundStyle(.secondary)
          }
          Image(systemName: "chevron.right").font(.caption2.bold()).foregroundStyle(.tertiary)
        }
        Text(Draft.display(post?.body ?? "New conversation")).font(.subheadline).lineLimit(2)
          .foregroundStyle(
            .secondary)
      }
    }.padding(.horizontal, 10).frame(minHeight: 80).contentShape(Rectangle())
      .background(
        store.screen.room == room.id ? Color.mirple.opacity(0.09) : Color.clear,
        in: RoundedRectangle(cornerRadius: 18))
  }
}
struct ComposeRoom: View {
  @EnvironmentObject var store: Workspace
  @State private var chosen = Set<String>()
  @State private var title = ""
  @State private var busy = false
  var body: some View {
    NavigationStack {
      List {
        if chosen.count > 1 { TextField("Group name", text: $title) }
        Section("To") {
          ForEach(store.inbox.people.filter { $0.id != store.inbox.me }) { p in
            Button {
              if !chosen.insert(p.id).inserted { chosen.remove(p.id) }
            } label: {
              HStack {
                Avatar(person: p, size: 38)
                Text(p.name).foregroundStyle(Color.ink)
                Spacer()
                Image(systemName: chosen.contains(p.id) ? "checkmark.circle.fill" : "circle")
              }.contentShape(Rectangle())
            }
          }
        }
      }.scrollContentBackground(.hidden).softScrollEdges()
        .ignoresSafeArea(.container, edges: .horizontal).background { Paper() }
        .navigationTitle("New message").navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button("Cancel") { store.dispatch(Action("dismiss")) }
          }
          ToolbarItem(placement: .confirmationAction) {
            Button("Create") {
              busy = true
              Task {
                await store.create(Array(chosen), title: chosen.count > 1 ? title : "")
                busy = false
              }
            }.disabled(chosen.isEmpty || busy || title.count > 100)
          }
        }
    }
  }
}
struct RoomView: View {
  @EnvironmentObject var store: Workspace
  let room: Room
  var body: some View {
    Transcript(
      posts: store.inbox.thread(room.id), myID: store.inbox.me, showNames: room.members.count > 2
    ) {
      ThreadBar { header }
    } bottom: {
      Composer(
        draft: Binding(
          get: { store.drafts[room.id] ?? Draft() }, set: { store.drafts[room.id] = $0 }),
        placeholder: "Message"
      ) { text, files in
        store.send(text, room: room.id, files: files)
      }
    }.background { Paper() }.navigationBarTitleDisplayMode(.inline)
      .toolbarBackground(.hidden, for: .navigationBar)
  }
  var header: some View {
    VStack(spacing: 4) {
      RoomIcon(room: room, size: Geometry.threadAvatar)
      Text(store.inbox.title(room)).font(.subheadline.weight(.semibold)).lineLimit(1)
        .padding(.horizontal, 13).padding(.vertical, 5).glass(Capsule())
        .accessibilityIdentifier("conversationTitle")
    }.padding(.bottom, 6).contentShape(Rectangle())
      .onTapGesture {
        UIApplication.shared.sendAction(
          #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
      }
  }
}
extension View {
  @ViewBuilder func startAtLatestMessage() -> some View {
    if #available(iOS 18, *) {
      defaultScrollAnchor(.bottom, for: .initialOffset)
    } else {
      self
    }
  }
}
struct Transcript<Top: View, Bottom: View>: View {
  @EnvironmentObject var store: Workspace
  let posts: [Post]
  let myID: String
  var showNames = false
  var agent = false
  var agentFiles: [String: [LocalFile]]?
  @ViewBuilder var top: () -> Top
  @ViewBuilder var bottom: () -> Bottom
  var body: some View {
    GeometryReader { geo in
      ScrollViewReader { scroll in
        ScrollView {
          LazyVStack(spacing: 6) {
            ForEach(Array(posts.enumerated()), id: \.element.id) { index, p in
              let mine = p.sender == myID
              let group = index == 0 || posts[index - 1].sender != p.sender
              if index == 0 || p.sent - posts[index - 1].sent > 900000 {
                Text(
                  Date(timeIntervalSince1970: Double(p.sent) / 1000).formatted(
                    date: .abbreviated, time: .shortened)
                )
                .font(.caption2.weight(.semibold)).foregroundStyle(.secondary).padding(
                  .vertical, 10)
              }
              VStack(alignment: mine ? .trailing : .leading, spacing: 4) {
                if !mine && group && showNames {
                  Text(store.inbox.person(p.sender)?.name ?? "").font(.caption).foregroundStyle(
                    .secondary
                  ).padding(.leading, 12)
                }
                Text(Draft.display(p.body)).textSelection(.enabled).fixedSize(
                  horizontal: false, vertical: true
                )
                .foregroundStyle(mine ? Color.white : Color.ink)
                .padding(.horizontal, 15).padding(.vertical, 10)
                .background(
                  mine ? Color.sentBubble : Color.surface,
                  in: UnevenRoundedRectangle(
                    topLeadingRadius: 21, bottomLeadingRadius: mine ? 21 : 6,
                    bottomTrailingRadius: mine ? 6 : 21, topTrailingRadius: 21)
                )
                .frame(
                  maxWidth: min(Geometry.bubble, geo.size.width * Geometry.bubbleFraction),
                  alignment: mine ? .trailing : .leading)
                let files = (agent ? agentFiles : store.inbox.localFiles)?[p.id] ?? []
                ForEach(files) { file in
                  FileChip(file: file).contextMenu {
                    Button {
                      if !store.agent.draft.files.contains(file) {
                        guard store.agent.draft.files.count < LocalFile.maxCount else {
                          store.warning = "Attach up to four files at a time."
                          return
                        }
                        store.agent.draft.files.append(file)
                        store.agent.draft.reused.insert(file.id)
                      }
                      store.dispatch(Action("tab", "agent"))
                    } label: {
                      Label("Attach to Mira", systemImage: "paperclip")
                    }
                  }
                }
                if !files.isEmpty {
                  Label("On this iPhone", systemImage: "iphone").font(.caption2).foregroundStyle(
                    .secondary)
                }
                if mine && !agent && (p.seq == nil || index == posts.count - 1) {
                  Text(p.seq == nil ? "Pending" : "Sent").font(.caption2).foregroundStyle(
                    .secondary)
                }
              }.frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading).id(p.id)
            }
          }.padding(.horizontal, 16).padding(.vertical, 14)
        }.startAtLatestMessage().scrollDismissesKeyboard(.interactively)
          .floatingBars(top: top, bottom: bottom)
          .onChange(of: posts.last?.id, initial: true) { _, id in
            if let id { scroll.scrollTo(id, anchor: .bottom) }
          }
      }
    }
  }
}
