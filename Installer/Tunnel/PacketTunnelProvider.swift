import NetworkExtension

/// Experimental on-device transport for the Mirascope development installer.
final class PacketTunnelProvider: NEPacketTunnelProvider {
  private let queue = DispatchQueue(label: "com.mirascope.team.packet-flow")
  private var session: UUID?

  override func startTunnel(
    options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void
  ) {
    let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: LocalPacket.peer)
    let v4 = NEIPv4Settings(addresses: [LocalPacket.interface], subnetMasks: [LocalPacket.mask])
    v4.includedRoutes = [
      NEIPv4Route(destinationAddress: LocalPacket.peer, subnetMask: LocalPacket.mask)
    ]
    v4.excludedRoutes = [.default()]
    settings.ipv4Settings = v4
    settings.mtu = NSNumber(value: LocalPacket.mtu)
    let token = UUID()
    queue.async {
      self.session = token
      self.setTunnelNetworkSettings(settings) { error in
        self.queue.async {
          guard self.session == token else {
            completionHandler(CancellationError())
            return
          }
          if let error {
            self.session = nil
            completionHandler(error)
            return
          }
          self.read(token)
          completionHandler(nil)
          self.scheduleExpiry(token)
        }
      }
    }
  }

  private func scheduleExpiry(_ token: UUID) {
    queue.asyncAfter(deadline: .now() + 600) { [weak self] in
      guard let self, self.session == token else { return }
      self.session = nil
      self.cancelTunnelWithError(nil)
    }
  }

  private func read(_ token: UUID) {
    packetFlow.readPackets { [weak self] packets, protocols in
      guard let self else { return }
      self.queue.async {
        guard self.session == token else { return }
        let replies = zip(packets, protocols).compactMap { data, family in
          family.int32Value == AF_INET ? LocalPacket.returning(data) : nil
        }
        if !replies.isEmpty {
          let families = Array(repeating: NSNumber(value: AF_INET), count: replies.count)
          guard self.packetFlow.writePackets(replies, withProtocols: families) else {
            self.session = nil
            self.cancelTunnelWithError(NSError(domain: "TeamLocal.PacketWrite", code: 1))
            return
          }
        }
        self.read(token)
      }
    }
  }

  override func stopTunnel(
    with reason: NEProviderStopReason, completionHandler: @escaping () -> Void
  ) {
    queue.async {
      self.session = nil
      completionHandler()
    }
  }
}
