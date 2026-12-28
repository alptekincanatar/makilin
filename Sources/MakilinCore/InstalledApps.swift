import AppKit
import Darwin
import Foundation

public struct InstalledApp: Identifiable, Sendable, Hashable {
    /// Programın nasıl kaldırılabileceği.
    public enum Removal: Sendable, Hashable {
        case simple
        /// Mac şifresi gerekir (App Store programları gibi).
        case needsPassword
        /// Yalnızca üreticinin kendi kaldırıcısıyla. `opener` varsa o açılır.
        case vendor(message: String, opener: URL?)
    }

    public let url: URL
    public let name: String
    public let bundleID: String?
    public let version: String?
    public let lastUsed: Date?
    public let removal: Removal
    let identity: FileIdentity

    public var id: String { url.path }
}

public struct RemovalPlan: Sendable {
    public let app: InstalledApp
    public let appBytes: Int64
    /// Programla birlikte çöpe gidecek geçici dosyalar.
    public let extras: [URL]
    public let extraBytes: Int64
    /// Programın kayıtlı verileri. Silinmez, yalnızca gösterilir.
    public let keptData: URL?
    public let keptBytes: Int64
}

public struct AppCatalog: Sendable {
    /// Çöpe giden her yol ve boyutu; kayda tek tek yazılır.
    public struct Removed: Sendable {
        public private(set) var items: [(path: String, bytes: Int64)] = []
        public var bytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
        mutating func add(_ path: String, _ bytes: Int64) { items.append((path, bytes)) }
    }

    public enum Failure: Error, Sendable, Equatable {
        case running
        case changed
        case cancelled
        /// macOS izin vermedi; kullanıcı Finder'dan elle sürükleyebilir.
        case refused
    }

    let home: String
    let roots: [String]

    public init(home: String, roots: [String]? = nil) {
        self.home = SafeTree(home: home).home
        self.roots = roots ?? ["/Applications", self.home + "/Applications"]
    }

    // MARK: Listeleme

