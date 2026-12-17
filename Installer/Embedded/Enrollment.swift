import CryptoKit
import Foundation
import Security
import SwiftUI
import UniformTypeIdentifiers

enum Enrollment {
  static let account = "development-request-v1"
  static let profileURL = Vault.home.appendingPathComponent("development.mobileprovision")
  static let requestURL = Vault.home.appendingPathComponent("MiraStore.certSigningRequest")

  static func request() throws -> DevelopmentRequest {
    guard let data = Vault.load(account) else { throw Problem("Create a certificate request first.") }
    return try PropertyListDecoder().decode(DevelopmentRequest.self, from: data)
  }

  static func create(_ email: String) throws {
    guard let pub = SecKeyCopyPublicKey(try Vault.wrappingKey(create: true)),
          let bytes = SecKeyCopyExternalRepresentation(pub, nil) as Data?
    else { throw Problem("Cannot access this iPhone’s wrapping key.") }
    let value = try DevelopmentRequest.create(email: email, recipient: bytes)
    // A retry, concurrent tap or temporary keychain failure must never replace an existing key.
    var item = Vault.item(account)
    item[kSecValueData] = try PropertyListEncoder().encode(value)
    item[kSecAttrAccessible] = kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly
    guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else {
      throw Problem("Cannot save a new request. Check for an existing request.")
    }
  }

  static func issuer() throws -> Data {
    try Data(contentsOf: Bundle.main.bundleURL.appendingPathComponent("Issuer.cer"))
  }

  static func certificate(in profile: Data, for request: DevelopmentRequest) throws -> Data {
    let xml: String
    do {
      xml = try profile.withUnsafeBytes {
        try response(team_profile_metadata($0.bindMemory(to: UInt8.self).baseAddress, $0.count))
      }
    } catch { throw Problem("Choose the iOS development provisioning profile from Apple.") }
    guard let info = try PropertyListSerialization.propertyList(
      from: Data(xml.utf8), format: nil) as? [String: Any],
      let expiry = info["ExpirationDate"] as? Date, expiry > Date(),
      info["TeamIdentifier"] as? [String] == [Vault.team],
      let ent = info["Entitlements"] as? [String: Any],
      ent["get-task-allow"] as? Bool == true,
      ent["com.apple.developer.team-identifier"] as? String == Vault.team,
      ent["application-identifier"] as? String == Vault.team + "." + Vault.target,
      let devices = info["ProvisionedDevices"] as? [String],
      let expected = Bundle.main.object(forInfoDictionaryKey: "DevelopmentDeviceDigest") as? String,
      devices.contains(where: {
        SHA256.hash(data: Data($0.uppercased().utf8)).map { String(format: "%02x", $0) }.joined() == expected
      }),
      let certificates = info["DeveloperCertificates"] as? [Data],
      let anchor = SecCertificateCreateWithData(nil, try issuer() as CFData)
    else { throw Problem("Use a current Mirascope development profile for this Duo and " + Vault.target + ".") }
    for data in certificates {
      guard let cert = SecCertificateCreateWithData(nil, data as CFData),
            let pub = SecCertificateCopyKey(cert),
            SecKeyCopyExternalRepresentation(pub, nil) as Data? == request.publicKey else { continue }
      var result: SecTrust?
      guard SecTrustCreateWithCertificates(cert, SecPolicyCreateBasicX509(), &result) == errSecSuccess,
            let trust = result, SecTrustSetAnchorCertificates(trust, [anchor] as CFArray) == errSecSuccess,
            SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
            SecTrustSetNetworkFetchAllowed(trust, false) == errSecSuccess,
            SecTrustEvaluateWithError(trust, nil) else { break }
      return data
    }
    throw Problem("The profile needs the Apple development certificate issued for this iPhone’s request.")
  }

  static func prepare(in folder: URL) throws -> Data {
    let request = try request()
    let profile = try Data(contentsOf: profileURL)
    let cert = try certificate(in: profile, for: request)
    for (file, data) in [("Team.profile", profile), ("Team.cer", cert), ("Issuer.cer", try issuer())] {
      try data.write(to: folder.appendingPathComponent(file), options: [.atomic, .completeFileProtection])
    }
    return request.sealed
  }
}

struct EnrollmentControls: View {
  @Binding var ready: Bool
  @State private var email = ""
  @State private var exporting: URL?
  @State private var importing = false
  @State private var creating = false
  @State private var message = ""

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if let exporting {
        ShareLink("Share certificate request", item: exporting)
        Button(ready ? "Renew development profile" : "Import development profile") { importing = true }
      } else {
        TextField("Apple Developer email", text: $email)
          .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
        Button("Create certificate request on this iPhone") {
          creating = true
          let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
          Task {
            defer { creating = false }
            do {
              try await Task.detached { try Enrollment.create(address) }.value
              refresh()
            } catch { message = error.localizedDescription }
          }
        }.disabled(creating || email.isEmpty)
      }
      if !message.isEmpty { Text(message).font(.footnote).foregroundStyle(.secondary) }
    }
    .buttonStyle(.borderless)
    .onAppear { refresh() }
    .fileImporter(isPresented: $importing, allowedContentTypes: [.item]) { selection in
      do {
        let url = try selection.get()
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let data = try file.read(upToCount: 2_097_153), data.count <= 2_097_152 else {
          throw Problem("Choose an iOS development profile.")
        }
        _ = try Enrollment.certificate(in: data, for: Enrollment.request())
        try data.write(to: Enrollment.profileURL, options: [.atomic, .completeFileProtection])
        refresh()
      } catch { message = error.localizedDescription }
    }
  }
  private func refresh() {
    ready = false
    do {
      let request = try Enrollment.request()
      try request.pem.write(to: Enrollment.requestURL, options: [.atomic, .completeFileProtection])
      exporting = Enrollment.requestURL
      if FileManager.default.fileExists(atPath: Enrollment.profileURL.path) {
        _ = try Enrollment.certificate(in: Data(contentsOf: Enrollment.profileURL), for: request)
        ready = true
        message = "The profile matches this iPhone’s key. iOS verifies the profile at installation."
      } else {
        message = "Use the request for an Apple Development certificate. Include that certificate and this Duo in the Mirascope development profile."
      }
    } catch { message = error.localizedDescription }
  }
}
