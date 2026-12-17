import AuthenticationServices
import CryptoKit
import Foundation
import Network
import Security
import UIKit

struct Plan: Codable {
  var access: String
  var refresh: String
  var expires: Date
  let client: String
  let subject: String
  let identity: String
}
extension Data {
  fileprivate var base64url: String {
    base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(
      of: "/", with: "_"
    ).replacingOccurrences(of: "=", with: "")
  }
  fileprivate init?(base64url: String) {
    let s = base64url.replacingOccurrences(of: "-", with: "+").replacingOccurrences(
      of: "_", with: "/")
    self.init(base64Encoded: s + String(repeating: "=", count: (4 - s.count % 4) % 4))
  }
}
@MainActor final class OAuth: NSObject, ASWebAuthenticationPresentationContextProviding {
  private static let issuer = "https://auth.openai.com"
  private static let resource = "https://api.openai.com/v1"
  private let state = UUID().uuidString
  private let nonce = UUID().uuidString
  private let verifier = UUID().uuidString + UUID().uuidString
  private var listener: NWListener?
  private var browser: ASWebAuthenticationSession?
  private var completion: CheckedContinuation<URL, Error>?
  private var timeout: Task<Void, Never>?
  private var redirect = ""
  private var registeringMira = false
  static func registerMira() async throws -> MiraIdentity {
    let auth = OAuth()
    auth.registeringMira = true
    let result = try await auth.authorize("", [:])
    guard let code = auth.field("code", result) else {
      throw Notice("GitHub registration cancelled.")
    }
    return try await MiraIdentity.exchange(code: code, http: HubHTTP())
  }
  private func registrationForm() throws -> Data {
    let manifest: [String: Any] = [
      "name": "Mirascope Mira " + String(nonce.prefix(8)),
      "url": "https://github.com/Mirascope/team", "public": false,
      "redirect_url": redirect, "hook_attributes": ["active": false],
      "default_permissions": ["contents": "write", "pull_requests": "write"],
      "default_events": [], "request_oauth_on_install": false,
    ]
    let json = String(decoding: try JSONSerialization.data(withJSONObject: manifest), as: UTF8.self)
      .replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "'", with: "&#39;")
    let html = """
      <!doctype html><meta name="viewport" content="width=device-width, initial-scale=1">
      <title>Mira on GitHub</title>
      <style>body{font:18px/1.45 system-ui;color:#302d49;background:#f7f7f7;margin:14vh auto;padding:24px;max-width:460px}button{background:#5652cd;border:0;color:white;border-radius:30px;padding:14px 23px;font:inherit}</style>
      <h2>Create Mira’s GitHub identity</h2>
      <p>Register a private GitHub App for Mirascope. It requests read and write access to repository contents and pull requests.</p>
      <p>After registration, install it only on <strong>Mirascope/team</strong>. Its key stays in this Duo’s Keychain.</p>
      <form method="post" action="https://github.com/organizations/Mirascope/settings/apps/new?state=\(state)">
      <input type="hidden" name="manifest" value='\(json)'><button>Continue to GitHub</button></form>
      """
    return Data(
      ("HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nContent-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; form-action https://github.com; frame-ancestors 'none'\r\nConnection: close\r\n\r\n"
        + html).utf8)
  }
  func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
    UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first!
  }
  private static func form(_ parameters: [String: String]) -> String {
    let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
    return parameters.map {
      $0.key + "=" + $0.value.addingPercentEncoding(withAllowedCharacters: allowed)!
    }.joined(separator: "&")
  }
  private func finish(_ result: Result<URL, Error>) {
    guard let completion else { return }
    self.completion = nil
    browser?.cancel()
    browser = nil
    listener?.cancel()
    listener = nil
    timeout?.cancel()
    completion.resume(with: result)
  }
  private func receive(_ connection: NWConnection, previous: Data = Data()) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) {
      [weak self] data, _, done, _ in
      Task { @MainActor in
        guard let self, let data, previous.count + data.count <= 16384 else {
          connection.cancel()
          return
        }
        let bytes = previous + data
        let head = String(decoding: bytes, as: UTF8.self)
        guard head.contains("\r\n\r\n") else {
          if done { connection.cancel() } else { self.receive(connection, previous: bytes) }
          return
        }
        let fields = head.prefix(while: { $0 != "\r" }).split(separator: " ")
        if self.registeringMira, fields.count >= 3, fields[0] == "GET",
          fields[1] == "/register/" + self.nonce, let form = try? self.registrationForm()
        {
          connection.send(content: form, completion: .contentProcessed { _ in connection.cancel() })
          return
        }
        guard fields.count >= 3, fields[0] == "GET", fields[1].hasPrefix("/auth/callback?"),
          let url = URL(
            string: self.redirect + String(fields[1].dropFirst("/auth/callback".count))),
          self.field("state", url) == self.state
        else {
          connection.cancel()
          return
        }
        let response =
          "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nCache-Control: no-store\r\nConnection: close\r\n\r\nReturn to Mirascope."
        connection.send(
          content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
        self.finish(.success(url))
      }
    }
  }
  private func field(_ key: String, _ url: URL) -> String? {
    let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.filter {
      $0.name == key
    }
    return items?.count == 1 ? items?.first?.value : nil
  }
  private func show(_ endpoint: String, _ settings: [String: String], scheme: String?) {
    var params = settings
    params["redirect_uri"] = redirect
    params["state"] = state
    params["nonce"] = nonce
    params["code_challenge_method"] = "S256"
    params["response_type"] = "code"
    params["code_challenge"] = Data(SHA256.hash(data: Data(verifier.utf8))).base64url
    let url =
      registeringMira
      ? URL(
        string: redirect.replacingOccurrences(of: "/auth/callback", with: "/register/" + nonce))!
      : URL(string: endpoint + "?" + Self.form(params))!
    let auth = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) {
      [weak self] url, _ in
      Task { @MainActor in
        if let url, self?.field("state", url) == self?.state {
          self?.finish(.success(url))
        } else {
          self?.finish(.failure(Notice("Sign-in cancelled.")))
        }
      }
    }
    browser = auth
    auth.presentationContextProvider = self
    if !auth.start() { finish(.failure(Notice("Sign-in couldn’t open."))) }
  }
  private func authorize(_ endpoint: String, _ params: [String: String], scheme: String? = nil)
    async throws -> URL
  {
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        completion = continuation
        timeout = Task { [weak self] in
          do { try await Task.sleep(for: .seconds(300)) } catch { return }
          self?.finish(.failure(Notice("Sign-in timed out.")))
        }
        if let scheme {
          redirect = scheme + ":/oauthredirect"
          show(endpoint, params, scheme: scheme)
          return
        }
        do {
          let tcp = NWParameters.tcp
          tcp.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
          let listener = try NWListener(using: tcp)
          self.listener = listener
          listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in
              connection.start(queue: .main)
              self?.receive(connection)
            }
          }
          listener.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
              guard let self, self.completion != nil else { return }
              if case .ready = state, let port = self.listener?.port {
                self.redirect = "http://127.0.0.1:\(port.rawValue)/auth/callback"
                self.show(endpoint, params, scheme: nil)
              } else if case .failed = state {
                self.finish(.failure(Notice("Couldn’t start the local sign-in listener.")))
              }
            }
          }
          listener.start(queue: .main)
        } catch { finish(.failure(error)) }
      }
    } onCancel: {
      Task { @MainActor in self.finish(.failure(CancellationError())) }
    }
  }
  private struct Tokens: Decodable {
    let id_token: String?
    let access_token: String
    let expires_in: Int
    let scope: String?
    let refresh_token: String?
  }
  private static func exchange(_ endpoint: String, _ fields: [String: String]) async throws
    -> Tokens
  {
    var req = URLRequest(url: URL(string: endpoint)!)
    req.httpMethod = "POST"
    req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    req.httpBody = Data(form(fields).utf8)
    let (data, response) = try await URLSession.shared.data(for: req)
    guard (response as? HTTPURLResponse)?.statusCode == 200 else {
      throw Notice("Sign in again to authorize this device.")
    }
    return try JSONDecoder().decode(Tokens.self, from: data)
  }
  static func google(_ client: String) async throws -> String {
    let auth = OAuth()
    let scheme = client.split(separator: ".").reversed().joined(separator: ".")
    let callback = try await auth.authorize(
      "https://accounts.google.com/o/oauth2/v2/auth",
      ["client_id": client, "scope": "openid email profile", "hd": "mirascope.com"], scheme: scheme)
    guard callback.scheme == scheme, callback.path == "/oauthredirect",
      let code = auth.field("code", callback)
    else { throw Notice("Google sign-in was not completed.") }
    let result = try await exchange(
      "https://oauth2.googleapis.com/token",
      [
        "code": code, "client_id": client, "redirect_uri": auth.redirect,
        "grant_type": "authorization_code", "code_verifier": auth.verifier,
      ])
    guard let id = result.id_token else { throw Notice("Missing Google identity.") }
    return id
  }
  static func openAI() async throws -> Plan {
    let auth = OAuth()
    let key = "host-id"
    let host =
      PrivateStore.read(key).map { String(decoding: $0, as: UTF8.self) } ?? "urn:uuid:"
      + UUID().uuidString.lowercased()
    try PrivateStore.save(Data(host.utf8), key)
    let callback = try await auth.authorize(
      issuer + "/api/accounts/authorize",
      [
        "client_id": "dynamic_agent_client", "agent_name_hint": "Mirascope",
        "ext_agent_host_id": host,
        "scope": "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct",
        "resource": resource,
      ])
    guard let code = auth.field("code", callback), let client = auth.field("client_id", callback),
      client.hasPrefix("oaiapp_")
    else { throw Notice("ChatGPT registration was not completed.") }
    let t = try await exchange(
      issuer + "/api/accounts/oauth/token",
      [
        "code": code, "client_id": client, "redirect_uri": auth.redirect,
        "grant_type": "authorization_code", "code_verifier": auth.verifier, "resource": resource,
      ])
    guard let identity = t.id_token, let refresh = t.refresh_token,
      t.scope?.split(separator: " ").contains("chatgpt.tokens.use.direct") == true
    else { throw Notice("ChatGPT plan access was not granted.") }
    let subject = try await verify(identity, client, auth.nonce)
    return Plan(
      access: t.access_token, refresh: refresh,
      expires: Date().addingTimeInterval(Double(t.expires_in)), client: client, subject: subject,
      identity: identity)
  }
  static func renew(_ plan: Plan) async throws -> Plan {
    let t = try await exchange(
      issuer + "/api/accounts/oauth/token",
      [
        "client_id": plan.client, "refresh_token": plan.refresh, "grant_type": "refresh_token",
        "resource": resource,
      ])
    if let scope = t.scope, !scope.split(separator: " ").contains("chatgpt.tokens.use.direct") {
      throw Notice("Reconnect ChatGPT to grant plan access.")
    }
    var result = plan
    result.access = t.access_token
    result.refresh = t.refresh_token ?? plan.refresh
    result.expires = Date().addingTimeInterval(Double(t.expires_in))
    return result
  }
  private struct Discovery: Decodable {
    let issuer: String
    let jwks_uri: URL
    let revocation_endpoint: URL?
  }
  private static func discovery() async throws -> Discovery {
    let (data, _) = try await URLSession.shared.data(
      from: URL(string: issuer + "/.well-known/openid-configuration")!)
    let doc = try JSONDecoder().decode(Discovery.self, from: data)
    guard doc.issuer == issuer, doc.jwks_uri.scheme == "https" else {
      throw Notice("Invalid sign-in provider.")
    }
    return doc
  }
  static func revoke(_ plan: Plan) async {
    guard let url = try? await discovery().revocation_endpoint, url.scheme == "https" else {
      return
    }
    var req = URLRequest(url: url)
    req.httpMethod = "POST"
    req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    req.httpBody = Data(
      form(["token": plan.refresh, "token_type_hint": "refresh_token", "client_id": plan.client])
        .utf8)
    _ = try? await URLSession.shared.data(for: req)
  }
  private static func verify(_ token: String, _ client: String, _ nonce: String) async throws
    -> String
  {
    let parts = token.split(separator: ".").map(String.init)
    let failure = Notice("Couldn’t verify ChatGPT identity.")
    guard parts.count == 3, let head = Data(base64url: parts[0]),
      let body = Data(base64url: parts[1]), let sig = Data(base64url: parts[2]),
      let header = try JSONSerialization.jsonObject(with: head) as? [String: Any],
      header["alg"] as? String == "RS256", let kid = header["kid"] as? String
    else { throw failure }
    let doc = try await discovery()
    let (keys, _) = try await URLSession.shared.data(from: doc.jwks_uri)
    guard let set = try JSONSerialization.jsonObject(with: keys) as? [String: Any],
      let list = set["keys"] as? [[String: Any]],
      let jwk = list.first(where: { $0["kid"] as? String == kid && $0["kty"] as? String == "RSA" }),
      let n = jwk["n"] as? String, let e = jwk["e"] as? String,
      let modulus = Data(base64url: n), let exponent = Data(base64url: e), modulus.count >= 256,
      modulus.count <= 1024, exponent.count <= 8
    else { throw failure }
    func der(_ tag: UInt8, _ bytes: Data) -> Data {
      let b: Data = tag == 2 && (bytes.first ?? 0) >= 128 ? Data([0]) + bytes : bytes
      let count = b.count
      let size: [UInt8] =
        count < 128
        ? [UInt8(count)]
        : count < 256 ? [129, UInt8(count)] : [130, UInt8(count >> 8), UInt8(count & 255)]
      return Data([tag] + size) + b
    }
    let raw = der(48, der(2, modulus) + der(2, exponent))
    let attrs =
      [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic]
      as CFDictionary
    guard let key = SecKeyCreateWithData(raw as CFData, attrs, nil),
      SecKeyVerifySignature(
        key, .rsaSignatureMessagePKCS1v15SHA256, Data((parts[0] + "." + parts[1]).utf8) as CFData,
        sig as CFData, nil),
      let claims = try JSONSerialization.jsonObject(with: body) as? [String: Any],
      claims["nonce"] as? String == nonce, claims["iss"] as? String == issuer,
      claims["aud"] as? String == client || (claims["aud"] as? [String])?.contains(client) == true,
      let exp = claims["exp"] as? Double, exp > Date().timeIntervalSince1970,
      let sub = claims["sub"] as? String
    else { throw failure }
    return sub
  }
}
