import CoreText
import SwiftUI

private let revision = "A"

private enum Appearance: String, CaseIterable {
  case system = "System", light = "Light", dark = "Dark"
  var scheme: ColorScheme? {
    switch self {
    case .system: nil
    case .light: .light
    case .dark: .dark
    }
  }
}

@main
struct TeamApp: App {
  @AppStorage("appearance") private var appearance: Appearance = .system
  @StateObject private var store = Workspace()
  @Environment(\.scenePhase) private var phase

  var body: some Scene {
    WindowGroup {
      GeometryReader { window in
        let insets = window.safeAreaInsets
        let size = CGSize(
          width: window.size.width + insets.leading + insets.trailing,
          height: window.size.height + insets.top + insets.bottom)
        #if DEBUG && targetEnvironment(simulator)
          let preview = ProcessInfo.processInfo.arguments.contains("--portrait-preview")
          let layout: Screen.Layout = preview ? .drawer : Screen.Layout(viewport: size)
        #else
          let layout = Screen.Layout(viewport: size)
        #endif
        let rail = layout != .drawer && max(insets.leading, insets.trailing) >= Geometry.target
        let center = window.frame(in: .global).midX + (insets.trailing - insets.leading) / 2
        Group {
          if store.screen.signedIn, let person = store.inbox.profile, person.confirmed == false {
            ConfirmProfile(person:person).id(person.id)
          } else if store.screen.signedIn && store.inbox.me.isEmpty {
            Paper().overlay {
              VStack(spacing:16) {
                if store.syncing { ProgressView("Opening Mirascope…") }
                else {
                  Text("Waiting for a connection").font(.headline)
                  Button("Try again") { store.foreground(true) }
                  Button("Sign out") { store.dispatch(Action("signOut")) }
                }
              }
            }
          } else if store.screen.signedIn {
            Notebook()
              .environment(\.hasActionRail, rail)
          } else {
            Meadow().overlay { SignInButton() }
              .overlay(alignment: layout == .stack ? .topLeading : .top) {
                BrandHeader(leading: layout == .stack)
                  .padding(.top, layout == .drawer ? 0 : insets.top)
              }
              .ignoresSafeArea(.container)
          }
        }
        .environmentObject(store)
        .coordinateSpace(name: "notebook")
        .onChange(of: layout, initial: true) { _, value in
          store.dispatch(Action("layout", value.rawValue))
        }
        .environment(
          \.screenCenter,
          layout == .columns ? center : nil
        )
        .environment(
          \.headerInset, layout == .drawer ? Geometry.portraitHeader : insets.top > 0 ? 0 : 16
        )
        .ignoresSafeArea(.container, edges: layout == .drawer ? .top : [])
        #if DEBUG && targetEnvironment(simulator)
          .frame(width: preview ? 669 : nil, height: preview ? 951 : nil)
          .scaleEffect(preview ? min(window.size.width / 669, window.size.height / 951) : 1)
          .frame(
            width: preview ? window.size.width : nil, height: preview ? window.size.height : nil)
        #endif
      }
      .alert(
        "Mirascope",
        isPresented: Binding(get: { store.warning != nil }, set: { if !$0 { store.warning = nil } })
      ) {
        Button("OK") { store.warning = nil }
      } message: {
        Text(store.warning ?? "")
      }
      .preferredColorScheme(appearance.scheme)
      .tint(Color.mirple)
      .task {
        #if DEBUG
          if ProcessInfo.processInfo.arguments.contains("--layout-fixture") {
            if !ProcessInfo.processInfo.arguments.contains("--signed-out") {
              store.loadLayoutFixture()
              #if targetEnvironment(simulator)
              if ProcessInfo.processInfo.arguments.contains("--profile-fixture") {
                store.inbox.people = [Person(id:store.inbox.me,name:"Will",confirmed:false)]
              }
              #endif
              if ProcessInfo.processInfo.arguments.contains("--check-agent") {
                let test = store.agent
                test.owner = "pi-local-check"
                store.dispatch(Action("tab","agent"))
                guard test.submit("/workspace") else { return }
                while test.busy { try? await Task.sleep(for:.milliseconds(100)) }
                let session = test.thread.session
                test.restore(owner:"pi-local-check")
                let result = test.thread.messages.last.flatMap { test.thread.note($0.id).work }
                let valid = result?.phase == .complete && result?.output.contains("Agent.swift") == true
                  && result?.output.contains("clean") == true && session == test.thread.session
                let status = valid ? "Pi, Git, bundled source and relaunch passed" : "Check failed"
                try? Data(status.utf8).write(to:URL.applicationSupportDirectory.appendingPathComponent("pi-check.txt"),options:.atomic)
              }
            }
            if ProcessInfo.processInfo.arguments.contains("--check-screens") {
              UIApplication.shared.isIdleTimerDisabled = true
              defer { UIApplication.shared.isIdleTimerDisabled = false }
              await store.checkScreens()
            }
            return
          }
        #endif
        #if DEBUG && targetEnvironment(simulator)
          if ProcessInfo.processInfo.arguments.contains("--editor-fixture") {
            store.loadLayoutFixture()
          } else {
            store.start(revision)
          }
        #else
          store.start(revision)
        #endif
        #if DEBUG
          let args = ProcessInfo.processInfo.arguments
          if args.contains("--keep-awake") { UIApplication.shared.isIdleTimerDisabled = true }
          #if targetEnvironment(simulator)
            if args.contains("--test-local-file") {
              let url = URL.temporaryDirectory.appendingPathComponent("Meadow.txt")
              do {
                try Data("Pastel pond".utf8).write(to: url)
                defer { try? FileManager.default.removeItem(at: url) }
                let owner = store.inbox.me
                let files = try await LocalFile.pick([url], owner: owner)
                guard owner == store.inbox.me, let file = files.first,
                  try file.modelPart(owner: owner)["text"]?.hasSuffix("Pastel pond") == true
                else { return }
                store.agent.draft.files = files
                store.dispatch(Action("tab", "agent"))
              } catch { store.warning = error.localizedDescription }
            }
          #endif
          if args.contains("--test-roundtrip") { await store.checkRoundtrip() }
          if args.contains("--check-screens") { await store.checkScreens() }
          if args.contains("--keep-awake") {
            defer { UIApplication.shared.isIdleTimerDisabled = false }
            try? await Task.sleep(for: .seconds(3600))
          }
        #endif
      }
      .onChange(of: phase) { _, state in
        #if DEBUG
          if ProcessInfo.processInfo.arguments.contains("--layout-fixture") { return }
        #endif
        if state != .inactive { store.foreground(state == .active) }
      }
    }
  }
}
extension Color {
  init(hex: String) {
    let n = Int(hex, radix: 16) ?? 0
    self.init(
      red: Double(n >> 16) / 255, green: Double((n >> 8) & 255) / 255, blue: Double(n & 255) / 255)
  }
  private static func adaptive(_ day: String, _ night: String) -> Color {
    let light = UIColor(Color(hex: day))
    let dark = UIColor(Color(hex: night))
    return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark : light })
  }
  static let ink = adaptive(Geometry.graphite, Geometry.nightGraphite)
  static let paper = adaptive(Geometry.paper, Geometry.nightPaper)
  static let mirple = adaptive(Geometry.violet, Geometry.nightViolet)
  static let lavenderPaper = adaptive(Geometry.lavender, Geometry.nightLavender)
  static let mintPaper = adaptive(Geometry.mint, Geometry.nightMint)
  static let surface = adaptive(Geometry.surface, Geometry.nightSurface)
  static let sentBubble = adaptive(Geometry.sent, Geometry.nightSent)
  static let sky = adaptive(Geometry.sky, Geometry.nightSky)
}
extension Font {
  static let writingName: String = {
    guard let bytes = NSDataAsset(name: "Writing")?.data,
      let provider = CGDataProvider(data: bytes as CFData), let font = CGFont(provider),
      let name = font.postScriptName
    else { return "ChalkboardSE-Regular" }
    CTFontManagerRegisterGraphicsFont(font, nil)
    return name as String
  }()
  static func pencil(_ size: CGFloat) -> Font {
    .custom(writingName, size: size, relativeTo: .body)
  }
}
extension View {
  @ViewBuilder func glass<S: Shape>(_ shape: S) -> some View {
    if #available(iOS 26, *) {
      self.glassEffect(.regular, in: shape)
    } else {
      self.background(.regularMaterial, in: shape).shadow(
        color: .black.opacity(0.08), radius: 7, y: 3)
    }
  }
  func screenCentered() -> some View { modifier(ScreenCentered()) }

  @ViewBuilder func softScrollEdges() -> some View {
    if #available(iOS 26, *) {
      self.scrollEdgeEffectStyle(.soft, for: .vertical)
    } else {
      self.mask {
        VStack(spacing: 0) {
          LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(
            height: 12)
          Color.black
          LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(
            height: 12)
        }
      }
    }
  }

  @ViewBuilder func floatingBars<Top: View, Bottom: View>(
    @ViewBuilder top: () -> Top, @ViewBuilder bottom: () -> Bottom
  ) -> some View {
    if #available(iOS 26, *) {
      self.safeAreaInset(edge: .top, spacing: 0) {
        top().background { BarFade(edge: .top) }
      }.safeAreaBar(edge: .bottom, spacing: 0) {
        bottom().background { BarFade(edge: .bottom) }
      }
      .softScrollEdges()
    } else {
      self.softScrollEdges()
        .safeAreaInset(edge: .top, spacing: 0, content: top)
        .safeAreaInset(edge: .bottom, spacing: 0, content: bottom)
    }
  }
  @ViewBuilder func bottomTabs() -> some View {
    if #available(iOS 18, *) { self.tabViewStyle(.tabBarOnly) } else { self }
  }
}