    public func installed() -> [InstalledApp] {
        var apps: [InstalledApp] = []
        for root in roots {
            for path in bundles(in: root) {
                if Task.isCancelled { return apps }
                if let app = read(path) { apps.append(app) }
            }
        }
        return apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Kökte ve bir alt klasördeki .app'ler. Bağlar ve gizli klasörler hariç.
    private func bundles(in root: String) -> [String] {
        var found: [String] = []
        for name in names(root) {
            let path = root + "/" + name
            guard isRealFolder(path) else { continue }
            if name.hasSuffix(".app") {
                found.append(path)
            } else if name != "Utilities", name != "Setapp" {
                found += names(path).filter { $0.hasSuffix(".app") }.map { path + "/" + $0 }.filter(isRealFolder)
            }
        }
        return found
    }

    private func names(_ path: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
    }

    private func isRealFolder(_ path: String) -> Bool {
        guard let info = FileIdentity.read(path)?.info else { return false }
        return info.st_mode & S_IFMT == S_IFDIR && info.st_flags & UInt32(SF_RESTRICTED) == 0
    }

    private func read(_ path: String) -> InstalledApp? {
        guard let (identity, info) = FileIdentity.read(path) else { return nil }
        let url = URL(fileURLWithPath: path)
        let plist = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist"))
        let rawID = plist?["CFBundleIdentifier"] as? String
        let id = rawID.flatMap { Catalog.isBundleID($0) ? $0 : nil }
        let lower = id?.lowercased() ?? ""
        guard !Self.isHidden(lower), path != Bundle.main.bundlePath, lower != Self.ownID else { return nil }
        let fileName = url.deletingPathExtension().lastPathComponent
        if fileName.lowercased().contains("uninstall") { return nil }
        return InstalledApp(
            url: url, name: fileName, bundleID: id,
            version: plist?["CFBundleShortVersionString"] as? String, lastUsed: LastUsed.date(of: url),
            removal: removal(of: url, id: lower, owner: info.st_uid), identity: identity)
    }

    static let ownID = "com.salusmedya.makilin"

    /// Mac'in kendi programları gösterilmez; App Store'dan inen Apple programları gösterilir.
    static func isHidden(_ id: String) -> Bool {
        guard id.hasPrefix("com.apple.") else { return false }
        let removable = [
            "com.apple.iwork.", "com.apple.garageband", "com.apple.imovieapp", "com.apple.finalcut", "com.apple.motionapp",
            "com.apple.compressor", "com.apple.logic", "com.apple.mainstage", "com.apple.dt.xcode", "com.apple.playgrounds",
            "com.apple.pages", "com.apple.numbers", "com.apple.keynote",
        ]
        return !removable.contains(where: id.hasPrefix)
    }

    private static let managed = [
        "com.eset.", "com.jamf", "com.crowdstrike.", "com.sentinelone.", "com.sentinel-labs.", "com.paloaltonetworks.",
        "com.cisco.", "com.avast.", "com.avg.", "com.malwarebytes.", "com.bitdefender.", "com.kaspersky.", "com.sophos.",
        "com.microsoft.wdav", "com.symantec.", "com.norton.",
    ]

    private func removal(of url: URL, id: String, owner: uid_t) -> InstalledApp.Removal {
        // Acrobat Reader tek başına kurulur ve sürükleyerek kaldırılabilir.
        if id.hasPrefix("com.adobe."), id != "com.adobe.reader" {
            if let cloud = Self.first(["/Applications/Utilities/Adobe Creative Cloud/ACC/Creative Cloud.app"]) {
                return .vendor(message: "Adobe programları Creative Cloud içinden kaldırılır.", opener: cloud)
            }
            return .vendor(
                message: "Adobe programları kendi kaldırıcısıyla kaldırılır. Klasöründe “Uninstall” adlı bir program varsa onu aç.",
                opener: url.deletingLastPathComponent())
        }
        if Self.managed.contains(where: id.hasPrefix) {
            return .vendor(message: "Bu bir güvenlik programı. Kaldırmadan önce bilgi işlem sorumlusuna sor.", opener: nil)
        }
        let folder = url.deletingLastPathComponent()
        if !roots.contains(folder.path) {
            // Alt klasördeki paketler (Cinema 4D gibi) birden çok parçadan oluşur.
            let siblings = names(folder.path)
            let uninstaller = siblings.first { $0.lowercased().contains("uninstall") }
            if let uninstaller {
                return .vendor(
                    message: "Bu programın kendi kaldırıcısı var.", opener: folder.appendingPathComponent(uninstaller))
            }
            if siblings.filter({ $0.hasSuffix(".app") }).count > 1 {
                return .vendor(message: "Bu program bir paketin parçası. Klasöründen birlikte kaldırılmalı.", opener: folder)
            }
        }
        if FileManager.default.fileExists(atPath: url.path + "/Contents/Library/SystemExtensions") {
            return .vendor(message: "Bu program sisteme eklenti kuruyor. Programı kapat, sonra Uygulamalar klasöründen çöpe sürükle. Mac şifreni sorabilir.", opener: url)
        }
        return owner == getuid() ? .simple : .needsPassword
    }

    private static func first(_ paths: [String]) -> URL? {
        paths.first { FileManager.default.fileExists(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }

    // MARK: Ölçme

    public static func size(of url: URL) -> Int64 {
        guard let root = FileIdentity.read(url.path)?.info else { return 0 }
        if root.st_mode & S_IFMT == S_IFREG { return Int64(root.st_blocks) * 512 }
        var bytes: Int64 = 0
        var linked = Set<ino_t>()
        guard let walker = fts(url.path) else { return 0 }
        defer { fts_close(walker) }
        while let entry = fts_read(walker) {
            if Task.isCancelled { return bytes }
            guard Int32(entry.pointee.fts_info) == FTS_F, let info = entry.pointee.fts_statp?.pointee else { continue }
            if info.st_nlink > 1, !linked.insert(info.st_ino).inserted { continue }
            bytes += Int64(info.st_blocks) * 512
        }
        return bytes
    }

    private static func fts(_ path: String) -> UnsafeMutablePointer<FTS>? {
        path.withCString { pointer in
            var argv: [UnsafeMutablePointer<CChar>?] = [UnsafeMutablePointer(mutating: pointer), nil]
            return fts_open(&argv, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil)
        }
    }

    // MARK: Kaldırma

    /// Programla birlikte yalnızca tam kimliğiyle eşleşen geçici klasörler gider.
    /// İsim benzerliğiyle eşleştirme yapılmaz; başka programın verisini
    /// silmenin en sık yolu odur.
    public func plan(for app: InstalledApp) -> RemovalPlan {
        var extras: [URL] = []
        var kept: URL?
        if let id = app.bundleID, !hasOtherCopy(of: app, id: id) {
            let library = home + "/Library/"
            // Hesap girişleri (HTTPStorages) ve kayıtlar (Logs) burada yok: bazı
            // programlar sohbet geçmişini kayıt klasöründe tutuyor.
            extras = [
                "Caches/\(id)", "Caches/\(id).ShipIt", "Saved Application State/\(id).savedState",
            ].map { library + $0 }.filter { path in
                guard let info = FileIdentity.read(path)?.info else { return false }
                return info.st_uid == getuid() && info.st_mode & S_IFMT != S_IFLNK && !Self.containsWork(path)
            }.map { URL(fileURLWithPath: $0) }
            let data = library + "Application Support/\(id)"
            if isRealFolder(data) { kept = URL(fileURLWithPath: data) }
        }
        return RemovalPlan(
            app: app, appBytes: Self.size(of: app.url), extras: extras,
            extraBytes: extras.reduce(0) { $0 + Self.size(of: $1) },
            keptData: kept, keptBytes: kept.map(Self.size) ?? 0)
    }

    private static func containsWork(_ path: String) -> Bool {
        guard let walker = fts(path) else { return true }
        defer { fts_close(walker) }
        var checked = 0
        while let entry = fts_read(walker) {
            guard entry.pointee.fts_level > 0 else { continue }
            checked += 1
            let name = String(cString: UnsafeRawPointer(entry).advanced(by: MemoryLayout<FTSENT>.offset(of: \.fts_name)!).assumingMemoryBound(to: CChar.self))
            if Protection.isPrecious(name: name) { return true }
            if checked > 50_000 { return true }
        }
        return false
    }

    private func hasOtherCopy(of app: InstalledApp, id: String) -> Bool {
        let registered = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: id).map(\.path)
        let listed = installed().filter { $0.bundleID?.lowercased() == id.lowercased() }.map(\.url.path)
        return (registered + listed).contains { path in
            path != app.url.path && !path.contains("/.Trash/") && FileManager.default.fileExists(atPath: path)
        }
    }

    public static func isRunning(_ app: InstalledApp) -> Bool {
        let prefix = app.url.path + "/"
        return NSWorkspace.shared.runningApplications.contains { $0.bundleURL?.path == app.url.path }
            || RunningApps.processPaths().contains { $0.hasPrefix(prefix) }
    }

    /// Önce programı, o gerçekten gittiyse geçici dosyalarını çöpe taşır.
    public func remove(_ plan: RemovalPlan) async -> Result<Removed, Failure> {
        let app = plan.app
        guard case .vendor = app.removal else {
            guard roots.contains(where: { app.url.path.hasPrefix($0 + "/") }), app.url.pathExtension == "app",
                let now = FileIdentity.read(app.url.path), now.identity == app.identity
            else { return .failure(.changed) }
            if Self.isRunning(app) { return .failure(.running) }

            if app.removal == .simple, (try? TrashMover.trash(app.url, bytes: plan.appBytes)) != nil {
                return .success(trashExtras(plan))
            }
            // Finder gerekirse Mac şifresini kendisi sorar; şifreyi biz görmeyiz.
            let script = """
                on run argv
                  with timeout of 600 seconds
                    tell application "Finder" to delete (POSIX file (item 1 of argv) as alias)
                  end timeout
                end run
                """
            let answer = await AppleScript.run(script, arguments: [app.url.path])
            guard FileIdentity.read(app.url.path) == nil else {
                return .failure(answer.wasCancelled ? .cancelled : .refused)
            }
            return .success(trashExtras(plan))
        }
        return .failure(.refused)
    }

    private func trashExtras(_ plan: RemovalPlan) -> Removed {
        var removed = Removed()
        removed.add(plan.app.url.path, plan.appBytes)
        for url in plan.extras {
            let bytes = Self.size(of: url)
            if (try? TrashMover.trash(url, bytes: bytes)) != nil { removed.add(url.path, bytes) }
        }
        return removed
    }

    /// Programın içinden çalışan ama penceresi olmayan yardımcılar dahil.
    public static func openParts(_ app: InstalledApp) -> [NSRunningApplication] {
        let prefix = app.url.path + "/"
        return NSWorkspace.shared.runningApplications.filter {
            guard let path = $0.bundleURL?.path else { return false }
            return path == app.url.path || path.hasPrefix(prefix)
        }
    }
}
