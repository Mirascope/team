import Darwin
import SwiftUI

func wifiAddress() -> String? {
  var list: UnsafeMutablePointer<ifaddrs>?
  guard getifaddrs(&list) == 0, let head = list else { return nil }
  defer { freeifaddrs(head) }
  var item = list
  while let row = item?.pointee {
    defer { item = row.ifa_next }
    if String(cString: row.ifa_name) == "en0", let addr = row.ifa_addr,
      addr.pointee.sa_family == AF_INET
    {
      return address(addr)
    }
  }
  return nil
}
func address(_ ptr: UnsafePointer<sockaddr>) -> String? {
  var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
  guard
    getnameinfo(
      ptr, socklen_t(ptr.pointee.sa_len), &buf, socklen_t(buf.count), nil, 0, NI_NUMERICHOST) == 0
  else { return nil }
  return String(cString: buf)
}

private func pairingAddresses(_ ipv4: String) -> String {
  var sockets = ["\(ipv4):0", "127.0.0.1:0", "[::1]:0"]
  var list: UnsafeMutablePointer<ifaddrs>?
  if getifaddrs(&list) == 0, let head = list {
    defer { freeifaddrs(head) }
    var item = list
    while let row = item?.pointee {
      defer { item = row.ifa_next }
      guard String(cString: row.ifa_name) == "en0", let addr = row.ifa_addr,
        addr.pointee.sa_family == AF_INET6, var ip = address(addr)
      else { continue }
      ip = ip.replacingOccurrences(of: "%en0", with: "%\(if_nametoindex("en0"))")
      sockets.append("[\(ip)]:0")
    }
  }
  return sockets.joined(separator: "\n")
}

private func ownAddresses() -> Set<String> {
  var list: UnsafeMutablePointer<ifaddrs>?
  guard getifaddrs(&list) == 0, let head = list else { return [] }
  defer { freeifaddrs(head) }
  var result = Set<String>()
  var item = list
  while let row = item?.pointee {
    defer { item = row.ifa_next }
    guard let p = row.ifa_addr, p.pointee.sa_family == AF_INET || p.pointee.sa_family == AF_INET6,
      let ip = address(p)
    else { continue }
    result.insert(ip)
  }
  return result
}

