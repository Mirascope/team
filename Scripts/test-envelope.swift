// Exercise the same ECIES code as Installer using disposable keys only.
import Foundation
import Security

@main
struct TestEnvelope {
  static func key(_ type: CFString, _ size: Int) -> SecKey {
    let options: [CFString: Any] = [kSecAttrKeyType: type, kSecAttrKeySizeInBits: size]
    return SecKeyCreateRandomKey(options as CFDictionary, nil)!
  }
  static func main() throws {
    let recipient = key(kSecAttrKeyTypeECSECPrimeRandom, 256)
    let other = key(kSecAttrKeyTypeECSECPrimeRandom, 256)
    let pub = SecKeyCopyExternalRepresentation(SecKeyCopyPublicKey(recipient)!, nil)! as Data
    let sample = SecKeyCopyExternalRepresentation(key(kSecAttrKeyTypeRSA, 2048), nil)! as Data
    let box = try Envelope.seal(sample, to: pub)
    let decoded = try Envelope.open(box, using: recipient)
    precondition(decoded == sample && (513..<10000).contains(box.count))
    precondition((try? Envelope.open(box, using: other)) == nil)
    var corrupted = box
    corrupted[box.count - 1] ^= 1
    precondition((try? Envelope.open(corrupted, using: recipient)) == nil)
    precondition((try? Envelope.seal(sample, to: Data())) == nil)
    let request = try DevelopmentRequest.create(email: "test@example.org", recipient: pub)
    let rsa = try Envelope.open(request.sealed, using: recipient)
    let attrs: [CFString: Any] = [kSecAttrKeyClass: kSecAttrKeyClassPrivate, kSecAttrKeyType: kSecAttrKeyTypeRSA]
    let restored = SecKeyCreateWithData(rsa as CFData, attrs as CFDictionary, nil)!
    precondition(SecKeyCopyExternalRepresentation(SecKeyCopyPublicKey(restored)!, nil)! as Data == request.publicKey)
    precondition((try? Envelope.open(request.sealed, using: other)) == nil)
    precondition((try? DevelopmentRequest.create(email: "invalid", recipient: pub)) == nil)
    if CommandLine.arguments.count == 2 {
      try request.pem.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
    }
    print("PASS: ephemeral RSA key round trip, wrong recipient, tampering and malformed key")
  }
}
