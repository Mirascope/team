import CryptoKit
import Foundation
import Security

struct HubError: LocalizedError {
  let message: String
  var status = 0
  init(_ message: String, _ status: Int = 0) {
    self.message = message
    self.status = status
  }
  var errorDescription: String? { message }
}

// Credentials can only be sent to the GitHub API. Never follow redirects with a bearer token.
private final class NoHubRedirect: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) { completionHandler(nil) }
}
@MainActor struct HubHTTP {
  typealias Send = (URLRequest) async throws -> (Data, Int)
  let send: Send
  init(send: Send? = nil) {
    self.send =
      send ?? { request in
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        let session = URLSession(
          configuration: config, delegate: NoHubRedirect(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (body, response) = try await session.data(for: request)
        return (body, (response as? HTTPURLResponse)?.statusCode ?? 0)
      }
  }
  func call<T: Decodable>(
    _ path: String, token: String? = nil, method: String = "GET",
    body: [String: Any]? = nil
  ) async throws -> T {
    try Task.checkCancellation()
    guard let url = URL(string: "https://api.github.com/" + path), url.host == "api.github.com"
    else { throw HubError("Invalid GitHub destination.") }
    var req = URLRequest(url: url, timeoutInterval: 35)
    req.httpMethod = method
    req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
    req.setValue("Mirascope-Duo", forHTTPHeaderField: "User-Agent")
    if let token { req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
    if let body {
      req.httpBody = try JSONSerialization.data(withJSONObject: body)
      req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    }
    let data: Data
    let status: Int
    do { (data, status) = try await send(req) } catch is URLError {
      try Task.checkCancellation()
      throw HubError("GitHub couldn’t be reached. Check the repository before retrying a write.")
    }
    try Task.checkCancellation()
    guard (200...299).contains(status) else {
      let reason: String
      switch status {
      case 401: reason = "GitHub rejected the credential. Check the app key and the Duo’s clock."
      case 403:
        reason =
          "GitHub denied access. Check installation permissions, branch rules and rate limits."
      case 404:
        reason = "GitHub couldn’t find this resource. Check Mira’s installation on Mirascope/team."
      case 405, 409, 422:
        reason =
          "GitHub declined the change. Refresh and review the branch, conflicts and required checks."
      case 429: reason = "GitHub rate limit reached. Try again later."
      default: reason = "GitHub is unavailable. Check the repository before retrying a write."
      }
      throw HubError(reason, status)
    }
    do { return try JSONDecoder().decode(T.self, from: data) } catch {
      throw HubError("GitHub returned an unexpected response. Refresh before retrying.")
    }
  }
}

/// Stored only in the app's device-bound Keychain. JWTs and installation tokens are transient.
struct MiraIdentity: Codable {
  let id: Int
  let slug: String
  let pem: String
  struct Owner: Codable { let login: String }
  let owner: Owner
  var installURL: URL { URL(string: "https://github.com/apps/" + slug + "/installations/new")! }
  func jwt(now: Date = Date()) throws -> String {
    func encoded(_ data: Data) -> String {
      data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    let seconds = Int(now.timeIntervalSince1970)
    let header = encoded(Data(#"{"alg":"RS256","typ":"JWT"}"#.utf8))
    let claims = encoded(
      try JSONSerialization.data(withJSONObject: [
        "iat": seconds - 60, "exp": seconds + 480, "iss": id,
      ]))
    let message = header + "." + claims
    let raw = pem.split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("---") }.joined()
    let attrs =
      [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPrivate]
      as CFDictionary
    guard let data = Data(base64Encoded: raw),
      let key = SecKeyCreateWithData(data as CFData, attrs, nil),
      let signature = SecKeyCreateSignature(
        key, .rsaSignatureMessagePKCS1v15SHA256, Data(message.utf8) as CFData, nil)
    else { throw HubError("The GitHub App key couldn’t sign a request.") }
    return message + "." + encoded(signature as Data)
  }
  @MainActor static func exchange(code: String, http: HubHTTP) async throws -> MiraIdentity {
    guard code.range(of: "^[A-Za-z0-9_-]{6,256}$", options: .regularExpression) != nil else {
      throw HubError("Invalid GitHub registration response.")
    }
    let identity: MiraIdentity = try await http.call(
      "app-manifests/" + code + "/conversions", method: "POST")
    guard identity.owner.login.lowercased() == "mirascope", identity.id > 0,
      identity.slug.range(of: "^[a-zA-Z0-9-]+$", options: .regularExpression) != nil
    else {
      throw HubError("Expected a private GitHub App owned by Mirascope.")
    }
    _ = try identity.jwt()
    return identity
  }
  @MainActor func connect(http: HubHTTP) async throws -> MiraHub {
    struct Installation: Decodable {
      let id: Int
      let app_id: Int
      let repository_selection: String
      let account: Owner
    }
    struct Authorization: Decodable {
      let token: String
      let permissions: [String: String]
    }
    let proof = try jwt()
    let install: Installation = try await http.call(
      "repos/Mirascope/team/installation", token: proof)
    guard install.app_id == id, install.account.login.lowercased() == "mirascope",
      install.repository_selection == "selected"
    else {
      throw HubError("Install Mira on selected repositories and choose only Mirascope/team.")
    }
    let scope = ["contents": "write", "pull_requests": "write"]
    let grant: Authorization = try await http.call(
      "app/installations/\(install.id)/access_tokens",
      token: proof, method: "POST", body: ["repositories": ["team"], "permissions": scope])
    guard scope.allSatisfy({ grant.permissions[$0.key] == $0.value }) else {
      throw HubError("Mira needs Contents and Pull requests access.")
    }
    return MiraHub(http: http, token: grant.token)
  }
}

struct HubFile: Codable, Identifiable, Equatable {
  let path: String
  let sha: String
  let mode: String
  let type: String
  let size: Int?
  var id: String { path }
  var editable: Bool {
    type == "blob" && ["100644", "100755"].contains(mode) && (size ?? 0) <= 256 * 1024
      && HubDraft.safe(path)
  }
}
struct HubDraft: Codable, Equatable {
  let base: String
  let tree: String
  let files: [HubFile]
  var edits: [String: String] = [:]
  var branch = "codex/duo-" + UUID().uuidString.lowercased()
  var pendingTitle: String?
  var status: String {
    let changed = edits.keys.sorted().map { "M " + $0 }.joined(separator: "\n")
    return "Mirascope/team · main @ " + String(base.prefix(8)) + " · \(edits.count) staged\n"
      + changed + "\n" + files.filter(\.editable).map(\.path).joined(separator: "\n")
  }
  static func safe(_ path: String) -> Bool {
    let parts = path.split(separator: "/", omittingEmptySubsequences: false)
    return path.utf8.count <= 240 && !parts.isEmpty
      && parts.allSatisfy {
        !$0.isEmpty && !$0.hasPrefix(".")
          && $0.range(of: "^[A-Za-z0-9_+ -][A-Za-z0-9_.+ -]*$", options: .regularExpression) != nil
      }
      && [
        "swift", "md", "py", "ts", "js", "mjs", "cjs", "rs", "sh", "json", "jsonc", "toml", "txt",
        "css", "html", "sql", "h", "pbxproj", "svg",
      ].contains((path as NSString).pathExtension.lowercased())
  }
  mutating func stage(_ path: String, _ text: String) throws {
    guard pendingTitle == nil, Self.safe(path), text.utf8.count <= 131072, !text.contains("\0"),
      !files.contains(where: { $0.path.hasPrefix(path + "/") || path.hasPrefix($0.path + "/") }),
      !edits.keys.contains(where: { $0.hasPrefix(path + "/") || path.hasPrefix($0 + "/") }),
      files.first(where: { $0.path == path })?.editable != false,
      edits.count < 16 || edits[path] != nil
    else {
      throw HubError(
        "Choose an editable project file up to 128 KB. Finish any pending publication first.")
    }
    if let file = files.first(where: { $0.path == path }), Self.matchesBlob(Data(text.utf8), id: file.sha)
    {
      edits[path] = nil
    } else {
      edits[path] = text
    }
  }
  // Git hashes the full object, including the type, byte count and NUL terminator.
  static func matchesBlob(_ data: Data, id: String) -> Bool {
    let object = Data("blob \(data.count)\0".utf8) + data
    let digest: Data
    switch id.utf8.count {
    case 40: digest = Data(Insecure.SHA1.hash(data: object))
    case 64: digest = Data(SHA256.hash(data: object))
    default: return false
    }
    return digest.map { String(format: "%02x", $0) }.joined() == id
  }
  var review: String {
    edits.keys.sorted().map { "\($0)\n\n" + (edits[$0] ?? "") }.joined(separator: "\n\n———\n\n")
  }
}
struct HubPull: Decodable, Identifiable {
  struct Ref: Decodable {
    let sha: String
    let ref: String
  }
  let number: Int
  let title: String
  let head: Ref
  let base: Ref
  let state: String
  let draft: Bool
  var id: Int { number }
  var url: URL { URL(string: "https://github.com/Mirascope/team/pull/\(number)")! }
}
struct HubReview {
  let pull: HubPull
  let changes: String
  var description: String {
    "#\(pull.number) · \(pull.title)\n\(pull.head.ref) → main\n\(pull.head.sha)\n\n" + changes
  }
}

@MainActor struct MiraHub {
  let http: HubHTTP
  let token: String
  private struct ObjectID: Decodable { let sha: String }
  private struct Commit: Decodable {
    struct Details: Decodable { let tree: ObjectID }
    let sha: String
    let commit: Details
    let parents: [ObjectID]
  }
  private func get<T: Decodable>(_ path: String) async throws -> T {
    try await http.call("repos/Mirascope/team/" + path, token: token)
  }
  func checkout() async throws -> HubDraft {
    struct Tree: Decodable {
      let sha: String
      let truncated: Bool
      let tree: [HubFile]
    }
    let head: Commit = try await get("commits/main")
    let tree: Tree = try await get("git/trees/" + head.commit.tree.sha + "?recursive=1")
    guard !tree.truncated, tree.sha == head.commit.tree.sha else {
      throw HubError("GitHub returned an incomplete source tree.")
    }
    return HubDraft(base: head.sha, tree: tree.sha, files: tree.tree.filter { $0.type != "tree" })
  }
  func read(_ file: HubFile) async throws -> String {
    struct Blob: Decodable {
      let encoding: String
      let content: String
      let sha: String
    }
    guard file.editable else { throw HubError("Unsupported file or size.") }
    let blob: Blob = try await get("git/blobs/" + file.sha)
    guard blob.encoding == "base64", blob.sha == file.sha,
      let bytes = Data(base64Encoded: blob.content, options: .ignoreUnknownCharacters),
      HubDraft.matchesBlob(bytes, id: file.sha), let text = String(data: bytes, encoding: .utf8)
    else { throw HubError("The file failed Git verification.") }
    return text
  }
  func pulls() async throws -> [HubPull] {
    try await get("pulls?base=main&state=open&per_page=100")
  }
  func publish(_ draft: HubDraft) async throws -> HubPull {
    guard let title = draft.pendingTitle, !title.isEmpty, title.count <= 160, !draft.edits.isEmpty,
      draft.branch.hasPrefix("codex/duo-"), draft.edits.keys.allSatisfy(HubDraft.safe)
    else { throw HubError("Review the staged files first.") }
    let entries = draft.edits.keys.sorted().map { path in
      [
        "path": path, "type": "blob",
        "mode": draft.files.first(where: { $0.path == path })?.mode ?? "100644",
        "content": draft.edits[path]!,
      ]
    }
    let root = "repos/Mirascope/team/"
    // Recreating an identical tree is idempotent. Never force-update or overwrite a branch.
    let tree: ObjectID = try await http.call(
      root + "git/trees", token: token, method: "POST",
      body: ["base_tree": draft.tree, "tree": entries])
    let existing: Commit?
    do { existing = try await get("commits/" + draft.branch) } catch let e as HubError
      where e.status == 404 || e.status == 422
    { existing = nil }
    let sha: String
    if let existing {
      guard existing.commit.tree.sha == tree.sha, existing.parents.map(\.sha) == [draft.base]
      else { throw HubError("The remote branch changed. Review it on GitHub.") }
      sha = existing.sha
    } else {
      let commit: ObjectID = try await http.call(
        root + "git/commits", token: token, method: "POST",
        body: ["message": title, "parents": [draft.base], "tree": tree.sha])
      sha = commit.sha
      struct Ref: Decodable { let object: ObjectID }
      let created: Ref = try await http.call(
        root + "git/refs", token: token, method: "POST",
        body: ["ref": "refs/heads/" + draft.branch, "sha": sha])
      guard created.object.sha == sha else { throw HubError("Unexpected GitHub branch head.") }
    }
    let prior: [HubPull] = try await get(
      "pulls?state=all&head=Mirascope:" + draft.branch + "&base=main")
    let pr: HubPull
    if let first = prior.first {
      pr = first
    } else {
      pr = try await http.call(
        root + "pulls", token: token, method: "POST",
        body: ["head": draft.branch, "base": "main", "title": title])
    }
    guard pr.head.sha == sha, pr.base.ref == "main" else {
      throw HubError("The pull request changed. Review it on GitHub.")
    }
    return pr
  }
  func review(_ number: Int) async throws -> HubReview {
    struct File: Decodable {
      let filename: String
      let status: String
      let patch: String?
    }
    guard number > 0 else { throw HubError("Invalid pull request.") }
    let pr: HubPull = try await get("pulls/\(number)")
    guard pr.state == "open", !pr.draft, pr.base.ref == "main" else {
      throw HubError("Choose an open, ready pull request targeting main.")
    }
    let files: [File] = try await get("pulls/\(number)/files?per_page=100")
    guard !files.isEmpty, files.count < 100, files.allSatisfy({ $0.patch != nil }) else {
      throw HubError("Review binary or large changes directly on GitHub.")
    }
    let current: HubPull = try await get("pulls/\(number)")
    guard current.head.sha == pr.head.sha, current.base.sha == pr.base.sha,
      current.base.ref == "main"
    else { throw HubError("The pull request changed. Review again.") }
    return HubReview(
      pull: pr,
      changes: files.map { $0.status + " · " + $0.filename + "\n" + ($0.patch ?? "") }.joined(
        separator: "\n\n"))
  }
  func merge(_ review: HubReview) async throws -> String {
    struct Result: Decodable {
      let merged: Bool
      let sha: String?
    }
    let pr = review.pull
    let current: HubPull = try await get("pulls/\(pr.number)")
    guard current.state == "open", !current.draft, current.base.ref == "main",
      current.base.sha == pr.base.sha, current.head.sha == pr.head.sha
    else { throw HubError("The reviewed branch changed. Review again.") }
    let result: Result = try await http.call(
      "repos/Mirascope/team/pulls/\(pr.number)/merge", token: token, method: "PUT",
      body: ["sha": pr.head.sha, "merge_method": "merge"])
    guard result.merged, let sha = result.sha else {
      throw HubError("Merge not confirmed. Check GitHub before retrying.")
    }
    return sha
  }
}
