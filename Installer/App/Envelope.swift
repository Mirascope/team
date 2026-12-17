import Foundation
import Security

enum Envelope {
  enum Failure: Error { case invalidRecipient, encryptionFailed, decryptionFailed }
  private static let algorithm = SecKeyAlgorithm.eciesEncryptionCofactorVariableIVX963SHA256AESGCM

  static func seal(_ data: Data, to publicBytes: Data) throws -> Data {
    let attrs: [CFString: Any] = [
      kSecAttrKeyClass: kSecAttrKeyClassPublic, kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
      kSecAttrKeySizeInBits: 256,
    ]
    guard publicBytes.count == 65, publicBytes.first == 4,
      let recipient = SecKeyCreateWithData(publicBytes as CFData, attrs as CFDictionary, nil),
      SecKeyIsAlgorithmSupported(recipient, .encrypt, algorithm)
    else { throw Failure.invalidRecipient }
    guard let sealed = SecKeyCreateEncryptedData(recipient, algorithm, data as CFData, nil)
    else { throw Failure.encryptionFailed }
    return sealed as Data
  }

  static func open(_ sealed: Data, using privateKey: SecKey) throws -> Data {
    guard let data = SecKeyCreateDecryptedData(privateKey, algorithm, sealed as CFData, nil)
    else { throw Failure.decryptionFailed }
    return data as Data
  }
}
