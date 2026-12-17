import Foundation
import Testing
@testable import TeamRevision

struct RevisionTests {
    @Test(arguments: ["com.mirascope.team.builder", "com.mirascope.team.installer", "com.mirascope.team.duotest.ab12.builder", "com.mirascope.team.duotest.ab12.installer"], ["B", "C"])
    func updateTargetsTheOriginalInstall(helper: String, revision: String) throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        for (file, template) in [("Team/TeamApp.swift", "TeamApp.source"),
                                 ("Team/Core/Journal.swift", "Journal.source"),
                                 ("Team/Core/Geometry.swift", "Geometry.source"),
                                 ("Team/Core/Reflex.swift", "Reflex.source"),
                                 ("Team/Workspace.swift", "Workspace.source"),
                                 ("Team/Agent.swift", "Agent.source"),
                                 ("Team/AgentMessages.swift", "AgentMessages.source"),
                                 ("Team/Core/AgentSession.swift", "AgentSession.source"),
                                 ("Team/Core/PiBundle.swift", "PiBundle.source"),
                                 ("Team/Core/DuoRepository.swift", "DuoRepository.source"),
                                 ("Team/Core/MiraGitHub.swift", "MiraGitHub.source"),
                                 ("Team/GitHubWorkspace.swift", "GitHubWorkspace.source"),
                                 ("Team/Chats.swift", "Chats.source"),
                                 ("Team/OAuth.swift", "OAuth.source"),
                                 ("Team/Composer.swift", "Composer.source"),
                                 ("Team/Attachments.swift", "Attachments.source"),
                                 ("Team/Core/LocalFile.swift", "LocalFile.source"),
                                 ("xtool-mobile.json", "xtool-mobile.json")] {
            try fm.copyItem(at: repo.appendingPathComponent(file), to: root.appendingPathComponent(template))
        }
        let icons: [String: Any] = ["CFBundleIcons": [:], "CFBundleIcons~ipad": [:], "CFBundleIdentifier": "unexpected"]
        try PropertyListSerialization.data(fromPropertyList: icons, format: .xml, options: 0)
            .write(to: root.appendingPathComponent("Icons.plist.source"))
        #expect(throws: (any Error).self) {
            try Revision.prepare(revision, templates: root, output: root, builderID: helper)
        }
        let assets = ["Assets.car", "AppIcon60x60@2x.png", "AppIcon76x76@2x~ipad.png"]
        for asset in assets {
            try Data(asset.utf8).write(to: root.appendingPathComponent(asset + ".source"))
        }
        let project = try Revision.prepare(revision, templates: root, output: root, builderID: helper)
        let data = try Data(contentsOf: project.appendingPathComponent("xtool-mobile.json"))
        let manifest = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let resources = try #require(manifest["resources"] as? [[String: String]])
        #expect(resources.compactMap { $0["destination"] } == assets)
        let info = try Data(contentsOf: project.appendingPathComponent("Brand.plist"))
        let plist = try #require(PropertyListSerialization.propertyList(from: info, format: nil) as? [String: Any])
        #expect(plist["CFBundleDisplayName"] as? String == "Mirascope")
        #expect(plist["CFBundleIdentifier"] == nil)
        let prefix = helper.hasPrefix("com.mirascope.team.duotest.") ? "com.mirascope.team.duotest.ab12" : "com.mirascope.team"
        #expect(manifest["bundleIdentifier"] as? String == prefix + ".experiment")
        #expect(manifest["buildVersion"] as? String == (revision == "B" ? "2" : "3"))
        let source = try String(contentsOf: project.appendingPathComponent("Team/TeamApp.swift"), encoding: .utf8)
        #expect(source.contains("private let revision = \"\(revision)\""))
    }

    @Test func sceneCardsHasItsOwnIdentityAndNoMirascopeFiles() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        try Data("import SwiftUI".utf8).write(to: root.appendingPathComponent("SceneCards.source"))
        let project = try Revision.prepare("C", templates: root, output: root,
                                           builderID: "com.mirascope.team.installer", project: .sceneCards)
        let data = try Data(contentsOf: project.appendingPathComponent("xtool-mobile.json"))
        let manifest = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(manifest["bundleIdentifier"] as? String == "com.mirascope.team.scenecards")
        #expect(manifest["executableTarget"] as? String == "SceneCards")
        #expect(!fm.fileExists(atPath: project.appendingPathComponent("Team").path))
    }

    @Test(arguments: ["com.example.builder", "com.mirascope.team.experiment", "com.mirascope.team.installer.tunnel", "com.example.installer"])
    func refusesUnrelatedBuilder(id: String) {
        let root = FileManager.default.temporaryDirectory
        #expect(throws: Revision.Failure.unexpectedManifest) {
            try Revision.prepare("B", templates: root, output: root, builderID: id)
        }
    }
}
