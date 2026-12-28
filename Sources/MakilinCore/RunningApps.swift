import AppKit
import Darwin

/// Şu an çalışan programların bundle kimlikleri. Yalnızca pencereli
/// programları değil, arka plandaki yardımcıları da görür; böylece "kapalı
/// sandığımız" bir programın önbelleğini silmeyiz.
public struct RunningApps: Sendable {
    public let bundleIDs: Set<String>

    public init(bundleIDs: Set<String>) {
        self.bundleIDs = Set(bundleIDs.map { $0.lowercased(with: Protection.posix) })
    }

    /// `owners` tam kimlik ya da "com.adobe.PremierePro.*" gibi bir kalıptır.
    public func contains(anyOf owners: [String]) -> Bool {
        owners.contains { owner in
            let pattern = owner.lowercased(with: Protection.posix)
            return bundleIDs.contains { Glob.matches($0, pattern) }
        }
    }

    public static func current() -> RunningApps {
        var ids = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        var known: [String: String] = [:]
        for path in processPaths() {
            guard let app = outermostApp(path) else { continue }
            if let id = known[app] {
                if !id.isEmpty { ids.insert(id) }
                continue
            }
            let id = Bundle(path: app)?.bundleIdentifier ?? ""
            known[app] = id
            if !id.isEmpty { ids.insert(id) }
        }
        return RunningApps(bundleIDs: ids)
    }

    /// "/Applications/X.app/Contents/Helpers/Y.app/..." -> "/Applications/X.app"
    static func outermostApp(_ path: String) -> String? {
        guard let range = path.range(of: ".app/") else { return nil }
        return String(path[..<range.lowerBound]) + ".app"
    }

    static func processPaths() -> [String] {
        let capacity = Int(proc_listallpids(nil, 0)) + 64
        guard capacity > 64 else { return [] }
        var pids = [pid_t](repeating: 0, count: capacity)
        let count = Int(proc_listallpids(&pids, Int32(capacity * MemoryLayout<pid_t>.stride)))
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        return pids.prefix(max(count, 0)).compactMap { pid in
            let length = Int(proc_pidpath(pid, &buffer, UInt32(buffer.count)))
            guard length > 0 else { return nil }
            return String(decoding: buffer.prefix(length).map(UInt8.init(bitPattern:)), as: UTF8.self)
        }
        .filter { !isCrashReporter($0) }
    }

    /// Adobe programlarının içindeki çökme bildiricisi, program kapandıktan
    /// sonra saatlerce çalışabiliyor. Önbelleğe dokunmaz; "program açık" sayılırsa
    /// kapatılmış Photoshop'un önbelleği hiç temizlenemez.
    static func isCrashReporter(_ path: String) -> Bool {
        path.contains("/AdobeCrashReporter.framework/")
    }

    /// Dosyayı şu an açık tutan bir süreç var mı? Açık bir veritabanını silmek
    /// bazı programları sonsuz yazma döngüsüne sokup diski doldurabiliyor.
    public static func isOpen(_ path: String) -> Bool {
        var pids = [pid_t](repeating: 0, count: 16)
        let bytes = proc_listpidspath(
            UInt32(PROC_ALL_PIDS), 0, path, 0, &pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        return bytes > 0
    }
}
