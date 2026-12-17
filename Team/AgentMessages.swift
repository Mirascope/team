import SwiftUI

private enum AgentOverlay: Identifiable {
  case discussion(String)
  case work(String)
  case actions(String)
  var id: String {
    switch self {
    case .discussion(let key): "thread" + key
    case .work(let key): "work" + key
    case .actions(let key): "actions" + key
    }
  }
}

struct AgentView: View {
  @ObservedObject var agent: Mainline
  @State private var githubOpen = false
  @EnvironmentObject var store: Workspace
  var body: some View {
    GeometryReader { geo in
      if agent.thread.messages.isEmpty {
        VStack(spacing: 0) {
          header
          Spacer(minLength: 0)
          if geo.size.height >= 340 { welcome }
          Spacer(minLength: 0)
          AgentFooter(agent: agent, tight: geo.size.height < 340)
        }
      } else {
        AgentFeed(agent: agent, root: nil) { header }
      }
    }.background { Paper() }
      .sheet(isPresented: $githubOpen) {
        if let repo = agent.github { GitHubPanel(repo: repo) }
      }
  }
  var welcome: some View {
    ViewThatFits(in: .vertical) {
      VStack(spacing: 14) {
        Image("MirascopeWordmark").renderingMode(.template).resizable().scaledToFit()
          .foregroundStyle(Color.mirple).frame(width: 146)
        Text("What’s on your mind?").font(.pencil(30)).multilineTextAlignment(.center)
        Text("One private conversation on this iPhone.").font(.subheadline).foregroundStyle(
          .secondary)
      }.padding().fixedSize(horizontal: false, vertical: true)
      Text("What’s on your mind?").font(.pencil(26)).padding(.vertical, 6)
      Color.clear.frame(height: 0)
    }.screenCentered()
  }
  var header: some View {
    PageHeader {
      Text("Mira").font(.pencil(32))
    } trailing: {
      if agent.connected || agent.github != nil {
        Menu {
          if agent.github != nil {
            Button("GitHub", systemImage: "point.3.connected.trianglepath.dotted") {
              githubOpen = true
            }
          }
          Button("Duo workspace", systemImage: "folder") { agent.submit("/workspace") }.disabled(
            agent.busy)
          Button("Device details", systemImage: "iphone") { agent.submit("/status") }.disabled(
            agent.busy)
          if agent.connected {
            Button("Disconnect ChatGPT", role: .destructive) {
              agent.disconnect()
              agent.restore(owner: store.inbox.me)
            }
          }
        } label: {
          Image(systemName: "ellipsis").frame(width: 44, height: 44).glass(Circle())
            .accessibilityLabel("Mira options")
        }
      } else {
        Color.clear.frame(width: 44, height: 44)
      }
    }
  }
}

