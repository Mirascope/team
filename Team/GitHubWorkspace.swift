import CryptoKit
import Security
import SwiftUI

/// Only native adapters touch private key material. Service identifiers are never model input.
private struct AgentCredentialVault {
  enum Provider: String { case github }
  let account: String
  private func key(_ provider: Provider) -> String { "mira." + provider.rawValue + "." + account }
  func load<T: Decodable>(_ provider: Provider, as type: T.Type) -> T? {
    guard let bytes = PrivateStore.read(key(provider)) else { return nil }
    return try? JSONDecoder().decode(type, from: bytes)
  }
  func insert<T: Encodable>(_ identity: T, for provider: Provider) throws {
    var q = PrivateStore.query(key(provider))
    q[kSecValueData as String] = try JSONEncoder().encode(identity)
    q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    guard SecItemAdd(q as CFDictionary, nil) == errSecSuccess else {
      throw HubError(
        "Couldn’t store the new identity. Check GitHub for a registration to revoke before retrying."
      )
    }
  }
  func remove(_ provider: Provider) throws {
    let status = SecItemDelete(PrivateStore.query(key(provider)) as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw HubError("Unlock this device to remove the key.")
    }
  }
}

@MainActor final class GitHubWorkspace: ObservableObject {
  @Published private(set) var checkout: HubDraft?
  @Published private(set) var pulls: [HubPull] = []
  @Published private(set) var slug: String?
  @Published private(set) var lastPull: HubPull?
  @Published private(set) var writing = false
  @Published var warning: String?
  private let credentials: AgentCredentialVault
  private let folder: URL
  private var file: URL { folder.appendingPathComponent("checkout.json") }
  private var client: (MiraHub, Date)?
  private var valid = true
  init(owner: String) {
    let account = SHA256.hash(data: Data(owner.utf8)).map { String(format: "%02x", $0) }.joined()
    credentials = AgentCredentialVault(account: account)
    folder = URL.applicationSupportDirectory.appendingPathComponent("github-" + account)
    slug = identity?.slug
    if FileManager.default.fileExists(atPath: file.path) {
      do { checkout = try JSONDecoder().decode(HubDraft.self, from: Data(contentsOf: file)) } catch
      {
        warning = "Couldn’t open the saved GitHub checkout. Unlock this device before continuing."
        valid = false
      }
    }
  }
  var connectedDraft: HubDraft? { valid && slug != nil ? checkout : nil }
  func invalidate() {
    valid = false
    client = nil
  }
  private var identity: MiraIdentity? {
    credentials.load(.github, as: MiraIdentity.self)
  }
  var installURL: URL? { identity?.installURL }
  func register() async throws {
    guard valid, slug == nil, identity == nil else {
      throw HubError("An identity is already configured.")
    }
    let created = try await OAuth.registerMira()
    try check()
    try credentials.insert(created, for: .github)
    slug = created.slug
  }
  func forget() throws {
    try check()
    guard !writing else { throw HubError("Finish the current GitHub operation first.") }
    try credentials.remove(.github)
    generation = UUID()
    client = nil
    slug = nil
    pulls = []
    lastPull = nil
  }
  private var generation = UUID()
  private func check() throws {
    try Task.checkCancellation()
    guard valid else { throw HubError("Sign in again to open this workspace.") }
  }
  private func hub() async throws -> MiraHub {
    try check()
    if let (hub, until) = client, until > Date() { return hub }
    guard let identity else {
      throw HubError("Open Mira’s GitHub menu to set up the Duo’s app identity.")
    }
    let version = generation
    let transport = HubHTTP()
    let hub = try await identity.connect(
      http: HubHTTP { [weak self] request in
        guard let self, self.generation == version else { throw HubError("GitHub disconnected.") }
        try self.check()
        let response = try await transport.send(request)
        try self.check()
        guard self.generation == version else { throw HubError("GitHub disconnected.") }
        return response
      })
    try check()
    client = (hub, Date().addingTimeInterval(45 * 60))
    return hub
  }
  private func save(_ next: HubDraft) throws {
    try check()
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var dir = folder
    var flags = URLResourceValues()
    flags.isExcludedFromBackup = true
    try dir.setResourceValues(flags)
    try JSONEncoder().encode(next).write(to: file, options: [.atomic, .completeFileProtection])
    checkout = next
  }
  func refresh() async throws {
    let client = try await hub()
    let prs = try await client.pulls()
    try check()
    pulls = prs
    guard !writing, checkout?.edits.isEmpty != false else { return }
    let fresh = try await client.checkout()
    if !writing, checkout?.edits.isEmpty != false { try save(fresh) }
  }
  func read(_ path: String, original: Bool = false) async throws -> String {
    try check()
    guard let checkout, HubDraft.safe(path) else {
      throw HubError("Choose a source file from Mirascope/team.")
    }
    if !original, let staged = checkout.edits[path] { return staged }
    guard let entry = checkout.files.first(where: { $0.path == path }), entry.editable else {
      throw HubError("This source file isn't in the checkout.")
    }
    let cache = folder.appendingPathComponent(entry.sha + ".blob")
    if let data = try? Data(contentsOf: cache), HubDraft.matchesBlob(data, id: entry.sha),
      let text = String(data: data, encoding: .utf8)
    {
      return text
    }
    let text = try await hub().read(entry)
    try check()
    try Data(text.utf8).write(to: cache, options: [.atomic, .completeFileProtection])
    return text
  }
  func stage(_ path: String, text: String, expected: HubDraft) throws {
    guard var next = checkout, next == expected, !writing else {
      throw HubError("The workspace changed. Reopen the file.")
    }
    try next.stage(path, text)
    try save(next)
  }
  func unstage(_ path: String) throws {
    guard var next = checkout, next.pendingTitle == nil, !writing else {
      throw HubError("Finish the pending publication first.")
    }
    next.edits[path] = nil
    try save(next)
  }
  func publish(expected: HubDraft, title: String) async throws -> HubPull {
    guard var next = checkout, next == expected, !writing else {
      throw HubError("Review the updated changes before publishing.")
    }
    writing = true
    defer { writing = false }
    next.pendingTitle = next.pendingTitle ?? title
    try save(next)
    let pull = try await hub().publish(next)
    try check()
    lastPull = pull
    if !pulls.contains(where: { $0.id == pull.id }) { pulls.insert(pull, at: 0) }
    try save(HubDraft(base: next.base, tree: next.tree, files: next.files))
    return pull
  }
  func review(_ number: Int) async throws -> HubReview { try await hub().review(number) }
  func merge(_ review: HubReview) async throws -> String {
    guard !writing else { throw HubError("A GitHub operation is already in progress.") }
    writing = true
    defer { writing = false }
    let sha = try await hub().merge(review)
    try check()
    pulls.removeAll { $0.id == review.pull.id }
    if lastPull?.id == review.pull.id { lastPull = nil }
    if checkout?.edits.isEmpty == true {
      do { try save(try await hub().checkout()) } catch {
        warning = "Merged. Refresh to update your checkout."
      }
    }
    return sha
  }
}

