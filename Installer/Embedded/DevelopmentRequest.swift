import Foundation
import Security

/// A PKCS#10 request and its device-wrapped RSA signing key. Only the PEM
/// request can be shared. The Secure Enclave protects the wrapping key.
struct DevelopmentRequest: Codable {
  let pem: Data
  let publicKey: Data
  let sealed: Data

  enum Failure: LocalizedError {
    case email, generation
    var errorDescription: String? {
      switch self {
      case .email: "Enter the email address for your Apple Developer account."
      case .generation: "Could not create the development certificate request."
      }
    }
  }
  static func create(email: String, recipient: Data) throws -> Self {
    guard email.utf8.count <= 254, email.utf8.allSatisfy({ (33...126).contains($0) }),
          email.split(separator: "@", omittingEmptySubsequences: false).map({ !$0.isEmpty }) == [true, true]
    else { throw Failure.email }
    let options: [CFString: Any] = [
      kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048,
      kSecAttrIsPermanent: false,
    ]
    guard let key = SecKeyCreateRandomKey(options as CFDictionary, nil),
      let pub = SecKeyCopyPublicKey(key),
      let publicKey = SecKeyCopyExternalRepresentation(pub, nil) as Data?,
      var secret = SecKeyCopyExternalRepresentation(key, nil) as Data?
    else { throw Failure.generation }
    defer { secret.resetBytes(in: 0..<secret.count) }
    let sealed = try Envelope.seal(secret, to: recipient)

    // DER, restricted to this fixed subject and the two RSA algorithm IDs.
    func element(_ tag: UInt8, _ value: Data) -> Data {
      let n = value.count
      var out = Data([tag])
      if n < 128 { out.append(UInt8(n)) }
      else if n <= 255 { out.append(contentsOf: [0x81, UInt8(n)]) }
      else { out.append(contentsOf: [0x82, UInt8(n >> 8), UInt8(n & 255)]) }
      out.append(value)
      return out
    }
    func attribute(_ oid: [UInt8], _ value: String, _ type: UInt8) -> Data {
      element(0x31, element(0x30, element(6, Data(oid)) + element(type, Data(value.utf8))))
    }
    func algorithm(_ suffix: UInt8) -> Data {
      element(0x30, Data([6,9,42,134,72,134,247,13,1,1,suffix,5,0]))
    }
    let name = attribute([85,4,3], "MiraStore iPhone Development", 12)
    let mail = attribute([42,134,72,134,247,13,1,9,1], email, 22)
    let spki = element(0x30, algorithm(1) + element(3, Data([0]) + publicKey))
    let info = element(0x30, Data([2,1,0]) + element(0x30, name + mail) + spki + Data([0xa0,0]))
    guard let signature = SecKeyCreateSignature(
      key, .rsaSignatureMessagePKCS1v15SHA256, info as CFData, nil) as Data?
    else { throw Failure.generation }
    let csr = element(0x30, info + algorithm(11) + element(3, Data([0]) + signature))
    let body = csr.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
    let pem = "-----BEGIN CERTIFICATE REQUEST-----\n" + body + "\n-----END CERTIFICATE REQUEST-----\n"
    return Self(pem: Data(pem.utf8), publicKey: publicKey, sealed: sealed)
  }
}