@MainActor
final class Connection: NSObject, ObservableObject, @MainActor NetServiceBrowserDelegate,
  @MainActor NetServiceDelegate
{
  static let shared = Connection()
  @Published var message = ""
  @Published var pin = ""
  @Published var pairing = false
  @Published var running = false
  @Published var paired = Vault.load("pair") != nil
  @Published var connectionStep = ""
  @Published private(set) var discovery = ""
  @Published var deadline = Date()
  private var attempt: UInt64 = 0
  private var cancellation: String?
  private var host: NetService?
  private var browser: NetServiceBrowser?
  private var peers = [NetService]()
  private var resolution: CheckedContinuation<UInt16, Error>?
  private var background = UIBackgroundTaskIdentifier.invalid

  private func stage(_ key: String, _ description: String, _ seconds: Double = 0) {
    message = description
    deadline = Date().addingTimeInterval(seconds)
    // Only fixed milestones, never addresses, host identifiers, keys or PINs.
    let url = Vault.home.appendingPathComponent("pair-status.txt")
    try? Data(key.utf8).write(to: url, options: [.atomic, .completeFileProtection])
  }

  func cancel(_ reason: String = "Pairing cancelled.") {
    guard pairing, cancellation == nil else { return }
    cancellation = reason
    host?.stop()
    pin = ""
    team_cancel_pair(attempt)
    stage("stopping", reason)
  }

  func notice(_ value: String) {
    guard pairing, cancellation == nil else { return }
    let parts = value.components(separatedBy: "\n")
    if value == "connected" {
      stage("connected", "Settings connected. Waiting for the PIN request…", 12)
      return
    }
    if parts.count == 1 {
      guard value.count == 6, value.allSatisfy({ $0.isNumber }) else { return }
      pin = value
      stage("pin", "Enter this code in Settings on this iPhone.", 40)
      return
    }
    guard let port = Int32(parts[0]) else { return }
    let service = NetService(
      domain: "local.", type: "_remotepairing-pairable-host._tcp.", name: parts[1], port: port)
    var text = [String: Data]()
    for entry in parts.dropFirst(2) {
      let pair = entry.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
      if pair.count == 2 { text[String(pair[0])] = Data(pair[1].utf8) }
    }
    guard service.setTXTRecord(NetService.data(fromTXTRecord: text)) else {
      cancel("Could not prepare the Bonjour advertisement. Try again.")
      return
    }
    service.delegate = self
    host = service
    stage(
      "publishing", "Allow Local Network access if prompted. Publishing the pairing request…", 15)
    service.publish(options: .noAutoRename)
    DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self, weak service] in
      guard let self, let service, self.host === service, self.pairing,
        self.deadline <= Date(), self.pin.isEmpty
      else { return }
      self.cancel(
        "Bonjour did not start. Check Settings → Privacy & Security → Local Network → MiraStore and retry."
      )
    }
  }
  func netServiceDidPublish(_ sender: NetService) {
    guard sender === host, pairing, cancellation == nil, pin.isEmpty else { return }
    stage(
      "published",
      "Open Settings → Privacy & Security → Developer Mode. Scroll down and tap Pair with MiraStore. Return here for the code.",
      55)
  }
  func netService(_ sender: NetService, didNotPublish errorDict: [String: NSNumber]) {
    guard sender === host else { return }
    let code = errorDict[NetService.errorCode]?.intValue ?? 0
    cancel(
      "Bonjour failed (\(code)). Check Settings → Privacy & Security → Local Network → MiraStore, then retry on Wi-Fi."
    )
  }
  func pair() {
    guard !pairing else { return }
    guard let ip = wifiAddress() else {
      message = "Connect to Wi-Fi first."
      return
    }
    pairing = true
    attempt &+= 1
    let token = attempt
    let sockets = pairingAddresses(ip)
    let identifier = UUID().uuidString
    cancellation = nil
    pin = ""
    stage("starting", "Starting local pairing…", 15)
    background = UIApplication.shared.beginBackgroundTask(withName: "MiraStore pairing") { [weak self] in
      self?.cancel(
        "iOS paused pairing. Open Developer Mode in Settings first, then return here and retry.")
      self?.endBackground()
    }
    Task {
      let result = await Task.detached {
        do {
          return try response(
            team_pair(
              sockets, identifier, token,
              { raw in
                guard let raw else { return }
                let value = String(cString: raw)
                DispatchQueue.main.async { Connection.shared.notice(value) }
              },
              { ptr, n in
                guard let ptr, n > 0 else { return false }
                do {
                  try Vault.put("pair", Data(bytes: ptr, count: n))
                  return true
                } catch { return false }
              }))
        } catch { return error.localizedDescription }
      }.value
      host?.stop()
      host = nil
      pin = ""
      pairing = false
      paired = Vault.load("pair") != nil
      let reason = cancellation ?? result
      stage(
        cancellation != nil ? "cancelled" : result == "Paired on this iPhone" ? "paired" : "failed",
        reason)
      endBackground()
    }
  }
  private func endBackground() {
    if background != .invalid {
      UIApplication.shared.endBackgroundTask(background)
      background = .invalid
    }
  }
  func start() {
    guard !running, let keys = Vault.load("loopback"), keys.count == 64 else { return }
    running = true
    Task {
      let result = await Task.detached {
        do {
          return try keys.withUnsafeBytes { raw -> String in
            let ptr = raw.bindMemory(to: UInt8.self).baseAddress!
            return try response(team_loopback(ptr, ptr + 32))
          }
        } catch { return error.localizedDescription }
      }.value
      running = false
      if result != "Stopped" { message = result }
    }
  }
  func port() async throws -> UInt16 {
    guard resolution == nil else { throw Problem("Already locating this phone.") }
    discovery = "No local advertisement"
    return try await withCheckedThrowingContinuation { continuation in
      resolution = continuation
      let search = NetServiceBrowser()
      browser = search
      search.delegate = self
      search.searchForServices(ofType: "_remotepairing._tcp.", inDomain: "local.")
      DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self, weak search] in
        if let search, self?.browser === search { self?.finish(nil) }
      }
    }
  }
  func netServiceBrowser(
    _ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool
  ) {
    guard browser === self.browser else { return }
    peers.append(service)
    service.delegate = self
    service.resolve(withTimeout: 4)
  }
  func netServiceDidResolveAddress(_ service: NetService) {
    guard peers.contains(where: { $0 === service }), let port = UInt16(exactly: service.port),
      port > 0
    else { return }
    let ips = ownAddresses()
    let local = (service.addresses ?? []).contains { data in
      data.withUnsafeBytes { raw -> Bool in
        guard raw.count >= MemoryLayout<sockaddr>.size, let base = raw.baseAddress else {
          return false
        }
        guard let ip = address(base.assumingMemoryBound(to: sockaddr.self)) else { return false }
        return ips.contains(ip)
      }
    }
    if let txt = service.txtRecordData(), let pair = Vault.load("pair") {
      let fields = NetService.dictionary(fromTXTRecord: txt)
      let identifier = fields["identifier"].flatMap { String(data: $0, encoding: .utf8) } ?? service.name
      if let value = fields["authTag"], let tag = String(data: value, encoding: .utf8),
        !identifier.utf8.contains(0), !tag.utf8.contains(0),
        pair.withUnsafeBytes({ raw in
          team_matches_service(raw.bindMemory(to: UInt8.self).baseAddress, raw.count, identifier, tag)
        })
      {
        discovery = "Paired Bonjour service"
        finish(port)
        return
      }
    }
    // Older pairing records lack the Bonjour identifier key. Never take
    // an address from DNS. Route.open only connects back to this iPhone.
    if local {
      discovery = "Local Bonjour service"
      finish(port)
    }
  }
  private func finish(_ port: UInt16?) {
    browser?.stop()
    browser = nil
    for p in peers { p.stop() }
    peers.removeAll()
    let result = resolution
    resolution = nil
    // The device may suppress its own advertisement. Only the local address is
    // eligible and the peer must authenticate with the saved pairing.
    if let port {
      discovery += port == 49152 ? " · default port" : " · dynamic port"
    } else {
      discovery += " · default port"
    }
    result?.resume(returning: port ?? 49152)
  }
  func connect(folder: URL?, version: String, direct: Bool) async throws -> String {
    guard let record = Vault.load("pair") else {
      throw Problem("Pair this iPhone first.")
    }
    #if !TEAM_EMBEDDED
      guard direct || running else { throw Problem("Start the TeamLocal listener first.") }
    #endif
    guard let local = wifiAddress() else { throw Problem("Connect to Wi-Fi first.") }
    connectionStep = "Locating this iPhone…"
    defer { connectionStep = "" }
    let servicePort = try await port()
    guard wifiAddress() == local else {
      throw Problem("The Wi-Fi address changed. Check the connection and try again.")
    }
    let address = direct ? local : ""
    return try await Task.detached {
      let progress: @convention(c) (UnsafePointer<CChar>?) -> Void = { raw in
        guard let raw else { return }
        let label = String(cString: raw)
        DispatchQueue.main.async { Connection.shared.connectionStep = label }
      }
      return try record.withUnsafeBytes { raw in
        let data = raw.bindMemory(to: UInt8.self).baseAddress
        if let folder {
          return try response(
            team_device(
              servicePort, data, raw.count, Vault.target, folder.path, version, address, progress))
        }
        return try response(
          team_device(servicePort, data, raw.count, Vault.target, nil, "", address, progress))
      }
    }.value
  }
}
