import CryptoKit
import Foundation
import Security

struct Problem: LocalizedError {
  let errorDescription: String?
  init(_ text: String) { errorDescription = text }
}

enum Vault {
  static let home = URL.applicationSupportDirectory
  static let id = Bundle.main.bundleIdentifier!
  #if DUO_WORKBENCH
  static let target = CompanionKit.target
  static let label = CompanionKit.title
  #else
  static let target = String(id.dropLast("installer".count)) + "experiment"
  static let label = "Mirascope"
  #endif
  static let team = Bundle.main.object(forInfoDictionaryKey: "SigningTeam") as! String
  static let config = URL.documentsDirectory.appendingPathComponent("TeamLocal.conf")

  static func item(_ name: String) -> [CFString: Any] {
    [
      kSecClass: kSecClassGenericPassword, kSecAttrService: id, kSecAttrAccount: name,
      kSecAttrSynchronizable: false,
    ]
  }
  static func load(_ name: String) -> Data? {
    var query = item(name)
    query[kSecReturnData] = true
    var result: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
    return result as? Data
  }
  static func put(_ name: String, _ value: Data) throws {
    let extra: [CFString: Any] = [
      kSecValueData: value, kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
    ]
    let query = item(name)
    let added = SecItemAdd(query.merging(extra) { _, b in b } as CFDictionary, nil)
    let status =
      added == errSecDuplicateItem
      ? SecItemUpdate(query as CFDictionary, extra as CFDictionary) : added
    guard status == errSecSuccess else { throw Problem("Keychain error \(status)") }
  }

  // The wrapping key never leaves the device. Require local authentication
  // for each use and keep the encrypted identity in a non-syncing Keychain item.
  static func wrappingKey(create: Bool) throws -> SecKey {
    let tag = Data((id + ".wrapping.v1").utf8)
    let query: [CFString: Any] = [
      kSecClass: kSecClassKey, kSecAttrApplicationTag: tag,
      kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecReturnRef: true,
    ]
    var ref: CFTypeRef?
    let result = SecItemCopyMatching(query as CFDictionary, &ref)
    if result == errSecSuccess, let ref { return ref as! SecKey }
    guard result == errSecItemNotFound, create else {
      throw Problem("Device key unavailable (\(result)).")
    }
    var error: Unmanaged<CFError>?
    guard
      let policy = SecAccessControlCreateWithFlags(
        nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly,
        [.privateKeyUsage, .userPresence], &error)
    else { throw Problem("A phone passcode is required.") }
    let privateAttrs: [CFString: Any] = [
      kSecAttrIsPermanent: true, kSecAttrApplicationTag: tag, kSecAttrAccessControl: policy,
    ]
    let options: [CFString: Any] = [
      kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeySizeInBits: 256,
      kSecAttrTokenID: kSecAttrTokenIDSecureEnclave, kSecPrivateKeyAttrs: privateAttrs,
    ]
    guard let key = SecKeyCreateRandomKey(options as CFDictionary, &error) else {
      throw Problem("Secure Enclave unavailable.")
    }
    return key
  }
  static func setup() throws {
    let fm = FileManager.default
    try fm.createDirectory(at: home, withIntermediateDirectories: true)
    var folder = home
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try folder.setResourceValues(values)
    #if !TEAM_EMBEDDED
    guard let pub = SecKeyCopyPublicKey(try wrappingKey(create: true)),
      let bytes = SecKeyCopyExternalRepresentation(pub, nil) as Data?
    else { throw Problem("No public wrapping key.") }
    try bytes.write(
      to: home.appendingPathComponent("recipient.pub"), options: [.atomic, .completeFileProtection])
    let incoming = home.appendingPathComponent("identity.sealed")
    if fm.fileExists(atPath: incoming.path) {
      let box = try Data(contentsOf: incoming)
      guard (513..<10000).contains(box.count) else { throw Problem("Invalid sealed identity.") }
      try put("identity", box)
      try fm.removeItem(at: incoming)
    }
    #endif
  }
  static func sign(_ folder: URL) throws {
    #if TEAM_EMBEDDED
    let sealed = try Enrollment.prepare(in: folder)
    let resources = folder.path
    #else
    guard let sealed = load("identity") else { throw Problem("No signing identity provisioned.") }
    let resources = Bundle.main.bundlePath
    #endif
    let recipient = try wrappingKey(create: false)
    guard var key = try? Envelope.open(sealed, using: recipient) else {
      throw Problem("Signing cancelled or identity unavailable.")
    }
    defer { key.resetBytes(in: 0..<key.count) }
    _ = try key.withUnsafeBytes { raw in
      try response(
        team_sign(
          folder.path, resources, raw.bindMemory(to: UInt8.self).baseAddress,
          raw.count, target, team))
    }
  }
  static func createTunnel() throws {
    let server = Curve25519.KeyAgreement.PrivateKey()
    let client = Curve25519.KeyAgreement.PrivateKey()
    let conf = """
      [Interface]
      PrivateKey = \(client.rawRepresentation.base64EncodedString())
      Address = 10.77.0.2/32
      MTU = 1280

      [Peer]
      PublicKey = \(server.publicKey.rawRepresentation.base64EncodedString())
      AllowedIPs = 10.77.0.1/32
      Endpoint = 127.0.0.1:52183
      PersistentKeepalive = 5
      """
    try put("loopback", server.rawRepresentation + client.publicKey.rawRepresentation)
    try Data(conf.utf8).write(to: config, options: [.atomic, .completeFileProtection])
    var file = config
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try file.setResourceValues(values)
  }
}

func response(_ raw: UnsafeMutablePointer<CChar>?) throws -> String {
  guard let raw else { throw Problem("Missing native result.") }
  defer { team_free(raw) }
  let value = String(cString: raw)
  if value.hasPrefix("Error: ") { throw Problem(String(value.dropFirst(7).prefix(420))) }
  return value
}
