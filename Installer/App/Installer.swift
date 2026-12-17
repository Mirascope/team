import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

#if TEAM_EMBEDDED
  import NetworkExtension
#endif

#if !DUO_TEAM
  @main
  struct InstallerApp: App {
    var body: some Scene { WindowGroup { InstallerView() } }
  }

#endif

struct Update {
  let dir: URL
  let version: String
  let fingerprint: String
  static func read(_ input: URL) throws -> Update {
    let scoped = input.startAccessingSecurityScopedResource()
    defer { if scoped { input.stopAccessingSecurityScopedResource() } }
    #if DUO_WORKBENCH
      let maximum = 480
    #else
      let maximum = 20
    #endif
    guard input.pathExtension.lowercased() == "ipa",
      let bytes = try input.resourceValues(forKeys: [.fileSizeKey]).fileSize,
      bytes <= maximum * 1024 * 1024
    else {
      throw Problem("Choose an unsigned " + Vault.label + " IPA.")
    }
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(
      at: dir, withIntermediateDirectories: true,
      attributes: [.protectionKey: FileProtectionType.complete])
    do {
      let dest = dir.appendingPathComponent("input.ipa")
      try FileManager.default.copyItem(at: input, to: dest)
      #if DUO_WORKBENCH
        let version = try response(
          team_prepare_private(dir.path, Vault.target, Bundle.main.bundlePath))
      #else
        let version = try response(team_prepare(dir.path, Vault.target))
      #endif
      let hash = SHA256.hash(data: try Data(contentsOf: dest, options: .mappedIfSafe)).map {
        String(format: "%02x", $0)
      }
      .joined()
      return Update(dir: dir, version: version, fingerprint: hash)
    } catch {
      try? FileManager.default.removeItem(at: dir)
      throw error
    }
  }
}

