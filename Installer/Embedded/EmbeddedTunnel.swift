import NetworkExtension
import SwiftUI

@MainActor
final class EmbeddedTunnel: ObservableObject {
  private let providerID = Bundle.main.bundleIdentifier! + ".tunnel"
  private var manager: NETunnelProviderManager?
  @Published private(set) var state: NEVPNStatus = .invalid
  @Published private(set) var working = false
  @Published private(set) var message = ""
  var active: Bool { state == .connected }
  var installed: Bool { manager != nil }
  var inUse: Bool { [.connected, .connecting, .reasserting, .disconnecting].contains(state) }
  var label: String {
    switch state {
    case .connected: return "Local tunnel connected"
    case .connecting, .reasserting: return "Connecting local tunnel…"
    case .disconnecting: return "Disconnecting…"
    case .disconnected: return "Local tunnel off"
    default: return "Local tunnel not configured"
    }
  }

  func observe() { state = manager?.connection.status ?? .invalid }

  private func find() async throws -> NETunnelProviderManager? {
    let configurations = try await NETunnelProviderManager.loadAllFromPreferences()
    return configurations.first {
      ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier
        == providerID
    }
  }

  func refresh() async {
    guard !working else { return }
    working = true
    defer { working = false }
    do {
      manager = try await find()
      observe()
    } catch { message = error.localizedDescription }
  }

  func start() async {
    guard !working, !inUse else { return }
    working = true
    message = ""
    defer { working = false }
    do {
      let selected = try await find() ?? NETunnelProviderManager()
      let config = NETunnelProviderProtocol()
      config.providerBundleIdentifier = providerID
      config.serverAddress = "10.77.0.1"
      config.includeAllNetworks = false
      config.disconnectOnSleep = true
      selected.protocolConfiguration = config
      selected.localizedDescription = "MiraStore · Local"
      selected.isOnDemandEnabled = false
      selected.isEnabled = true
      try await selected.saveToPreferences()
      try await selected.loadFromPreferences()
      manager = selected
      try selected.connection.startVPNTunnel()
      observe()
      for _ in 0..<40 {
        if active { return }
        try await Task.sleep(for: .milliseconds(250))
        observe()
      }
      if !active {
        selected.connection.stopVPNTunnel()
        message = "Tunnel did not connect. Check the MiraStore VPN configuration in Settings."
      }
    } catch {
      observe()
      message = error.localizedDescription
    }
  }

  func stop() {
    manager?.connection.stopVPNTunnel()
    observe()
  }

  func remove() async {
    guard let manager, !working, !inUse else { return }
    working = true
    defer { working = false }
    do {
      try await manager.removeFromPreferences()
      self.manager = nil
      message = ""
      observe()
    } catch { message = error.localizedDescription }
  }
}

struct TunnelControls: View {
  @ObservedObject var tunnel: EmbeddedTunnel
  @State private var confirm = false
  var body: some View {
    Group {
      Label(tunnel.label, systemImage: tunnel.active ? "checkmark.shield.fill" : "network")
      Text(
        "Only 10.77.0.1 routes back to this iPhone. The tunnel stops after 10 minutes or on sleep. Turn it off when finished."
      )
      .font(.footnote).foregroundStyle(.secondary)
      if tunnel.inUse {
        Button("Stop local tunnel") { tunnel.stop() }
      } else {
        Button("Start local tunnel") { confirm = true }
        if tunnel.installed {
          Button("Remove Team VPN configuration", role: .destructive) {
            Task { await tunnel.remove() }
          }
        }
      }
      if !tunnel.message.isEmpty { Text(tunnel.message).font(.footnote) }
    }
    .disabled(tunnel.working)
    .confirmationDialog(
      "Allow MiraStore to start a local VPN? This may disconnect your current VPN.",
      isPresented: $confirm, titleVisibility: .visible
    ) {
      Button("Start local tunnel") { Task { await tunnel.start() } }
    }
  }
}
