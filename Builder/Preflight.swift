// Mac validation of the same project graph and archive. The iOS app uses the
// embedded engine instead of Process, which is unavailable on iOS.
import Foundation

private struct HostCompiler: MobileProjectCompiler {
    let frontend: URL
    var location: URL {
        #if DUO_WORKBENCH
        CompanionKit.host.bundleURL.appendingPathComponent("Frameworks/libXToolCompilerEngine.dylib")
        #else
        frontend
        #endif
    }
    let supportsMachOLLD = true
    let supportsClangFrontend = false

    func runSwiftFrontend(arguments: [String], diagnosticsURL: URL?) throws -> MobileBuildResult {
        try invoke("swift-frontend", arguments)
    }
    func runClangFrontend(arguments: [String], diagnosticsURL: URL?) throws -> MobileBuildResult {
        throw CocoaError(.featureUnsupported)
    }
    func runMachOLLD(arguments: [String], diagnosticsURL: URL?) throws -> MobileBuildResult {
        // The macOS Swift.org lld build disables iOS targets. This preflight
        // checks the build graph with Apple's linker. The Duo uses XTool's LLD.
        try invoke("ld", arguments)
    }
    private func invoke(_ name: String, _ args: [String]) throws -> MobileBuildResult {
        let proc = Process()
        proc.executableURL = name == "ld" ? URL(fileURLWithPath: CommandLine.arguments[2]) : frontend.appendingPathComponent(name)
        proc.arguments = args
        try proc.run()
        proc.waitUntilExit()
        return MobileBuildResult(exitCode: proc.terminationStatus)
    }
}

@main
struct Preflight {
    static func main() {
        do { try run() }
        catch { print("Preflight failed: \(error)"); exit(1) }
    }
    static func run() throws {
        let base = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let out = base.appendingPathComponent(".build/preflight")
        let templates = ProcessInfo.processInfo.environment["MIRASTORE_APP"].map { URL(fileURLWithPath: $0) }
            ?? base.appendingPathComponent(".build/builder/Builder")
        let archive = templates.appendingPathComponent("Runtime.tar")
        let engine = HostCompiler(frontend: URL(fileURLWithPath: CommandLine.arguments[1]))
        let tc = try MobileBundledSDK.prepare(archive: archive, under: out, report: { print($0) })
        print("Using " + (try tc.iPhoneOSSDK()).lastPathComponent)
        #if DUO_WORKBENCH
        let src = out.appendingPathComponent(UUID().uuidString)
        try CompanionKit.read().prepare("15", at: src)
        defer { try? FileManager.default.removeItem(at: src) }
        #else
        let helper = Bundle(url: templates)?.bundleIdentifier ?? "com.mirascope.team.builder"
        let choice: LocalProject = ProcessInfo.processInfo.environment["MIRASTORE_SCENES"] == "1" ? .sceneCards : .mirascope
        let src = try Revision.prepare(helper.hasSuffix(".installer") ? "C" : "B", templates: templates,
                                       output: out, builderID: helper, project: choice)
        #endif
        let product = try MobileProjectBuilder.build(project: MobileProject(root: src),
            toolchain: tc, engine: engine, outputDirectory: out, log: { line in
                if line.count < 150 { print(line) }
            })
        print(product.ipaURL.path)
    }
}

#if DUO_WORKBENCH
struct Problem: Error {
    let message: String
    init(_ message: String) { self.message = message }
}
#endif
