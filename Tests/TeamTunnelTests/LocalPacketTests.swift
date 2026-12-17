import Foundation
import Testing

@testable import TeamTunnel

struct LocalPacketTests {
  func sample(_ count: Int = 40) -> Data {
    var bytes = Data(repeating: 0, count: count)
    bytes[0] = 0x45
    bytes[2] = UInt8(count >> 8)
    bytes[3] = UInt8(count & 0xff)
    bytes[6] = 0x40
    bytes[8] = 64
    bytes[9] = 6
    bytes[12..<24] = Data([10, 77, 0, 2, 10, 77, 0, 1, 0xe0, 1, 0xc0, 2])
    bytes[32] = 0x50
    return bytes
  }

  @Test(arguments: [40, 120, 1280])
  func onlyTheAddressesChange(size: Int) throws {
    var input = sample(size)
    if size > 40 { input[size - 1] = 0xa5 }
    let reply = try #require(LocalPacket.returning(input))
    var expected = input
    expected.swapAt(15, 19)
    #expect(reply == expected)
    #expect(LocalPacket.returning(reply) == nil)
    #expect(LocalPacket.interface == "10.77.0.2")
    #expect(LocalPacket.peer == "10.77.0.1")
    #expect(LocalPacket.mask == "255.255.255.255")
  }

  @Test func refusesUnrelatedOrMalformedPackets() {
    for size in 0..<40 { #expect(LocalPacket.returning(Data(repeating: 0, count: size)) == nil) }
    #expect(LocalPacket.returning(sample(1281)) == nil)
    for (offset, value) in [
      (0, 0x60), (0, 0x46), (3, 42), (6, 32), (7, 1), (9, 17), (9, 1), (12, 1), (19, 2), (32, 0x40),
      (32, 0x60),
    ] {
      var bytes = sample()
      bytes[offset] = UInt8(value)
      #expect(LocalPacket.returning(bytes) == nil)
    }
    var zeroPort = sample()
    zeroPort[22] = 0
    zeroPort[23] = 0
    #expect(LocalPacket.returning(zeroPort) == nil)
  }
}