private struct AgentFooter: View {
  @ObservedObject var agent: Mainline
  let tight: Bool
  var fallback: String?
  var body: some View {
    VStack(spacing: 0) {
      if let issue = agent.issue {
        Text(issue).font(.footnote).padding(.horizontal).multilineTextAlignment(.center)
        if agent.thread.interrupted && !agent.busy {
          Button(
            agent.thread.messages.last(where: { $0.sender == "me" }).flatMap {
              agent.thread.files?[$0.id]
            }?.isEmpty == false ? "Retry with files" : "Retry last request"
          ) { agent.retry() }.font(.subheadline.bold())
        }
      }
      if agent.unavailable { ProgressView().padding(6) }
      if !tight && !agent.connected && !agent.busy {
        Button("Connect ChatGPT") { agent.connect() }.buttonStyle(.borderedProminent)
          .buttonBorderShape(.capsule).tint(Color.sentBubble).foregroundStyle(.white)
        HStack {
          Text("On this iPhone").foregroundStyle(.secondary)
          ForEach(["/status", "/time", "/workspace"], id: \.self) { cmd in
            Button(cmd) { agent.submit(cmd) }
          }
        }.font(.footnote).padding(.top, 8)
      }
      if let post = agent.thread.post(agent.thread.turn?.card ?? agent.target ?? fallback) {
        HStack {
          Image(systemName: "arrowshape.turn.up.left.fill").foregroundStyle(Color.mirple)
          Text(agent.thread.turn?.card == post.id ? "Steering" : "Replying to").fontWeight(
            .semibold)
          Text(post.body).lineLimit(1).foregroundStyle(.secondary)
          Spacer(minLength: 0)
          if agent.thread.turn?.card == nil && agent.target != nil {
            Button {
              agent.target = nil
            } label: {
              Image(systemName: "xmark.circle.fill").frame(width: 36, height: 36)
            }
            .accessibilityLabel("Cancel reply")
          }
        }.font(.footnote).padding(.horizontal, 20).frame(minHeight: 36)
      }
      Composer(
        draft: $agent.draft,
        placeholder: agent.thread.turn?.card == nil ? "Message Mira" : "Steer Mira",
        busy: agent.unavailable, agent: true
      ) {
        agent.submit($0, files: $1, fromComposer: true, parent: agent.target ?? fallback)
      }
    }
  }
}

private struct AgentFeed<Top: View>: View {
  @ObservedObject var agent: Mainline
  let root: String?
  @ViewBuilder var top: () -> Top
  @State private var overlay: AgentOverlay?
  @State private var highlight: String?
  private var posts: [Post] {
    guard let root else { return agent.thread.messages }
    return agent.thread.messages.filter { agent.thread.root($0.id) == root }
  }
  var body: some View {
    GeometryReader { geo in
      ScrollViewReader { proxy in
        let items = posts
        let typing =
          agent.thread.turn?.stage == .typing
          && (root == nil || agent.thread.root(agent.thread.turn?.prompt ?? "") == root)
        ScrollView {
          LazyVStack(spacing: 12) {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, post in
              let adjacent = i > 0 && agent.thread.note(post.id).parent == items[i - 1].id
              if i == 0 || (!adjacent && post.sent - items[i - 1].sent > 900000) {
                Text(
                  Date(timeIntervalSince1970: Double(post.sent) / 1000).formatted(
                    date: .abbreviated, time: .shortened)
                )
                .font(.caption2.weight(.medium)).foregroundStyle(.secondary).padding(.vertical, 5)
              }
              AgentRow(
                agent: agent, post: post, width: geo.size.width, overlay: $overlay,
                inThread: root != nil, adjacent: adjacent
              ) { id in
                withAnimation {
                  proxy.scrollTo(id, anchor: .center)
                  highlight = id
                }
              }
              .padding(.top, adjacent ? 12 : 0)
              .background(
                Color.mirple.opacity(highlight == post.id ? 0.13 : 0),
                in: RoundedRectangle(cornerRadius: 22)
              )
              .id(post.id)
            }
            if typing { AgentTyping().id("typing") }
          }.overlayPreferenceValue(ReplyAnchors.self) { anchors in
            GeometryReader { geo in
              ForEach(anchors.keys.sorted(), id: \.self) { id in
                if let end = anchors[id], let parent = end.parent, let start = anchors[parent] {
                  ReplyLine(start: geo[start.bounds], end: geo[end.bounds]) {
                    if root == nil {
                      overlay = .discussion(id)
                    } else {
                      withAnimation {
                        proxy.scrollTo(parent, anchor: .center)
                        highlight = parent
                      }
                    }
                  }
                }
              }
            }
          }.padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: Geometry.reading).frame(maxWidth: .infinity)
        }.startAtLatestMessage().scrollDismissesKeyboard(.interactively)
          .floatingBars(top: top) {
            AgentFooter(
              agent: agent, tight: geo.size.height < 340,
              fallback: root == nil ? nil : items.last?.id)
          }
          .onChange(of: typing ? "typing" : items.last?.id, initial: true) { old, id in
            if let id {
              withAnimation(old == nil ? nil : .snappy) { proxy.scrollTo(id, anchor: .bottom) }
            }
          }
          .task(id: highlight) {
            guard highlight != nil else { return }
            try? await Task.sleep(for: .milliseconds(1000))
            if !Task.isCancelled { withAnimation { highlight = nil } }
          }
      }
    }
    .sheet(item: $overlay) { value in
      switch value {
      case .discussion(let id):
        AgentDiscussion(agent: agent, root: agent.thread.root(id)).environment(
          \.hasActionRail, false
        )
        .presentationBackground(.ultraThinMaterial)
      case .actions(let id):
        AgentActions(agent: agent, id: id).presentationDetents([
          .height(
            agent.thread.editable(id)
              ? 368 : agent.thread.turn?.prompt == id || agent.thread.turn?.card == id ? 312 : 268),
          .large,
        ])
        .presentationDragIndicator(.visible)
      case .work(let id): AgentDetail(agent: agent, id: id)
      }
    }
  }
}