// Keep foreground controls legible as bright bubbles pass behind the system blur.
private struct BarFade: View {
  let edge: VerticalEdge
  var body: some View {
    LinearGradient(
      stops: [
        .init(color: Color.paper.opacity(0.96), location: 0),
        .init(color: Color.paper.opacity(0.92), location: edge == .top ? 0.69 : 0.5),
        .init(color: .clear, location: 1),
      ], startPoint: edge == .top ? .top : .bottom, endPoint: edge == .top ? .bottom : .top
    )
    .background(alignment: edge == .top ? .top : .bottom) {
      // Continue into the safe area under the home indicator and bottom tabs.
      Color.paper.opacity(0.96).frame(height: 144).offset(y: edge == .top ? -144 : 144)
    }
    .padding(edge == .top ? .bottom : .top, -14)
    .allowsHitTesting(false)
  }
}

private struct ScreenCentered: ViewModifier {
  @Environment(\.screenCenter) private var center
  func body(content: Content) -> some View {
    let target = center
    content.visualEffect { view, area in
      view.offset(x: target.map { $0 - area.frame(in: .global).midX } ?? 0)
    }
  }
}

private struct ActionRail: EnvironmentKey { static let defaultValue = false }
private struct DisplayCenter: EnvironmentKey { static let defaultValue: CGFloat? = nil }
private struct HeaderInset: EnvironmentKey { static let defaultValue: CGFloat = 16 }
extension EnvironmentValues {
  var hasActionRail: Bool {
    get { self[ActionRail.self] }
    set { self[ActionRail.self] = newValue }
  }
  var screenCenter: CGFloat? {
    get { self[DisplayCenter.self] }
    set { self[DisplayCenter.self] = newValue }
  }
  var headerInset: CGFloat {
    get { self[HeaderInset.self] }
    set { self[HeaderInset.self] = newValue }
  }
}

