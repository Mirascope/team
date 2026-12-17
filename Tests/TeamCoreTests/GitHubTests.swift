import Security
import XCTest

@testable import TeamCore

final class GitHubTests: XCTestCase {
  @MainActor func testDeviceIdentityAndScope() async throws {
    let attrs =
      [kSecAttrKeyType as String: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits as String: 2048]
      as CFDictionary
    let key = try XCTUnwrap(SecKeyCreateRandomKey(attrs, nil))
    let pem = (try XCTUnwrap(SecKeyCopyExternalRepresentation(key, nil)) as Data)
      .base64EncodedString()
    var calls = 0
    let transport = HubHTTP { request in
      calls += 1
      XCTAssertEqual(request.url?.host, "api.github.com")
      let bearer = request.value(forHTTPHeaderField: "Authorization")
      switch request.url?.path {
      case "/app-manifests/registration-code/conversions":
        XCTAssertNil(bearer)
        XCTAssertEqual(request.httpMethod, "POST")
        return (
          try JSONSerialization.data(withJSONObject: [
            "id": 123, "slug": "mira", "pem": pem, "owner": ["login": "Mirascope"],
          ]), 201
        )
      case "/repos/Mirascope/team/installation":
        let jwt = try XCTUnwrap(bearer).dropFirst(7).split(separator: ".")
        XCTAssertEqual(jwt.count, 3)
        let message = Data(jwt.prefix(2).joined(separator: ".").utf8)
        let raw = jwt[2].replacingOccurrences(of: "-", with: "+").replacingOccurrences(
          of: "_", with: "/")
        let sig = try XCTUnwrap(Data(base64Encoded: raw + "=="))
        XCTAssertTrue(
          SecKeyVerifySignature(
            try XCTUnwrap(SecKeyCopyPublicKey(key)), .rsaSignatureMessagePKCS1v15SHA256,
            message as CFData, sig as CFData, nil))
        return (
          Data(
            #"{"id":19,"app_id":123,"repository_selection":"selected","account":{"login":"Mirascope"}}"#
              .utf8), 200
        )
      case "/app/installations/19/access_tokens":
        let body = try XCTUnwrap(
          JSONSerialization.jsonObject(with: try XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(body["repositories"] as? [String], ["team"])
        XCTAssertEqual(
          body["permissions"] as? [String: String], ["contents": "write", "pull_requests": "write"])
        return (
          Data(
            #"{"token":"transient","permissions":{"contents":"write","pull_requests":"write"}}"#
              .utf8), 201
        )
      default:
        XCTAssertEqual(bearer, "Bearer transient")
        XCTAssertEqual(request.url?.path, "/repos/Mirascope/team/pulls")
        return (Data("[]".utf8), 200)
      }
    }
    let identity = try await MiraIdentity.exchange(code: "registration-code", http: transport)
    let client = try await identity.connect(http: transport)
    _ = try await client.pulls()
    XCTAssertEqual(calls, 4)
    let broad = HubHTTP { _ in
      (
        Data(
          #"{"id":19,"app_id":123,"repository_selection":"all","account":{"login":"Mirascope"}}"#
            .utf8), 200
      )
    }
    do {
      _ = try await identity.connect(http: broad)
      XCTFail("Broad installation")
    } catch is HubError {}
  }

  @MainActor func testPinnedBlobAndStage() async throws {
    let source = Data("hello\n".utf8)
    // Independent git hash-object fixtures for the same six bytes.
    let sha = "2cf8d83d9ee29543b34a87727421fdecb7e3f3a183d337639025de576db9ebb4"
    let legacy = "ce013625030ba8dba906f756967f9e9ca394464a"
    XCTAssertTrue(HubDraft.matchesBlob(source, id: legacy))
    XCTAssertTrue(HubDraft.matchesBlob(source, id: sha))
    XCTAssertFalse(HubDraft.matchesBlob(Data(), id: legacy))
    XCTAssertFalse(HubDraft.matchesBlob(source, id: String(sha.prefix(32))))
    XCTAssertFalse(HubDraft.matchesBlob(source, id: String(sha.prefix(40))))
    var body = source
    let hub = MiraHub(
      http: HubHTTP { req in
        XCTAssertEqual(req.httpMethod, "GET")
        let result: [String: Any]
        switch req.url?.lastPathComponent {
        case "main": result = ["sha": "base", "parents": [], "commit": ["tree": ["sha": "tree"]]]
        case "tree":
          result = [
            "sha": "tree", "truncated": false,
            "tree": [
              ["type": "blob", "path": "Team/File.swift", "sha": sha, "mode": "100644", "size": 6]
            ],
          ]
        default: result = ["sha": sha, "encoding": "base64", "content": body.base64EncodedString()]
        }
        return (try JSONSerialization.data(withJSONObject: result), 200)
      }, token: "fixture")
    var draft = try await hub.checkout()
    let file = try XCTUnwrap(draft.files.first)
    let value = try await hub.read(file)
    XCTAssertEqual(value, "hello\n")
    body = Data("changed".utf8)
    do {
      _ = try await hub.read(file)
      XCTFail("Tampered content")
    } catch is HubError {}
    for invalid in [
      "../a.md", ".github/workflows/a.js", "x/.env", "/a.md", "x/a.pem", "a//b.py",
      "Team/File.swift/child.md",
    ] {
      XCTAssertThrowsError(try draft.stage(invalid, "test"))
    }
    try draft.stage(file.path, "new")
    XCTAssertEqual(draft.edits[file.path], "new")
    try draft.stage(file.path, value)
    XCTAssertTrue(draft.edits.isEmpty)
    draft.pendingTitle = "In flight"
    XCTAssertThrowsError(try draft.stage(file.path, "edited"))
  }

  @MainActor func testPublishRetryAndMergePrecondition() async throws {
    let file = HubFile(path: "Scripts/start.sh", sha: "old", mode: "100755", type: "blob", size: 22)
    var draft = HubDraft(base: "base", tree: "root", files: [file])
    try draft.stage(file.path, "echo test")
    draft.pendingTitle = "Change"
    let branch = draft.branch
    var hasBranch = false
    var hasPull = false
    var head = "proposed"
    var merges = 0
    let hub = MiraHub(
      http: HubHTTP { req in
        let path = try XCTUnwrap(req.url).path.replacingOccurrences(
          of: "/repos/Mirascope/team/", with: "")
        let method = try XCTUnwrap(req.httpMethod)
        let body =
          try JSONSerialization.jsonObject(with: req.httpBody ?? Data("{}".utf8)) as? [String: Any]
        let pull: [String: Any] = [
          "number": 4, "title": "Change", "state": "open", "draft": false,
          "head": ["sha": head, "ref": branch], "base": ["ref": "main", "sha": "base"],
        ]
        let result: Any
        switch (method, path) {
        case ("POST", "git/trees"):
          XCTAssertEqual(body?["base_tree"] as? String, "root")
          XCTAssertEqual((body?["tree"] as? [[String: String]])?.first?["mode"], "100755")
          result = ["sha": "newtree"]
        case ("GET", "commits/" + branch):
          if !hasBranch { return (Data(), 422) }
          result = [
            "sha": "proposed", "commit": ["tree": ["sha": "newtree"]], "parents": [["sha": "base"]],
          ]
        case ("POST", "git/commits"):
          XCTAssertFalse(hasBranch)
          result = ["sha": "proposed"]
        case ("POST", "git/refs"):
          XCTAssertFalse(hasBranch)
          XCTAssertEqual(body?["ref"] as? String, "refs/heads/" + branch)
          hasBranch = true
          result = ["object": ["sha": "proposed"]]
        case ("GET", "pulls"): result = hasPull ? [pull] : []
        case ("POST", "pulls"):
          XCTAssertFalse(hasPull)
          XCTAssertEqual(body?["base"] as? String, "main")
          hasPull = true
          result = pull
        case ("GET", "pulls/4"): result = pull
        case ("GET", "pulls/4/files"):
          result = [["filename": file.path, "status": "modified", "patch": "+echo test"]]
        case ("PUT", "pulls/4/merge"):
          merges += 1
          XCTAssertEqual(body?["sha"] as? String, "proposed")
          result = ["merged": true, "sha": "done"]
        default:
          XCTFail(path)
          throw HubError("Unhandled operation")
        }
        return (try JSONSerialization.data(withJSONObject: result), 200)
      }, token: "fixture")
    _ = try await hub.publish(draft)
    _ = try await hub.publish(draft)
    let review = try await hub.review(4)
    head = "someone-else"
    do {
      _ = try await hub.merge(review)
      XCTFail("Approval stale")
    } catch is HubError {}
    XCTAssertEqual(merges, 0)
    head = "proposed"
    let sha = try await hub.merge(review)
    XCTAssertEqual(sha, "done")
    XCTAssertEqual(merges, 1)
  }
}
