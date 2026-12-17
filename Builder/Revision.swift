import Foundation

enum LocalProject: String, CaseIterable, Sendable {
    case mirascope = "Mirascope"
    case sceneCards = "Scene Cards"
}

/// Use the same template and manifest on the host and the phone.
enum Revision {
    enum Failure: Error { case invalidRevision, unexpectedSource, unexpectedManifest }

    static func prepare(_ letter: String, templates: URL, output: URL,
                        builderID: String = "com.mirascope.team.builder",
                        project: LocalProject = .mirascope) throws -> URL {
        guard letter.utf8.count == 1, let ascii = letter.utf8.first, (66...90).contains(ascii)
        else { throw Failure.invalidRevision }
        guard let suffix = builderID.lastIndex(of: "."),
              builderID.range(of: #"^com\.mirascope\.team(\.duotest\.[a-z0-9]{2,20})?\.(builder|installer)\z"#, options: .regularExpression) != nil
        else { throw Failure.unexpectedManifest }
        let root = output.appendingPathComponent(UUID().uuidString)
        if project == .sceneCards {
            let folder = root.appendingPathComponent("SceneCards")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: templates.appendingPathComponent("SceneCards.source"),
                                             to: folder.appendingPathComponent("SceneCards.swift"))
            let manifest: [String: Any] = [
                "schemaVersion": 1, "name": "SceneCards", "executableTarget": "SceneCards",
                "bundleIdentifier": String(builderID.prefix(through: suffix)) + "scenecards",
                "deploymentTarget": "17.0", "shortVersion": "0.1.0", "buildVersion": String(ascii - 64),
                "frameworks": ["SwiftUI", "UIKit", "Foundation"],
                "targets": [["name": "SceneCards", "sources": ["SceneCards"], "parseAsLibrary": true] as [String: Any]],
                "infoPlist": "SceneCards.plist"
            ]
            try PropertyListSerialization.data(fromPropertyList: ["CFBundleDisplayName": project.rawValue],
                                               format: .xml, options: 0)
                .write(to: root.appendingPathComponent("SceneCards.plist"), options: .atomic)
            try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys)
                .write(to: root.appendingPathComponent("xtool-mobile.json"), options: .atomic)
            return root
        }
        let code = root.appendingPathComponent("Team")
        try FileManager.default.createDirectory(at: code, withIntermediateDirectories: true)
        let sources = ["TeamApp", "Journal", "Geometry", "Reflex", "Workspace", "Agent", "AgentMessages", "AgentSession", "PiBundle", "DuoRepository", "GitHubWorkspace", "MiraGitHub", "Chats", "OAuth",
                       "Composer", "Attachments", "LocalFile"]
        for name in sources {
            var text = try String(contentsOf: templates.appendingPathComponent(name + ".source"), encoding: .utf8)
            if name == "TeamApp" {
                let marker = #"private let revision = "A""#
                guard text.components(separatedBy: marker).count == 2 else { throw Failure.unexpectedSource }
                text = text.replacingOccurrences(of: marker, with: "private let revision = \"\(letter)\"")
            }
            try text.write(to: code.appendingPathComponent(name + ".swift"), atomically: true, encoding: .utf8)
        }
        let file = "xtool-mobile.json"
        let data = try Data(contentsOf: templates.appendingPathComponent(file))
        guard var manifest = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              manifest["bundleIdentifier"] as? String == "com.mirascope.team.experiment",
              manifest["buildVersion"] as? String == "1" else { throw Failure.unexpectedManifest }
        let assets = ["Assets.car", "AppIcon60x60@2x.png", "AppIcon76x76@2x~ipad.png"]
        let info = try Data(contentsOf: templates.appendingPathComponent("Icons.plist.source"))
        guard let icons = try PropertyListSerialization.propertyList(from: info, format: nil) as? [String: Any],
              let phone = icons["CFBundleIcons"], let tablet = icons["CFBundleIcons~ipad"]
        else { throw Failure.unexpectedManifest }
        // Copy only the icon metadata, never a template's signing or bundle settings.
        let additional: [String: Any] = ["CFBundleDisplayName": "Mirascope",
                                         "CFBundleIcons": phone, "CFBundleIcons~ipad": tablet]
        try PropertyListSerialization.data(fromPropertyList: additional, format: .xml, options: 0)
            .write(to: root.appendingPathComponent("Brand.plist"), options: .atomic)
        manifest["infoPlist"] = "Brand.plist"
        manifest["resources"] = try assets.map { name in
            try FileManager.default.copyItem(at: templates.appendingPathComponent(name + ".source"),
                                             to: root.appendingPathComponent(name))
            return ["path": name, "destination": name]
        }
        manifest["buildVersion"] = String(ascii - 64)
        manifest["bundleIdentifier"] = String(builderID.prefix(through: suffix)) + "experiment"
        try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys)
            .write(to: root.appendingPathComponent(file), options: .atomic)
        return root
    }
}
