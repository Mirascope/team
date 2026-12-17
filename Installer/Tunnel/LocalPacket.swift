import Foundation

/// This private development tunnel has a single peer, no gateway and no DNS.
enum LocalPacket {
  static let interface = "10.77.0.2"
  static let peer = "10.77.0.1"
  static let mask = "255.255.255.255"
  static let mtu = 1280

  static func returning(_ data: Data) -> Data? {
    guard (40...mtu).contains(data.count) else { return nil }
    var bytes = [UInt8](data)
    // Only complete IPv4 TCP datagrams, with no IP options or fragments.
    guard bytes[0] == 0x45, bytes[9] == 6,
      Int(bytes[2]) * 256 + Int(bytes[3]) == bytes.count,
      bytes[6] & 0xbf == 0, bytes[7] == 0,
      bytes[12...19].elementsEqual([10, 77, 0, 2, 10, 77, 0, 1]),
      bytes[20] != 0 || bytes[21] != 0, bytes[22] != 0 || bytes[23] != 0
    else { return nil }
    let tcpLength = Int(bytes[32] >> 4) * 4
    guard tcpLength >= 20, 20 + tcpLength <= bytes.count else { return nil }
    // Exchanging the two IPs preserves the IPv4 and TCP pseudo-header sums.
    bytes.swapAt(15, 19)
    return Data(bytes)
  }
}