struct PageHeader<Title: View, Trailing: View>: View {
  @EnvironmentObject private var store: Workspace
  @Environment(\.hasActionRail) private var rail
  @Environment(\.headerInset) private var inset
  @ViewBuilder var title: () -> Title
  @ViewBuilder var trailing: () -> Trailing
  var body: some View {
    HStack(spacing: Geometry.stack) {
      if store.screen.layout == .drawer {
        Color.clear.frame(width: Geometry.target)
        if store.screen.tab == .chat { Spacer() }
        trailing()
        if store.screen.tab != .chat { Spacer() }
      } else {
        titleLabel
        Spacer(minLength: Geometry.stack)
        trailing()
        if !rail { Color.clear.frame(width: Geometry.target) }
      }
    }
    .frame(height: Geometry.target)
    .overlay {
      if store.screen.layout == .drawer { titleLabel }
    }
    .padding(.horizontal, Geometry.gutter).padding(.top, inset)
  }
  private var titleLabel: some View {
    title().lineLimit(1).minimumScaleFactor(0.75).accessibilityAddTraits(.isHeader)
  }
}

struct Avatar: View {
  var person: Person?
  var size: CGFloat = 44
  var body: some View {
    ZStack {
      Circle().fill(Color.lavenderPaper)
      if let person {
        // Pencil's ascenders and descenders are asymmetric. Center the ink itself.
        Canvas { context, box in
          let font = CTFontCreateWithName(Font.writingName as CFString, size * 0.66, nil)
          let initial = NSAttributedString(
            string: String(person.name.prefix(1)),
            attributes: [
              .font: font, .foregroundColor: UIColor(Color.mirple),
            ])
          let line = CTLineCreateWithAttributedString(initial)
          let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
          context.withCGContext { cg in
            cg.translateBy(x: box.width / 2, y: box.height / 2)
            cg.scaleBy(x: 1, y: -1)
            cg.textPosition = CGPoint(x: -ink.midX, y: -ink.midY)
            CTLineDraw(line, cg)
          }
        }
        if let photo = person.picture, let url = URL(string: photo) {
          AsyncImage(url: url) { image in
            image.resizable().scaledToFill()
          } placeholder: {
            Color.clear
          }
        }
      } else {
        Image(systemName: "person.fill").font(.system(size: size * 0.45)).foregroundStyle(
          Color.mirple)
      }
    }.frame(width: size, height: size).clipShape(Circle()).accessibilityHidden(true)
  }
}
// Use the system's vertical toolbar when the SDK exposes it. A regular
// horizontal navigation bar would introduce an extra row above the headers.
private struct AccountToolbar: ViewModifier {
  let tab: AppTab
  let thread: Bool
  @Environment(\.hasActionRail) private var rail
  func body(content: Content) -> some View {
    if rail {
      content.navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
          #if canImport(SwiftUI, _version: 8.2)
            if #available(iOS 27.1, *) {
              ToolbarItem(placement: .topBarTrailing) { ProfileButton(tab: tab, thread: thread) }
                .axisBehavior(.verticalPreferred)
            } else {
              ToolbarItem(placement: .topBarTrailing) { ProfileButton(tab: tab, thread: thread) }
            }
          #else
            ToolbarItem(placement: .topBarTrailing) { ProfileButton(tab: tab, thread: thread) }
          #endif
        }
    } else {
      content
    }
  }
}

