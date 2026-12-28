import Darwin
import Foundation
import Testing

@testable import MakilinCore

/// Her test kendi sahte ev klasöründe çalışır. Gerçek ev klasörüne hiçbir
/// test dokunmaz.
final class Sandbox {
    let root: URL
    let home: URL
    let outside: URL
    let tree: SafeTree

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("makilin-test-\(UUID().uuidString)")
        home = root.appendingPathComponent("ev")
        outside = root.appendingPathComponent("disarisi")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        tree = SafeTree(home: home.path)
        precondition(tree.home != NSHomeDirectory())
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    @discardableResult
    func file(_ path: String, bytes: Int = 8192, daysOld: Double = 0, in base: URL? = nil) throws -> URL {
        let url = (base ?? home).appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 7, count: bytes).write(to: url)
        if daysOld > 0 { try age(url, days: daysOld) }
        return url
    }

    func age(_ url: URL, days: Double) throws {
        try FileManager.default.setAttributes(
            [
                .modificationDate: Date().addingTimeInterval(-days * 86_400),
                .creationDate: Date().addingTimeInterval(-days * 86_400),
            ], ofItemAtPath: url.path)
    }

    func link(_ path: String, to target: URL) throws {
        let url = home.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: target)
    }

    func exists(_ path: String) -> Bool {
        var info = stat()
        return lstat(home.appendingPathComponent(path).path, &info) == 0
    }

    func path(_ string: String) -> RelativePath { RelativePath(string)! }
}