struct InstallerView: View {
  @ObservedObject private var route = Connection.shared
  @Environment(\.scenePhase) private var phase
  @State private var imported = false
  @State private var selected: Update?
  @State private var signed = false
  @State private var provisioned = false
  @State private var confirm = false
  @State private var busy = false
  #if DUO_WORKBENCH
    @State private var revision = "15"
    private struct SourceFile: Identifiable { let id: String }
    @State private var editing: SourceFile?
    private let kit = try? CompanionKit.read()
  #else
    @State private var revision = "N"
  #endif
  @State private var project = LocalProject.mirascope
  @State private var archive: URL?
  @State private var compiling = false
  @State private var compilationID = UUID()
  #if TEAM_EMBEDDED
    @StateObject private var tunnel = EmbeddedTunnel()
    @State private var direct = false
    private var transportReady: Bool { direct || tunnel.active }
  #else
    @State private var direct = true
    private var transportReady: Bool { direct || route.running }
  #endif
  @State private var checkResult = ""
  @State private var attemptedProbe = false
  @State private var attemptedBuild = false
  @State private var config = FileManager.default.fileExists(atPath: Vault.config.path)
  @State private var ready = Vault.load("loopback") != nil
  @State private var status = ""
  @State private var receipt = ""
  var body: some View {
    NavigationStack {
      List {
        Section {
          #if !DUO_TEAM
            Picker("Project", selection: $project) {
              ForEach(LocalProject.allCases, id: \.self) { item in
                Text(item.rawValue).tag(item)
              }
            }
            .disabled(busy)
            .onChange(of: project) { _, choice in
              #if DUO_WORKBENCH
                revision = choice == .sceneCards ? "C" : "15"
              #endif
              clearSelection()
            }
          #endif
          #if DUO_WORKBENCH
            if project == .mirascope {
              Text("Update " + Vault.label).font(.headline)
              Text("iOS " + MobileBundledSDK.version + " SDK").font(.caption).foregroundStyle(.secondary)
              TextField("Build number", text: $revision).keyboardType(.numberPad)
                .disabled(busy).onChange(of: revision) { _, _ in clearSelection() }
              if let kit {
                Menu("Edit Swift source") {
                  ForEach(kit.files, id: \.self) { file in
                    Button(file + ".swift") { editing = SourceFile(id: file) }
                  }
                }.disabled(busy)
                  .sheet(item: $editing) { selected in
                    SourceEditor(kit: kit, file: selected.id, changed: clearSelection)
                  }
              }
            } else {
              sceneRevision
            }
          #else
            sceneRevision
          #endif
          if project == .sceneCards {
            Text(
              "A SwiftUI notebook for settings, characters and dialogue. This sample builds an unsigned app. It needs its own signing profile to install."
            )
            .font(.footnote).foregroundStyle(.secondary)
          }
          Button {
            build()
          } label: {
            Label("Build on this iPhone", systemImage: "hammer")
          }
          .disabled(busy || route.pairing)
          if compiling { ProgressView() }
          if let archive { ShareLink("Export unsigned IPA", item: archive) }
          if let selected {
            Label(
              "Build " + selected.version + " ready for review below",
              systemImage: "checkmark.circle"
            )
            .font(.footnote).foregroundStyle(.secondary)
          }
          if !status.isEmpty && (compiling || project == .sceneCards || selected == nil) {
            Text(status).font(.footnote).textSelection(.enabled)
          }
        } header: {
          #if DUO_TEAM
            Text("MiraStore development")
          #else
            Image("MiraStoreWordmark").resizable().scaledToFit().frame(width: 178)
              .frame(maxWidth: .infinity, alignment: .leading)
              .accessibilityLabel("MiraStore").padding(.bottom, 16)
              // Inset-grouped headers have a 20 pt text inset plus 3 pt of transparent logo margin.
              .padding(.leading, -23)
          #endif
        }
        if project == .mirascope {
          Section {
            #if TEAM_EMBEDDED
            Label(provisioned ? "Signing identity ready" : "Set up signing on this iPhone",
              systemImage: provisioned ? "lock.shield.fill" : "lock")
            EnrollmentControls(ready: $provisioned).disabled(busy)
            #else
            Label(
              provisioned ? "Signing identity ready" : "Waiting for encrypted identity",
              systemImage: provisioned ? "lock.shield.fill" : "lock")
            Button("Check identity", action: setup)
            #endif
            Text(Vault.target).font(.caption.monospaced()).foregroundStyle(.secondary)
          } header: {
            #if TEAM_EMBEDDED
              Text("Mirascope · Development")
            #else
              Text("Personal Team")
            #endif
          }
          Section("Device connection") {
            Picker("Connection", selection: $direct) {
              Text("Direct").tag(true)
              #if TEAM_EMBEDDED
                Text("Built-in").tag(false)
              #else
                Text("WireGuard").tag(false)
              #endif
            }
            .pickerStyle(.segmented)
            .disabled(busy || route.pairing)
            .onChange(of: direct) { _, enabled in
              checkResult = ""
              #if TEAM_EMBEDDED
                if enabled { tunnel.stop() }
              #else
                if enabled { team_stop() } else if ready { route.start() }
              #endif
            }
            if direct {
              Text(
                "Try this iPhone’s own Wi-Fi address without a VPN. Pair in Developer Mode, then check the installed build before signing."
              )
              .font(.footnote).foregroundStyle(.secondary)
            } else {
              #if TEAM_EMBEDDED
                TunnelControls(tunnel: tunnel).disabled(busy || route.pairing)
              #else
                if !ready {
                  Button("Create local WireGuard configuration") {
                    do {
                      try Vault.createTunnel()
                      config = true
                      ready = true
                      route.start()
                    } catch { status = error.localizedDescription }
                  }
                }
                if config {
                  Text(
                    "In WireGuard, import TeamLocal.conf from On My iPhone → MiraStore. Enable it for updates only. This tunnel routes 10.77.0.1/32 to this phone."
                  )
                  Button("I imported it · Remove setup file") {
                    do {
                      try FileManager.default.removeItem(at: Vault.config)
                      config = false
                    } catch { status = error.localizedDescription }
                  }
                }
                if ready {
                  Label(
                    route.running ? "Local listener ready" : "Listener stopped",
                    systemImage: "network")
                  if !route.running { Button("Start local listener") { route.start() } }
                }
              #endif
            }
            if route.pairing {
              HStack {
                Text("Pairing").bold()
                Spacer()
                Text(timerInterval: Date.distantPast...route.deadline, countsDown: true)
                  .monospacedDigit().multilineTextAlignment(.trailing)
              }
              Button("Cancel pairing", role: .cancel) { route.cancel() }
            } else {
              Button(route.paired ? "Pair again" : "Pair this iPhone") {
                checkResult = ""
                route.pair()
              }.disabled(route.pairing || busy)
            }
            if !route.pin.isEmpty {
              Text(route.pin).font(.largeTitle.monospacedDigit()).privacySensitive()
            }
            if !route.message.isEmpty {
              Text(route.message).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            Button("Check installed build") { connection(nil) }
              .disabled(!route.paired || busy || route.pairing || !transportReady)
            if !route.discovery.isEmpty {
              Text(route.discovery).font(.caption).foregroundStyle(.secondary)
            }
            if !checkResult.isEmpty { Text(checkResult).font(.footnote).textSelection(.enabled) }
          }
          Section(Vault.label + " update") {
            #if !DUO_WORKBENCH
              Button("Open saved build") { imported = true }.disabled(busy)
            #endif
            if let update = selected {
              Text("Build \(update.version)").bold()
              Text("SHA-256  " + update.fingerprint).font(.caption2.monospaced()).textSelection(
                .enabled)
              if !signed {
                Button("Sign on this iPhone") { confirm = true }.disabled(!provisioned || busy)
              } else {
                Label("Signed on this iPhone", systemImage: "checkmark.seal")
                ShareLink(
                  "Export signed IPA for verification",
                  item: update.dir.appendingPathComponent("signed.ipa"))
                Button("Install " + Vault.label + " build " + update.version) { connection(update) }
                  .disabled(
                    !route.paired || busy || route.pairing || !transportReady)
              }
            }
            if busy { ProgressView() }
            if !status.isEmpty && !compiling && selected != nil {
              Text(status).font(.footnote).textSelection(.enabled)
            }
            if !receipt.isEmpty { Text(receipt).font(.footnote).foregroundStyle(.secondary) }
          }
        }
      }
      .navigationBarTitleDisplayMode(.inline)
      .interactiveDismissDisabled(busy || route.pairing)
      .tint(Color(red: 0.39, green: 0.40, blue: 0.94))
      #if !DUO_WORKBENCH
        .fileImporter(isPresented: $imported, allowedContentTypes: [.item]) { selection in
          do {
            let update = try Update.read(selection.get())
            clearSelection()
            selected = update
            signed = false
            status = "Review the build before signing."
          } catch { status = error.localizedDescription }
        }
      #endif
      .confirmationDialog(
        "Sign your own " + Vault.label + " build? It will have access to existing " + Vault.label
          + " data and development tools.",
        isPresented: $confirm, titleVisibility: .visible
      ) {
        Button("Authenticate and sign") { sign() }
      }
      #if TEAM_EMBEDDED
        .task { await tunnel.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .NEVPNStatusDidChange)) { _ in
          tunnel.observe()
        }
      #endif
      .onAppear {
        setup()
        #if DEBUG
          if !attemptedBuild, ProcessInfo.processInfo.arguments.contains("--build-local") {
            attemptedBuild = true
            build()
          }
        #endif
        #if DEBUG && !TEAM_EMBEDDED
          if !attemptedProbe, ProcessInfo.processInfo.arguments.contains("--check-direct") {
            attemptedProbe = true
            direct = true
            connection(nil)
          }
        #endif
      }
      .onChange(of: route.connectionStep) { _, step in
        if busy && !step.isEmpty {
          checkResult = step
          if direct && attemptedProbe { saveProbe(step) }
        }
      }
      .onChange(of: phase) { _, next in
        if next == .active { setup() }
        if next == .background && !busy { team_stop() }
      }
    }
  }
  private var sceneRevision: some View {
    Picker("Revision", selection: $revision) {
      ForEach(Array("CDEFGHIJKLMNOPQRSTUVWXYZ").map(String.init), id: \.self) { letter in
        Text(letter).tag(letter)
      }
    }
    .disabled(busy)
    .onChange(of: revision) { _, _ in clearSelection() }
  }
  private func clearSelection() {
    if let selected { try? FileManager.default.removeItem(at: selected.dir) }
    selected = nil
    archive = nil
    signed = false
    status = ""
  }