extension View {
  func accountToolbar(_ tab: AppTab, thread: Bool = false) -> some View {
    modifier(AccountToolbar(tab: tab, thread: thread))
  }
}

struct AccountSurface<Content: View>: View {
  let tab: AppTab
  @Environment(\.hasActionRail) private var rail
  @ViewBuilder var content: () -> Content
  var body: some View {
    if rail {
      NavigationStack { content().ignoresSafeArea(.container, edges: .top).accountToolbar(tab) }
    } else {
      content()
    }
  }
}

struct ProfileButton: View {
  var tab: AppTab? = nil
  var thread = false
  @State private var openingProfile = false
  // A navigation stack keeps earlier destinations alive. Only the visible
  // toolbar may present the shared account menu.
  private var ownsMenu: Bool {
    guard let tab else { return true }
    guard tab == store.screen.tab else { return false }
    return tab != .chat || store.screen.layout != .stack || thread == (store.screen.room != nil)
  }
  @EnvironmentObject var store: Workspace
  var body: some View {
    Button {
      store.dispatch(Action("menu"))
    } label: {
      Avatar(person: store.inbox.profile, size: 38)
        .frame(width: Geometry.target, height: Geometry.target)
    }.accessibilityLabel("Account menu")
      .popover(
        isPresented: Binding(
          get: { ownsMenu && !openingProfile && store.screen.overlay == .menu },
          set: { visible in
            guard !visible && ownsMenu && !openingProfile else { return }
            Task { @MainActor in
              if store.screen.overlay == .menu { store.dispatch(Action("dismiss")) }
            }
          }
        )
      ) {
        VStack(spacing: 0) {
          Button {
            openingProfile = true
          } label: {
            HStack(spacing: 14) {
              Avatar(person: store.inbox.profile, size: 58)
              VStack(alignment: .leading, spacing: 3) {
                Text(store.inbox.profile?.name ?? "My account").font(.headline)
                Text("Profile").font(.subheadline).foregroundStyle(.secondary)
              }
              Spacer()
              Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
            }.padding(16).contentShape(Rectangle())
          }
          Divider().padding(.horizontal, 14)
          AccountAction {
            Label(
              store.screen.signedIn ? "Sign out" : "Sign in",
              systemImage: store.screen.signedIn
                ? "rectangle.portrait.and.arrow.right" : "person.crop.circle"
            )
            .frame(maxWidth: .infinity, alignment: .leading).padding(17).contentShape(Rectangle())
          }
        }.buttonStyle(.plain).foregroundStyle(Color.ink)
          .frame(width: Geometry.menu)
          .presentationCompactAdaptation(.popover)
          .onDisappear {
            // The sheet and the rail popover share a presentation controller.
            guard openingProfile else { return }
            openingProfile = false
            store.dispatch(Action("profile"))
          }
      }
  }
}
struct Paper: View {
  @Environment(\.colorScheme) private var scheme
  var body: some View {
    Color.paper.overlay {
      // The website's light SVG grain, rasterized once for native tiling.
      Image("PaperGrain").resizable(resizingMode: .tile)
        .opacity(scheme == .dark ? 0.055 : 0.3)
        .blendMode(scheme == .dark ? .softLight : .multiply)
    }.ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
  }
}
// TabView can reintroduce the status strip within its child controllers. Reclaim
// only the remaining gap, so the measured top inset can never be applied twice.
private struct TabSurface<Content: View>: View {
  @EnvironmentObject var store: Workspace
  @ViewBuilder var content: () -> Content
  var body: some View {
    let portrait = store.screen.layout == .drawer
    GeometryReader { area in
      // A scaled preview is letterboxed inside the cover. Its outer margin
      // belongs to the preview, not to the status area of the simulated tab.
      #if DEBUG && targetEnvironment(simulator)
        let reclaim = portrait && !ProcessInfo.processInfo.arguments.contains("--portrait-preview")
      #else
        let reclaim = portrait
      #endif
      let gap = reclaim ? max(0, area.frame(in: .named("notebook")).minY) : 0
      content().frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.top, -gap)
    }.ignoresSafeArea(.container, edges: portrait ? .top : [])
  }
}

