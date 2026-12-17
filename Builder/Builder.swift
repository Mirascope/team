import SwiftUI

// Separate private test target. No access to Team's container, accounts or signing key.
@main
struct BuilderApp: App {
    var body: some Scene {
        WindowGroup { BuilderView() }
    }
}

struct BuilderView: View {
    @State private var revision = "C"
    @State private var status = "Ready to compile the bundled Team source."
    @State private var building = false
    @State private var archive: URL?
    @State private var fingerprint = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Local Swift build") {
                    TextField("Revision", text: $revision)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                    Text("This edits the Swift revision, compiles Mirascope and exports an unsigned app. Signing and installation are separate steps.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("Build Mirascope on this iPhone", action: start)
                        .disabled(building || !valid)
                }
                Section("Build status") {
                    if building { ProgressView() }
                    Text(status).textSelection(.enabled)
                    if let archive {
                        Text("In MiraStore, choose On My iPhone → Team Builder → \(archive.lastPathComponent). Check that the SHA-256 matches before signing.")
                            .font(.footnote)
                        Text(fingerprint).font(.caption2.monospaced()).textSelection(.enabled)
                        ShareLink("Export unsigned IPA", item: archive)
                    }
                }
            }
            .navigationTitle("Team Builder")
            .onAppear {
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("--build-local"), !building { start() }
                #endif
            }
        }
    }

    private var valid: Bool {
        revision.range(of: "^[B-Z]$", options: .regularExpression) != nil && revision.count == 1
    }

    private func start() {
        guard !building, valid else { return }
        building = true
        status = "Preparing the compiler…"
        archive = nil
        let letter = revision
        Task {
            defer { building = false }
            do {
                let output = try await Task.detached(priority: .userInitiated) {
                    try compileProject(letter) { stage in
                        Task { @MainActor in if building { status = stage } }
                    }
                }.value
                archive = output.file
                fingerprint = output.hash
                status = "Built Mirascope \(letter) on this device. Ready for signing."
            } catch {
                status = String(describing: error)
            }
        }
    }
}