private struct AgentDiscussion: View {
  @ObservedObject var agent: Mainline
  let root: String
  @Environment(\.dismiss) var dismiss
  var body: some View {
    AgentFeed(agent: agent, root: root) {
      HStack {
        Text("Replies").font(.pencil(30))
        Spacer()
        Button("Done") { dismiss() }.fontWeight(.semibold).padding(.horizontal, 16).frame(
          height: 40
        ).glass(Capsule())
      }.padding(.horizontal, 20).padding(.vertical, 12)
    }.onChange(of: agent.thread.messages.count) {
      if agent.thread.post(root) == nil { dismiss() }
    }
  }
}

private struct ReplyAnchors: PreferenceKey {
  struct Entry {
    let bounds: Anchor<CGRect>
    let parent: String?
  }
  static var defaultValue: [String: Entry] { [:] }
  static func reduce(value: inout [String: Entry], nextValue: () -> [String: Entry]) {
    value.merge(nextValue(), uniquingKeysWith: { _, new in new })
  }
}

private struct ReplyLine: View {
  let start: CGRect
  let end: CGRect
  let open: () -> Void
  var body: some View {
    let gap = max(0, end.minY - start.maxY)
    let x1 = min(start.maxX - 22, max(start.minX + 22, end.midX))
    let x2 = min(end.maxX - 22, max(end.minX + 22, x1))
    if gap > 0 {
      Button(action: open) {
        Path { path in
          path.move(to: CGPoint(x: x1, y: 0))
          path.addCurve(
            to: CGPoint(x: x2, y: gap),
            control1: CGPoint(x: x1, y: gap * 0.77), control2: CGPoint(x: x2, y: gap * 0.23))
        }.stroke(Color.mirple.opacity(0.44), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
          .frame(maxWidth: .infinity).frame(height: gap).contentShape(Rectangle())
      }.buttonStyle(.plain).offset(y: start.maxY).accessibilityLabel("Show replies")
    }
  }
}

private struct AgentRow: View {
  @ObservedObject var agent: Mainline
  let post: Post
  let width: CGFloat
  @Binding var overlay: AgentOverlay?
  let inThread: Bool
  let adjacent: Bool
  let jump: (String) -> Void
  private func showActions() {
    if agent.thread.editable(post.id) { agent.pauseEdit(post.id) }
    overlay = .actions(post.id)
  }
  var mine: Bool { post.sender == "me" }
  var note: AgentNote { agent.thread.note(post.id) }
  var active: Bool { agent.thread.turn?.prompt == post.id && agent.thread.turn?.card == nil }
  var body: some View {
    let reactions = [note.mine, note.theirs].compactMap { $0 }
    VStack(alignment: mine ? .trailing : .leading, spacing: 4) {
      if !adjacent, let parent = agent.thread.post(note.parent) {
        Button {
          if inThread { jump(parent.id) } else { overlay = .discussion(post.id) }
        } label: {
          HStack(spacing: 6) {
            Text(parent.sender == "me" ? "You" : "Mira").fontWeight(.semibold).foregroundStyle(
              Color.mirple)
            Text(parent.body).lineLimit(1).foregroundStyle(Color.ink.opacity(0.74))
          }.font(.caption).padding(.horizontal, 12).padding(.vertical, 7)
            .background(Color.surface.opacity(0.68), in: Capsule())
            .overlay(Capsule().stroke(Color.ink.opacity(0.13)))
        }.buttonStyle(.plain).accessibilityLabel("Replies to " + String(parent.body.prefix(54)))
          .padding(mine ? .trailing : .leading, 18).padding(.bottom, 2)
      }
      Group {
        if let work = note.work {
          AgentCard(
            agent: agent, post: post, work: work, open: { overlay = .work(post.id) }, jump: jump
          )
          .simultaneousGesture(LongPressGesture().onEnded { _ in showActions() })
        } else {
          Text(Draft.display(post.body)).fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(mine ? .white : Color.ink)
            .padding(.horizontal, 15).padding(.vertical, 10)
            .background(
              mine ? Color.sentBubble : Color.surface,
              in: UnevenRoundedRectangle(
                topLeadingRadius: 21, bottomLeadingRadius: mine ? 21 : 6,
                bottomTrailingRadius: mine ? 6 : 21, topTrailingRadius: 21)
            )
            .contentShape(Rectangle())
            .gesture(
              LongPressGesture().exclusively(before: TapGesture()).onEnded { event in
                switch event {
                case .first: showActions()
                case .second: if note.parent != nil && !inThread { overlay = .discussion(post.id) }
                }
              })
        }
      }.contentShape(Rectangle())
        .accessibilityAction(named: "Message actions") { showActions() }
        .overlay(alignment: mine ? .topLeading : .topTrailing) {
          if !reactions.isEmpty {
            Text(reactions.joined()).font(.subheadline).padding(.horizontal, 7).padding(
              .vertical, 4
            )
            .background(Color.lavenderPaper, in: Capsule()).overlay(
              Capsule().stroke(Color.paper, lineWidth: 2)
            )
            .offset(x: mine ? -9 : 9, y: -15).onTapGesture { overlay = .actions(post.id) }
          }
        }
        .anchorPreference(key: ReplyAnchors.self, value: .bounds) {
          [post.id: .init(bounds: $0, parent: adjacent ? note.parent : nil)]
        }
        .padding(.top, reactions.isEmpty ? 0 : 10)
      ForEach(agent.thread.files?[post.id] ?? []) { file in
        FileChip(file: file).contextMenu {
          Button("Attach again", systemImage: "paperclip") {
            if !agent.draft.files.contains(file) && agent.draft.files.count < LocalFile.maxCount {
              agent.draft.files.append(file)
              agent.draft.reused.insert(file.id)
            }
          }
        }
      }
      if active || note.edited {
        HStack(spacing: 8) {
          if note.edited { Text("Edited").foregroundStyle(.secondary) }
          if active {
            if agent.thread.editable(post.id) {
              Button("Undo Send") { agent.undo(post.id) }
            } else {
              Button("Stop") { agent.stop() }
            }
          }
        }.font(.caption).padding(.horizontal, 6)
      }
    }.overlay(alignment: mine ? .topTrailing : .topLeading) {
      if note.parent != nil && !adjacent {
        Path { path in
          path.move(to: CGPoint(x: 16, y: 15))
          path.addQuadCurve(to: CGPoint(x: 5, y: 26), control: CGPoint(x: 5, y: 15))
          path.addLine(to: CGPoint(x: 5, y: 28))
          path.addQuadCurve(to: CGPoint(x: 16, y: 39), control: CGPoint(x: 5, y: 39))
        }.stroke(Color.mirple.opacity(0.42), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
          .frame(width: 18, height: 56).scaleEffect(x: mine ? -1 : 1).allowsHitTesting(false)
      }
    }.frame(
      maxWidth: min(Geometry.bubble, width * (note.work == nil ? Geometry.bubbleFraction : 0.88)),
      alignment: mine ? .trailing : .leading
    )
    .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
  }
}

private struct AgentTyping: View {
  @Environment(\.accessibilityReduceMotion) var reduceMotion
  var body: some View {
    TimelineView(.animation(minimumInterval: 1 / 20, paused: reduceMotion)) { tick in
      HStack(spacing: 4) {
        ForEach(0..<3, id: \.self) { i in
          Circle().fill(Color.mirple).frame(width: 8, height: 8)
            .opacity(
              reduceMotion
                ? 0.7
                : 0.6 + 0.4 * sin(tick.date.timeIntervalSinceReferenceDate * 7 - Double(i) * 1.4))
        }
      }.padding(.horizontal, 15).padding(.vertical, 16).background(Color.surface, in: Capsule())
    }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement().accessibilityLabel(
      "Mira is typing")
  }
}

private struct AgentCard: View {
  @ObservedObject var agent: Mainline
  let post: Post
  let work: AgentWork
  let open: () -> Void
  let jump: (String) -> Void
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Button(action: open) {
        HStack(spacing: 12) {
          Image(systemName: "chevron.left.forwardslash.chevron.right").font(.headline)
            .foregroundStyle(Color.mirple).frame(width: 40, height: 40).background(
              Color.lavenderPaper, in: Circle())
          VStack(alignment: .leading, spacing: 4) {
            Text(post.body).font(.subheadline.weight(.semibold)).lineLimit(2)
              .multilineTextAlignment(.leading)
            HStack(spacing: 6) {
              if work.phase == .working {
                ProgressView().controlSize(.mini)
              } else {
                Image(
                  systemName: work.phase == .complete
                    ? "checkmark.circle.fill"
                    : work.phase == .steered ? "arrow.turn.down.right" : "pause.circle")
              }
              Text(work.progress).lineLimit(1)
            }.font(.caption).foregroundStyle(Color.mirple)
          }
          Spacer(minLength: 0)
          Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(
            .secondary)
        }.contentShape(Rectangle())
      }.buttonStyle(.plain).accessibilityLabel("View work, " + post.body)
      if agent.thread.turn?.card == post.id || work.steering != nil {
        Divider()
        HStack(spacing: 10) {
          if let id = work.steering {
            Button("Jump to steering message", systemImage: "arrow.down.circle") { jump(id) }
          } else {
            Button(work.phase == .waiting ? "Review" : "View progress", action: open)
            Spacer()
            Button("Stop", systemImage: "stop.fill", role: .destructive) { agent.stop() }
          }
        }.font(.subheadline.weight(.medium)).frame(minHeight: 28)
      }
    }.padding(14).frame(maxWidth: 390, alignment: .leading).background(
      Color.surface, in: RoundedRectangle(cornerRadius: 21)
    )
    .overlay(RoundedRectangle(cornerRadius: 21).stroke(Color.mirple.opacity(0.2)))
  }
}
private struct AgentDetail: View {
  @ObservedObject var agent: Mainline
  let id: String
  @Environment(\.dismiss) var dismiss
  var body: some View {
    NavigationStack {
      ScrollView {
        if let post = agent.thread.post(id), let work = agent.thread.note(id).work {
          VStack(alignment: .leading, spacing: 16) {
            Text(post.body).font(.title2.bold())
            ForEach(Array(work.steps.enumerated()), id: \.offset) { index, step in
              Label(
                step,
                systemImage: index == work.steps.count - 1 && work.phase == .working
                  ? "ellipsis.circle" : "circle.fill"
              )
              .font(.subheadline).foregroundStyle(.secondary)
            }
            if let approval = agent.approval, agent.thread.turn?.card == id {
              VStack(alignment: .leading, spacing: 12) {
                Text(approval.title).font(.headline)
                Text(verbatim: approval.detail).font(.footnote.monospaced()).textSelection(.enabled)
                HStack {
                  Button("Decline") { agent.decide(false) }
                  Spacer()
                  Button(approval.action) { agent.decide(true) }.buttonStyle(.borderedProminent)
                    .tint(Color.sentBubble).foregroundStyle(.white)
                }
              }.padding().background(Color.lavenderPaper, in: RoundedRectangle(cornerRadius: 20))
            }
            if !work.output.isEmpty {
              Divider()
              Text(Draft.display(work.output)).textSelection(.enabled).frame(
                maxWidth: .infinity, alignment: .leading)
              Button("Copy result", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = work.output
              }
            }
          }.padding(20).frame(maxWidth: Geometry.reading, alignment: .leading)
        }
      }.frame(maxWidth: .infinity).background { Paper() }.softScrollEdges()
        .navigationTitle(agent.thread.note(id).work?.progress ?? "Work")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
          if agent.thread.turn?.card == id {
            ToolbarItem(placement: .cancellationAction) {
              Button("Stop", role: .destructive) { agent.stop() }
            }
          }
        }
    }
  }
}