private struct Notebook: View {
  @Environment(\.hasActionRail) private var rail
  @Environment(\.headerInset) private var inset
  @EnvironmentObject var store: Workspace
  #if DEBUG && DUO_TEAM
    @State private var probeBuild = false
  #endif
  var body: some View {
    let portrait = store.screen.layout == .drawer
    ZStack(alignment: portrait ? .topLeading : .topTrailing) {
      TabView(
        selection: Binding(
          get: { store.screen.tab }, set: { store.dispatch(Action("tab", $0.rawValue)) })
      ) {
        TabSurface { AccountSurface(tab: .home) { Home() } }.tabItem {
          Label("Home", systemImage: "house")
        }.tag(AppTab.home)
        TabSurface { Chats() }.tabItem {
          Label("Chat", systemImage: "bubble.left")
        }.tag(
          AppTab.chat)
        TabSurface { AccountSurface(tab: .agent) { AgentView(agent: store.agent) } }.tabItem {
          Label("Mira", image: "Bot")
        }.tag(
          AppTab.agent)
      }.bottomTabs().background { Paper() }
      if !rail {
        ProfileButton().glass(Circle())
          .padding(.horizontal, Geometry.gutter).padding(.top, inset)
      }
    }.foregroundStyle(Color.ink)
      #if DEBUG && DUO_TEAM
        .onAppear { probeBuild = ProcessInfo.processInfo.arguments.contains("--build-local") }
        .sheet(isPresented: $probeBuild) { InstallerView() }
      #endif
      .sheet(
        isPresented: Binding(
          get: { [.profile, .compose].contains(store.screen.overlay) },
          set: { if !$0 { store.dispatch(Action("dismiss")) } })
      ) {
        Group {
          if store.screen.overlay == .compose {
            ComposeRoom()
          } else {
            ProfileSheet().presentationDetents([.medium, .large])
          }
        }
        .environment(\.screenCenter, nil)
        .frame(maxWidth: .infinity)
        .ignoresSafeArea(.container, edges: .horizontal)
      }

  }
}
private struct AccountAction<Label: View>: View {
  @EnvironmentObject var store: Workspace
  @State private var confirm = false
  @ViewBuilder var label: () -> Label
  var body: some View {
    Button {
      if store.inbox.me.hasPrefix("dev-") {
        confirm = true
      } else {
        store.dispatch(Action("signOut"))
      }
    } label: {
      label()
    }
    .foregroundStyle(store.screen.signedIn ? Color.red : Color.mirple)
    .alert("Sign out of this development account?", isPresented: $confirm) {
      Button("Cancel", role: .cancel) {}
      Button("Sign out", role: .destructive) { store.dispatch(Action("signOut")) }
    } message: {
      Text(
        "You’ll need a new development session to return. Google sign-in opens a separate account.")
    }
  }
}
private struct Meadow: View {
  @Environment(\.colorScheme) private var scheme
  @Environment(\.colorSchemeContrast) private var contrast
  var body: some View {
    GeometryReader { geo in
      let frame = Screen.meadow(in: geo.size)
      let night = scheme == .dark
      // Mirror the artwork only. The right-hand crop remains fixed as the hinge opens.
      Image("MeadowWide").resizable().aspectRatio(contentMode: .fill)
        .scaleEffect(x: -1, y: 1)
        .frame(width: frame.width, height: frame.height)
        .colorMultiply(night ? Color(hex: "828CC5") : .white)
        .overlay {
          // Keep the whole title area quiet even on the cloudier side of the panorama.
          LinearGradient(stops: [
            .init(color: Color.sky.opacity(night ? 0.98 : 0.78), location: 0),
            .init(color: Color.sky.opacity(contrast == .increased ? 0.95 : (night ? 0.82 : 0.48)), location: 0.24),
            .init(color: Color.sky.opacity(night ? 0.35 : 0), location: 0.49),
            .init(color: Color.sky.opacity(night ? 0.18 : 0), location: 0.71),
            .init(color: Color.sky.opacity(night ? 0.48 : 0), location: 1),
          ], startPoint: .top, endPoint: .bottom)
          if night { NightSky() }
        }
        .frame(width: geo.size.width, height: geo.size.height, alignment: .topTrailing).clipped()
    }.ignoresSafeArea().accessibilityHidden(true).allowsHitTesting(false)
  }
}

