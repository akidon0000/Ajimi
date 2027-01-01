import Foundation
import Testing
@testable import AXSimCore

struct DeveloperDirectoryTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).path

    private func makeXcode(_ name: String, version: String, usable: Bool = true) throws -> String {
        let contents = "\(root)/\(name).app/Contents"
        let bin = "\(contents)/Developer/usr/bin"
        try FileManager.default.createDirectory(atPath: bin, withIntermediateDirectories: true)
        try (["CFBundleShortVersionString": version] as NSDictionary).write(to: URL(filePath: "\(contents)/Info.plist"))
        if usable {
            FileManager.default.createFile(atPath: "\(bin)/simctl", contents: nil, attributes: [.posixPermissions: 0o755])
        }
        return "\(contents)/Developer"
    }

    @Test func keepsTheUsableSelection() throws {
        let old = try makeXcode("Old", version: "26.3")
        _ = try makeXcode("New", version: "27.3")
        #expect(DeveloperDirectory.choose(preferred: [old], applications: root) == old)
    }

    @Test func picksTheNewestUsableXcodeWhenTheSelectionIsBroken() throws {
        let broken = try makeXcode("Broken", version: "28.0", usable: false)
        let newest = try makeXcode("Newest", version: "27.10")
        _ = try makeXcode("Older", version: "27.3")
        #expect(DeveloperDirectory.choose(preferred: [broken], applications: root) == newest)
    }

    @Test func findsNothingWithoutXcode() {
        #expect(DeveloperDirectory.choose(preferred: [], applications: root) == nil)
    }
}
