import Foundation

/// Ne silindi, ne taşındı: ~/Library/Logs/Makilin/makilin.log
/// Bir şey ters giderse "Makilin ne yaptı?" sorusunun cevabı burada durur.
public struct OperationLog: Sendable {
    let folder: URL

    public init(home: String) { folder = URL(fileURLWithPath: home).appendingPathComponent("Library/Logs/Makilin") }

    public var file: URL { folder.appendingPathComponent("makilin.log") }

    public func write(_ action: String, _ subject: String, bytes: Int64) {
        let clean = subject.unicodeScalars.map { $0.value < 0x20 || $0.value == 0x7F ? "?" : String($0) }.joined()
        let line = "\(Date().formatted(Date.ISO8601FormatStyle(timeZone: .current)))\t\(action)\t\(bytes)\t\(clean)\n"
        try? FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if let handle = try? FileHandle(forWritingTo: file) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
        } else {
            FileManager.default.createFile(atPath: file.path, contents: Data(line.utf8), attributes: [.posixPermissions: 0o600])
        }
    }
}