private struct AgentActions: View {
  @ObservedObject var agent: Mainline
  let id: String
  @Environment(\.dismiss) var dismiss
  @State private var edit = ""
  @State private var isEditing = false
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if let post = agent.thread.post(id) {
        if isEditing {
          Text("Edit message").font(.headline)
          TextEditor(text: $edit).padding(8).scrollContentBackground(.hidden).background(
            Color.paper, in: RoundedRectangle(cornerRadius: 16))
          HStack {
            Button("Cancel") {
              agent.endEdit(nil)
              dismiss()
            }
            Spacer()
            Button("Save") {
              agent.endEdit(edit)
              if agent.editing == nil { dismiss() }
            }
            .disabled(Screen.message(edit) == nil).buttonStyle(.borderedProminent)
            .tint(Color.sentBubble).foregroundStyle(.white)
          }
          if let issue = agent.issue { Text(issue).font(.caption) }
        } else {
          Text(post.body).font(.subheadline).lineLimit(2).foregroundStyle(.secondary)
          HStack(spacing: 0) {
            ForEach(ResponseChoice.reactions, id: \.self) { emoji in
              Button {
                agent.react(id, emoji)
                dismiss()
              } label: {
                Text(emoji).font(.title3).frame(maxWidth: .infinity, minHeight: 44)
                  .background(
                    agent.thread.note(id).mine == emoji ? Color.lavenderPaper : Color.clear,
                    in: Circle())
              }.accessibilityLabel("React " + emoji)
            }
          }.padding(4).glass(Capsule())
          Group {
            Button("Reply", systemImage: "arrowshape.turn.up.left") {
              agent.target = id
              dismiss()
            }
            Button("Copy", systemImage: "doc.on.doc") {
              UIPasteboard.general.string =
                agent.thread.note(id).work?.output.nonEmptyResult ?? post.body
              dismiss()
            }
            if agent.thread.editable(id) {
              Button("Edit", systemImage: "pencil") {
                edit = post.body
                isEditing = true
              }
              Button("Undo Send", systemImage: "arrow.uturn.backward", role: .destructive) {
                agent.undo(id)
                dismiss()
              }
            } else if agent.thread.turn?.prompt == id || agent.thread.turn?.card == id {
              Button("Stop", systemImage: "stop.fill", role: .destructive) {
                agent.stop()
                dismiss()
              }
            }
          }.frame(minHeight: 38)
        }
      }
      Spacer(minLength: 0)
    }.padding(20).padding(.top, 12)
      .onDisappear { if agent.editing == id { agent.endEdit(nil) } }
  }
}
extension String {
  fileprivate var nonEmptyResult: String? { isEmpty ? nil : self }
}