struct GitHubPanel: View {
  @ObservedObject var repo: GitHubWorkspace
  @Environment(\.dismiss) var dismiss
  @State private var busy = false
  @State private var feedback: String?
  @State private var title = ""
  @State private var publish: HubDraft?
  @State private var review: HubReview?
  @State private var confirm = false
  @State private var forgetting = false
  @State private var search = ""
  private func run(_ action: @escaping @MainActor () async throws -> Void) {
    guard !busy else { return }
    busy = true
    feedback = nil
    Task {
      defer { busy = false }
      do { try await action() } catch { repo.warning = error.localizedDescription }
    }
  }
  var body: some View {
    NavigationStack {
      List {
        Section {
          HStack(spacing: 14) {
            Image("Bot").renderingMode(.template).resizable().scaledToFit().frame(
              width: 28, height: 28
            )
            .foregroundStyle(Color.mirple).frame(width: 52, height: 52).background(
              Color.lavenderPaper, in: Circle())
            VStack(alignment: .leading, spacing: 5) {
              Text("Mirascope/team").font(.headline)
              Text(repo.slug.map { $0 + "[bot]" } ?? "Private repository").font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            if busy { ProgressView() }
          }
          if let feedback { Text(feedback).font(.subheadline) }
          if repo.slug == nil {
            Text(
              "Give Mira its own GitHub App. Its signing key stays in this Duo’s Keychain. You review each publication and merge."
            ).font(.subheadline)
            Button("Create Mira’s GitHub App", systemImage: "key") {
              run { try await repo.register() }
            }
          } else {
            if let url = repo.installURL {
              Link(
                repo.checkout == nil ? "Install on Mirascope/team" : "Manage installation",
                destination: url)
            }
            Button(
              repo.checkout == nil ? "Verify and connect" : "Refresh from GitHub",
              systemImage: "arrow.clockwise"
            ) {
              run {
                try await repo.refresh()
                feedback =
                  repo.checkout?.edits.isEmpty == false
                  ? "Kept your staged changes on their original base." : "Up to date with main."
              }
            }
          }
        } footer: {
          if repo.slug == nil || repo.checkout == nil {
            Text(
              "On GitHub, select only Mirascope/team. Mira needs Contents and Pull requests read and write access."
            )
          }
        }
        if repo.slug != nil, let checkout = repo.checkout {
          if !checkout.edits.isEmpty {
            Section("Staged on this Duo") {
              ForEach(checkout.edits.keys.sorted(), id: \.self) { path in
                HStack {
                  Text(path).font(.subheadline.monospaced())
                  Spacer()
                  if checkout.pendingTitle == nil {
                    Button("Unstage") {
                      do { try repo.unstage(path) } catch {
                        repo.warning = error.localizedDescription
                      }
                    }.buttonStyle(.borderless)
                  }
                }
              }
              Button("Review and publish", systemImage: "arrow.up.circle") {
                title =
                  checkout.pendingTitle ?? "Update "
                  + (checkout.edits.keys.sorted().first ?? "Mirascope")
                publish = checkout
              }
            }
          }
          Section("Pull requests into main") {
            if repo.pulls.isEmpty { Text("No open pull requests").foregroundStyle(.secondary) }
            ForEach(repo.pulls) { pr in
              VStack(alignment: .leading, spacing: 8) {
                Link(destination: pr.url) {
                  Text(verbatim: "#\(pr.number)  " + pr.title).multilineTextAlignment(.leading)
                }
                if !pr.draft {
                  Button("Review changes", systemImage: "doc.text.magnifyingglass") {
                    run { review = try await repo.review(pr.number) }
                  }
                }
              }.buttonStyle(.borderless)
            }
          }
          Section {
            NavigationLink("Browse source") {
              List(
                checkout.files.filter {
                  $0.editable
                    && (search.isEmpty || $0.path.localizedCaseInsensitiveContains(search))
                }
              ) { entry in
                NavigationLink(entry.path) { GitHubEditor(repo: repo, entry: entry) }
              }.navigationTitle("Files").searchable(text: $search)
            }
          } header: {
            Text("main · " + String(checkout.base.prefix(8)) + " · \(checkout.files.count) files")
          }
        }
        if let slug = repo.slug {
          Section {
            Link(
              "Manage app on GitHub",
              destination: URL(
                string: "https://github.com/organizations/Mirascope/settings/apps/" + slug)!)
            Button("Remove key from Duo", role: .destructive) { forgetting = true }
          } footer: {
            Text(
              "Removing the local key keeps your staged files. Revoke the key or delete the app on GitHub to end its access there."
            )
          }
        }
      }.disabled(busy || repo.writing)
        .confirmationDialog(
          "Remove Mira’s GitHub signing key from this Duo?", isPresented: $forgetting,
          titleVisibility: .visible
        ) {
          Button("Remove key", role: .destructive) { run { try repo.forget() } }
        }
        .task {
          if repo.slug != nil && repo.checkout != nil && !repo.writing {
            run { try await repo.refresh() }
          }
        }
        .navigationTitle("GitHub").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .alert(
          "GitHub",
          isPresented: Binding(get: { repo.warning != nil }, set: { if !$0 { repo.warning = nil } })
        ) {
          Button("OK") { repo.warning = nil }
        } message: {
          Text(repo.warning ?? "")
        }
        .sheet(
          isPresented: Binding(
            get: { publish != nil || review != nil },
            set: {
              if !$0 {
                publish = nil
                review = nil
              }
            })
        ) {
          NavigationStack {
            ScrollView {
              VStack(alignment: .leading, spacing: 16) {
                if let publish {
                  TextField("Pull request title", text: $title).textFieldStyle(.roundedBorder)
                    .disabled(publish.pendingTitle != nil)
                  Text("Mirascope/team · " + publish.branch + " → main").font(.caption)
                  Text(verbatim: publish.review).font(.footnote.monospaced())
                } else if let review {
                  Link("Open on GitHub", destination: review.pull.url)
                  Text(verbatim: review.description).font(.footnote.monospaced())
                }
              }.padding().frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle(publish != nil ? "Review publication" : "Review changes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
              ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") {
                  publish = nil
                  review = nil
                }
              }
              ToolbarItem(placement: .confirmationAction) {
                Button(publish != nil ? "Publish PR" : "Merge…") { confirm = true }
                  .disabled(
                    publish != nil
                      && (title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || title.count > 160)
                  )
              }
            }
            .confirmationDialog("Mirascope/team", isPresented: $confirm, titleVisibility: .visible)
            {
              if let pending = publish {
                Button("Publish branch and open pull request") {
                  publish = nil
                  run {
                    let pr = try await repo.publish(expected: pending, title: title)
                    feedback = "Published as #\(pr.number)."
                  }
                }
              }
              if let selected = review {
                Button("Merge #\(selected.pull.number) into main", role: .destructive) {
                  review = nil
                  run {
                    let sha = try await repo.merge(selected)
                    feedback = "Merged · " + String(sha.prefix(8))
                  }
                }
              }
            }
          }
        }
    }.interactiveDismissDisabled(busy)
  }
}
private struct GitHubEditor: View {
  @ObservedObject var repo: GitHubWorkspace
  let entry: HubFile
  @Environment(\.dismiss) var dismiss
  @State private var text = ""
  @State private var original: HubDraft?
  @State private var issue: String?
  var body: some View {
    TextEditor(text: $text).font(.footnote.monospaced()).autocorrectionDisabled()
      .textInputAutocapitalization(.never)
      .disabled(original == nil).padding(.horizontal).navigationTitle(
        (entry.path as NSString).lastPathComponent
      ).navigationBarTitleDisplayMode(.inline)
      .toolbar {
        Button("Stage") {
          guard let original else { return }
          do {
            try repo.stage(entry.path, text: text, expected: original)
            dismiss()
          } catch { issue = error.localizedDescription }
        }.disabled(original == nil)
      }
      .task {
        let start = repo.checkout
        do {
          text = try await repo.read(entry.path)
          original = start
        } catch { issue = error.localizedDescription }
      }
      .alert("GitHub", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } }))
    {
      Button("OK") { issue = nil }
    } message: {
      Text(issue ?? "")
    }
  }
}