  private func build() {
    guard !busy, !route.pairing else { return }
    let letter = revision
    let target = project
    let token = UUID()
    compilationID = token
    busy = true
    compiling = true
    clearSelection()
    status = "Preparing the compiler…"
    Task {
      let previous = UIApplication.shared.isIdleTimerDisabled
      UIApplication.shared.isIdleTimerDisabled = true
      defer {
        UIApplication.shared.isIdleTimerDisabled = previous
        compiling = false
        busy = false
      }
      do {
        let output = try await Task.detached(priority: .userInitiated) {
          try compileProject(letter, project: target) { line in
            Task { @MainActor in
              if compiling && compilationID == token { status = line }
            }
          }
        }.value
        if target == .mirascope {
          let candidate = try await Task.detached { try Update.read(output.file) }.value
          guard candidate.fingerprint == output.hash else {
            try? FileManager.default.removeItem(at: candidate.dir)
            throw Problem("The archive changed after compilation. Rebuild before signing.")
          }
          #if DEBUG && MIRA_SIGNING_REHEARSAL
            status = "Testing local signing with a disposable certificate…"
            try await Task.detached { try SigningRehearsal.run(candidate) }.value
            status = "Signing rehearsal complete. Test package only."
          #else
            selected = candidate
            status = "Build \(candidate.version) verified. Review it before signing."
          #endif
        } else {
          status = "Scene Cards is ready to export. SHA-256  " + output.hash
        }
        #if DEBUG && DUO_WORKBENCH
          try? Data(status.utf8).write(
            to: Vault.home.appendingPathComponent("review.txt"), options: .atomic)
        #endif
        archive = output.file
      } catch {
        status = "Build stopped. " + String(describing: error)
        #if DEBUG && DUO_WORKBENCH
          try? Data(status.utf8).write(
            to: Vault.home.appendingPathComponent("review.txt"), options: .atomic)
        #endif
      }
    }
  }
  func setup() {
    do {
      try Vault.setup()
      #if TEAM_EMBEDDED
        tunnel.observe()
      #else
        provisioned = Vault.load("identity") != nil
        if !direct && ready { route.start() }
      #endif
      receipt = UserDefaults.standard.string(forKey: "receipt") ?? ""
    } catch { status = error.localizedDescription }
  }
  func sign() {
    guard let selected, !busy else { return }
    busy = true
    status = "Waiting for your approval…"
    Task {
      defer { busy = false }
      do {
        try await Task.detached { try Vault.sign(selected.dir) }.value
        signed = true
        status = "Ready to install."
        record("Signed", selected)
      } catch { status = error.localizedDescription }
    }
  }
  func connection(_ update: Update?) {
    busy = true
    guard transportReady else {
      busy = false
      checkResult = "Start the local tunnel first."
      return
    }
    checkResult = "Checking the local connection…"
    if update == nil && direct { saveProbe("checking") }
    status = ""
    Task {
      defer { busy = false }
      do {
        let result = try await route.connect(
          folder: update?.dir, version: update?.version ?? "", direct: direct)
        checkResult = (direct ? "Direct · " : "Local tunnel · ") + result
        if update == nil && direct {
          let pattern = #"^Connected\. (Mirascope|MiraStore) build [0-9]{1,8} is installed\.$"#
          saveProbe(
            result.range(of: pattern, options: .regularExpression) != nil
              ? result : "unexpected reply")
        }
        if update != nil { status = result }
        if let update { record("Verified installation of", update) }
      } catch {
        checkResult = error.localizedDescription
        if update == nil && direct {
          // Fixed diagnostics only. Never log the pairing record or a raw service response.
          let stages = [
            "Pair this iPhone", "Connect to Wi-Fi", "No pairing service",
            "The Wi-Fi address changed",
            "Pairing service handshake", "Pairing service", "Pairing verification",
            "Developer services", "Mirascope lookup",
            "Request developer connection", "Developer connection", "Secure developer session",
            "App installation service", "Original Mirascope is missing",
            "Device operation timed out",
          ]
          let reasons = [
            "Operation not permitted", "Connection refused", "Permission denied",
            "timed out", "Connection reset", "Network is unreachable", "Broken pipe",
          ]
          saveProbe(
            (stages.first { checkResult.hasPrefix($0) } ?? "service query") + " / "
              + (reasons.first { checkResult.localizedCaseInsensitiveContains($0) } ?? "failed"))
        }
        if update != nil { status = checkResult }
      }
    }
  }
  private func saveProbe(_ milestone: String) {
    #if DEBUG
      try? Data((route.discovery + "\n" + milestone).utf8).write(
        to: Vault.home.appendingPathComponent("direct-status.txt"),
        options: [.atomic, .completeFileProtection])
    #endif
  }
  func record(_ action: String, _ update: Update) {
    receipt =
      "\(action) build \(update.version) · \(Date().formatted()) · \(update.fingerprint.prefix(12))"
    UserDefaults.standard.set(receipt, forKey: "receipt")
    try? Data(receipt.utf8).write(
      to: Vault.home.appendingPathComponent("latest.txt"),
      options: [.atomic, .completeFileProtection])
  }
}