// The moon and stars share the artwork's coordinates, including across a fold.
private struct NightSky: View {
  var body: some View {
    Canvas { context, size in
      let unit = size.height / Geometry.coverHeight
      let glow = Color(hex: "FFE9B9")
      for index: Int in 0..<85 {
        let column: Int = (index * 271 + 19) % 997
        let row: Int = (index * (index * 23 + 37) + 5) % 277
        let x = CGFloat(column) / 997 * size.width
        let y = CGFloat(row) * unit
        let r = CGFloat(1 + (index % 3)) * 0.43 * unit
        let dot = CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)
        context.fill(Path(ellipseIn: dot), with: .color(glow.opacity(0.6 - y / size.height)))
      }
      let moon = CGPoint(x: size.width - 154 * unit, y: 54 * unit)
      let radius = 20 * unit
      let halo = CGRect(x: moon.x - 65 * unit, y: moon.y - 65 * unit, width: 130 * unit, height: 130 * unit)
      context.fill(Path(ellipseIn: halo), with: .radialGradient(
        Gradient(colors: [glow.opacity(0.22), .clear]), center: moon, startRadius: 0, endRadius: 65 * unit))
      var crescent = Path()
      crescent.addArc(center: moon, radius: radius, startAngle: .degrees(8), endAngle: .degrees(258), clockwise: false)
      crescent.addQuadCurve(to: CGPoint(x: moon.x + radius * 0.99, y: moon.y + radius * 0.14),
        control: CGPoint(x: moon.x - radius * 0.54, y: moon.y + radius * 0.68))
      crescent.closeSubpath()
      context.fill(crescent, with: .color(glow))
    }
  }
}
private struct BrandHeader: View {
  @Environment(\.headerInset) private var inset
  let leading: Bool
  var body: some View {
    Image("MirascopeWordmark").renderingMode(.template).resizable().scaledToFit()
      .foregroundStyle(Color.mirple).frame(maxWidth: Geometry.wordmark)
      .frame(height: Geometry.target).accessibilityLabel("Mirascope")
      .screenCentered().padding(.leading, leading ? Geometry.gutter : 0).padding(.top, inset)
  }
}
private struct Home: View {
  @EnvironmentObject private var store: Workspace
  @Environment(\.hasActionRail) private var rail
  @Environment(\.headerInset) private var inset
  var body: some View {
    let cover = rail && store.screen.layout == .stack
    ZStack(alignment: cover ? .topLeading : .top) {
      Meadow()
      BrandHeader(leading: cover)
      TimelineView(.everyMinute) { clock in
        Text(Screen.greeting(at: clock.date, name: store.inbox.profile?.name))
          .font(.pencil(cover ? 36 : 43)).foregroundStyle(Color.ink)
          .multilineTextAlignment(cover ? .leading : .center)
          .lineLimit(2).minimumScaleFactor(0.75)
          .accessibilityIdentifier("homeGreeting")
          .accessibilityAddTraits(.isHeader)
          .screenCentered()
      }
      .padding(.horizontal, Geometry.gutter)
      .padding(.top, inset + (cover ? 95 : 108))
    }
  }
}
struct SignInButton: View {
  @EnvironmentObject var store: Workspace
  var body: some View {
    Button {
      Task { await store.signIn() }
    } label: {
      HStack(spacing: 10) {
        if store.authBusy { ProgressView() } else { Image(systemName: "person.crop.circle") }
        Text("Sign in with Google").font(.body.weight(.semibold))
      }.foregroundStyle(Color.ink).padding(.vertical, 14).padding(.horizontal, 22)
        .background(Color.paper.opacity(0.86), in: Capsule()).glass(Capsule())
    }.disabled(store.authBusy).buttonStyle(.plain)
  }
}
private struct ConfirmProfile: View {
  @EnvironmentObject private var store: Workspace
  let person: Person
  @State private var name: String
  @State private var usePhoto: Bool
  init(person: Person) {
    self.person = person
    _name = State(initialValue:person.name)
    _usePhoto = State(initialValue:person.picture != nil)
  }
  var body: some View {
    let trimmed = name.trimmingCharacters(in:.whitespacesAndNewlines)
    let preview = Person(id:person.id,name:trimmed.isEmpty ? person.name:trimmed,
                         picture:usePhoto ? person.picture:nil)
    ViewThatFits(in:.vertical) {
      form(preview,trimmed)
      ScrollView { form(preview,trimmed) }.scrollDismissesKeyboard(.interactively)
    }.frame(maxWidth:.infinity,maxHeight:.infinity).background { Paper() }
  }
  private func form(_ preview:Person,_ trimmed:String) -> some View {
    VStack(spacing:20) {
      Image("MirascopeWordmark").renderingMode(.template).resizable().scaledToFit()
        .frame(width:Geometry.wordmark).foregroundStyle(Color.mirple).accessibilityLabel("Mirascope")
      Text("Confirm your profile").font(.pencil(33)).multilineTextAlignment(.center)
      Avatar(person:preview,size:94)
      if person.picture != nil {
        Picker("Avatar",selection:$usePhoto) {
          Text("Google photo").tag(true)
          Text("Initials").tag(false)
        }.pickerStyle(.segmented)
      }
      VStack(alignment:.leading,spacing:8) {
        Text("Display name").font(.subheadline.weight(.medium))
        TextField("Your name",text:$name).textContentType(.name).textInputAutocapitalization(.words)
          .padding(14).background(Color.surface,in:RoundedRectangle(cornerRadius:16))
        Text("Your team will see this name and avatar.").font(.footnote).foregroundStyle(.secondary)
      }
      Button {
        Task { await store.confirmProfile(name:trimmed,usePhoto:usePhoto) }
      } label: {
        HStack {
          if store.authBusy { ProgressView().tint(.white) }
          Text("Continue").fontWeight(.semibold)
        }.frame(maxWidth:.infinity,minHeight:36)
      }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(Color.sentBubble)
        .foregroundStyle(.white).disabled(store.authBusy || trimmed.isEmpty || trimmed.utf16.count>80)
      Button("Sign out",role:.destructive) { store.dispatch(Action("signOut")) }.disabled(store.authBusy)
    }.frame(maxWidth:360).padding(24).foregroundStyle(Color.ink)
  }
}
private struct ProfileSheet: View {
  @EnvironmentObject var store: Workspace
  @AppStorage("appearance") private var appearance: Appearance = .system
  #if DUO_TEAM
    @State private var developerTools = false
  #endif
  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Text("Profile").font(.headline).accessibilityAddTraits(.isHeader)
        Spacer()
        Button("Done") { store.dispatch(Action("dismiss")) }
          .padding(.horizontal, 15).frame(minHeight: Geometry.target).glass(Capsule())
      }.padding(.horizontal, Geometry.gutter).padding(.top, 14)
      ScrollView {
        VStack(spacing: 14) {
          Avatar(person: store.inbox.profile, size: 86)
          Text(store.inbox.profile?.name ?? "Mirascope").font(.pencil(32))
          if store.screen.signedIn {
            Text(store.inbox.me.hasPrefix("dev-") ? "Development account" : "Mirascope team")
              .foregroundStyle(.secondary)
            Picker("Appearance", selection: $appearance) {
              ForEach(Appearance.allCases, id: \.self) { mode in
                Text(mode.rawValue).tag(mode)
              }
            }.pickerStyle(.segmented).frame(maxWidth: 330).padding(.vertical, 4)
            #if DUO_TEAM
              Button("Develop MiraStore", systemImage: "hammer") { developerTools = true }
                .sheet(isPresented: $developerTools) { InstallerView() }
            #endif
            AccountAction { Text("Sign out") }
          } else {
            SignInButton()
          }
          if let task = store.checkpoint {
            DisclosureGroup("Update history") {
              Text(task.result ?? "Saved in build " + task.origin).font(.footnote)
            }.padding().background(Color.surface, in: RoundedRectangle(cornerRadius: 18))
          }
        }.padding().frame(maxWidth: .infinity)
      }.softScrollEdges().frame(maxWidth: .infinity)
        .ignoresSafeArea(.container, edges: .horizontal)
    }.background { Paper() }
  }
}
#if DEBUG
  extension Workspace {
    func checkRoundtrip() async {
      // These two reserved development identities never address a human account.
      let path = URL.applicationSupportDirectory.appendingPathComponent("roundtrip.txt")
      func record(_ word: String) {
        try? Data(word.utf8).write(to: path, options: [.atomic, .completeFileProtection])
      }
      record("starting")
      for _ in 0..<80 {
        if online && !inbox.me.isEmpty { break }
        try? await Task.sleep(for: .milliseconds(150))
      }
      let peers = Set(["dev-duo", "dev-simulator"])
      guard online, peers.contains(inbox.me),
        inbox.people.contains(where: { $0.id != inbox.me && peers.contains($0.id) })
      else {
        record("unavailable")
        return
      }
      let me = inbox.me
      let isPhone = me == "dev-duo"
      dispatch(Action("tab", "chat"))
      dispatch(Action("compose"))
      await create(Array(peers.subtracting([me])), title: "")
      func dm() -> Room? { inbox.chats.first { Set($0.members) == peers } }
      for _ in 0..<30 {
        if dm() != nil { break }
        try? await Task.sleep(for: .milliseconds(150))
      }
      guard let room = dm() else {
        record("no-dm")
        return
      }
      let greeting = "Hello from the Duo."
      let answer = "Received on the simulator."
      func has(_ who: String, _ text: String) -> Bool {
        inbox.messages.contains { $0.chat == room.id && $0.sender == who && $0.body == text }
      }
      if isPhone && !has(me, greeting) { send(greeting, room: room.id) }
      record("listening")
      for _ in 0..<150 {
        if !isPhone && has("dev-duo", greeting) && !has(me, answer) && inbox.pending.isEmpty {
          send(answer, room: room.id)
        }
        if has("dev-duo", greeting) && has("dev-simulator", answer) && inbox.pending.isEmpty {
          break
        }
        try? await Task.sleep(for: .milliseconds(400))
      }
      guard has("dev-duo", greeting) && has("dev-simulator", answer) && inbox.pending.isEmpty else {
        record("timed-out")
        return
      }
      let tool = Mainline()
      tool.restore(owner: "test-local-only")
      let original = tool.thread.session
      tool.submit("/status")
      while tool.busy { try? await Task.sleep(for: .milliseconds(100)) }
      let reopened = Mainline()
      reopened.restore(owner: "test-local-only")
      guard reopened.thread.session == original, reopened.thread.messages.last?.sender == "agent",
        !reopened.thread.interrupted
      else {
        record("agent-failed")
        return
      }
      dispatch(Action("back"))
      dispatch(Action("tab", "home"))
      record("delivered-and-restored")
    }
    // Isolate long-thread measurements from the live workspace and Keychain.
    func loadLayoutFixture() {
      let me = "dev-duo"
      let peer = "dev-simulator"
      let names: [String] = [
        "Will", "June", "Olive", "Hayden", "Avery", "River", "Leah", "Nora",
        "Diego", "Maya", "Sage", "Piper", "Wren", "Cal", "Fern", "Eli", "Robin",
      ]
      var people = [Person]()
      for (i, name) in names.enumerated() {
        var identifier = String(i)
        if i == 0 { identifier = me }
        if i == 1 { identifier = peer }
        people.append(Person(id: identifier, name: name))
      }
      let lines = [
        "How’s the drawing coming along?", "The pond is on the left now.",
        "Can you still see the frog when you close the phone?", "Yes, it stays in the same spot.",
        "I love the pencil texture.", "I’ll bring the sketchbook tomorrow.",
      ]
      var sample = Inbox(me: me, people: people)
      let now = Int64(Date().timeIntervalSince1970 * 1000)
      for (i, person) in people.dropFirst().enumerated() {
        sample.chats.append(
          Room(id: person.id, title: "", members: [me, person.id], created: now - Int64(i)))
        let count: Int = i == 0 ? 48 : 1
        for j in 0..<count {
          let sender: String = j.isMultiple(of: 2) ? person.id : me
          let elapsed = Int64(i * 3600 + (48 - j) * 30)
          let text = lines[(j + i) % lines.count]
          let entry = Post(
            chat: person.id, sender: sender, body: text, sent: now - elapsed * 1000, seq: j + 1)
          sample.messages.append(entry)
        }
      }
      inbox = sample
      screen.send(Action("authenticated"))
      online = true
      agent.owner = "layout-fixture"
      #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--github-fixture") {
          agent.restore(owner:"github-layout-fixture")
        }
      #endif
      #if targetEnvironment(simulator)
        if agent.fixture { agent.connected = true }
      #endif
    }
    func checkScreens() async {
      try? FileManager.default.createDirectory(
        at: URL.applicationSupportDirectory, withIntermediateDirectories: true)
      try? await Task.sleep(for: .seconds(3))
      func snap(_ name: String) async {
        try? await Task.sleep(for: .milliseconds(780))
        guard
          let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first?.keyWindow
        else { return }
        let data = UIGraphicsImageRenderer(bounds: window.bounds).pngData { _ in
          window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try? data.write(
          to: URL.applicationSupportDirectory.appendingPathComponent("check-" + name + ".png"),
          options: [.atomic, .completeFileProtection])
      }
      let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first
      if let scene, let window = scene.keyWindow {
        let metrics =
          "window \(window.bounds) safe \(window.safeAreaInsets) status \(String(describing: scene.statusBarManager?.statusBarFrame)) layout \(screen.layout) online \(online)"
        try? Data(metrics.utf8).write(
          to: URL.applicationSupportDirectory.appendingPathComponent("check-window.txt"),
          options: .atomic)
      }
      await snap("home")
      guard screen.signedIn else { return }
      dispatch(Action("menu"))
      await snap("menu")
      dispatch(Action("profile"))
      await snap("profile")
      dispatch(Action("dismiss"))
      try? await Task.sleep(for: .milliseconds(800))
      dispatch(Action("tab", "chat"))
      await snap("chat")
      if let room = inbox.chats.first(where: {
        Set($0.members) == Set(["dev-duo", "dev-simulator"])
      }) {
        dispatch(Action("open", room.id))
        await snap("thread")
        dispatch(Action("menu"))
        await snap("thread-menu")
        dispatch(Action("dismiss"))
        if screen.layout == .drawer {
          dispatch(Action("showList"))
          await snap("sidebar")
          dispatch(Action("hideList"))
        }
      }
      dispatch(Action("tab", "agent"))
      await snap("agent")
      dispatch(Action("tab", "home"))
      try? Data("done".utf8).write(
        to: URL.applicationSupportDirectory.appendingPathComponent("check-done.txt"),
        options: .atomic)
    }
  }
#endif
