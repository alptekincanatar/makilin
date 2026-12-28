import Darwin
import Foundation

/// Bir dosyanın "aynı dosya" olduğunu anlamaya yarayan kimliği.
public struct FileIdentity: Sendable, Hashable {
    let device: dev_t
    let inode: ino_t
    let modified: Int
    let size: Int64

    init(_ info: stat) {
        device = info.st_dev
        inode = info.st_ino
        modified = info.st_mtimespec.tv_sec
        size = Int64(info.st_size)
    }

    static func read(_ path: String) -> (identity: FileIdentity, info: stat)? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        return (FileIdentity(info), info)
    }
}

public struct UserFile: Identifiable, Sendable, Hashable {
    public enum Kind: String, Sendable, CaseIterable {
        case installer, video, image, design, audio, archive, document, folder, other

        public var title: String {
            switch self {
            case .installer: "Kurulum dosyası"
            case .video: "Video"
            case .image: "Fotoğraf"
            case .design: "Tasarım dosyası"
            case .audio: "Ses"
            case .archive: "Sıkıştırılmış dosya"
            case .document: "Belge"
            case .folder: "Klasör"
            case .other: "Dosya"
            }
        }
    }

    public let url: URL
    public let bytes: Int64
    /// İndirilme, değiştirilme ve açılma tarihlerinin en yenisi.
    public let lastTouched: Date
    public let kind: Kind
    /// Yanında bir proje dosyası var; bu dosya o projede kullanılıyor olabilir.
    public let nearProject: Bool
    let identity: FileIdentity
    /// Klasörün listelendiği andaki iç durumu; taşımadan önce karşılaştırılır.
    var folderState: FolderState?

    struct FolderState: Sendable, Hashable {
        let bytes: Int64
        let newest: Date
        let count: Int
    }

    public var id: String { url.path }
    public var name: String { url.lastPathComponent }

    public func isOlder(thanDays days: Int, now: Date = Date()) -> Bool {
        now.timeIntervalSince(lastTouched) > Double(days) * 86_400
    }
}

public struct FileListing: Sendable {
    public var files: [UserFile] = []
    /// iCloud'da durduğu için gösterilmeyenler.
    public var cloudCount = 0
    /// Mac'in okumamıza izin vermediği klasörler ("İndirilenler" gibi).
    public var blocked: [String] = []

    public init(files: [UserFile] = [], cloudCount: Int = 0, blocked: [String] = []) {
        self.files = files
        self.cloudCount = cloudCount
        self.blocked = blocked
    }
}

/// Kullanıcının kendi dosyalarını listeler. Hiçbir şeyi seçmez ve silmez.
public struct FileFinder: Sendable {
    public static let folders: [(name: String, title: String)] = [
        ("Downloads", "İndirilenler"), ("Desktop", "Masaüstü"), ("Documents", "Belgeler"),
        ("Movies", "Filmler"), ("Music", "Müzik"), ("Pictures", "Resimler"),
    ]

    public static let bigFileBytes: Int64 = 200_000_000

    let home: String

    public init(home: String) { self.home = SafeTree(home: home).home }

    // MARK: İndirilenler

    public func downloads() -> FileListing {
        var listing = FileListing()
        let folder = home + "/Downloads"
        guard let names = contents(folder) else {
            if exists(folder) { listing.blocked = ["İndirilenler"] }
            return listing
        }
        guard let device = FileIdentity.read(folder)?.info.st_dev else { return listing }
        for name in names {
            if Task.isCancelled { break }
            guard !name.hasPrefix("."), !Self.isUnfinished(name) else { continue }
            let path = folder + "/" + name
            guard let (identity, info) = FileIdentity.read(path), info.st_dev == device else { continue }
            let url = URL(fileURLWithPath: path)
            if isCloud(url, info) {
                listing.cloudCount += 1
                continue
            }
            switch info.st_mode & S_IFMT {
            case S_IFREG:
                listing.files.append(
                    UserFile(
                        url: url, bytes: allocated(info), lastTouched: touched(url, info), kind: Self.kind(name),
                        nearProject: false, identity: identity))
            case S_IFDIR:
                let sum = folderSummary(path, device: device)
                listing.files.append(
                    UserFile(
                        url: url, bytes: sum.bytes, lastTouched: max(sum.newest, touched(url, info)), kind: .folder,
                        nearProject: sum.hasProject, identity: identity,
                        folderState: sum.state))
            default: continue
            }
        }
        listing.files.sort { $0.bytes > $1.bytes }
        return listing
    }

    // MARK: Büyük dosyalar

    public func bigFiles(minimum: Int64 = FileFinder.bigFileBytes, onProgress: @Sendable (String) -> Void = { _ in }) -> FileListing {
        var listing = FileListing()
        guard let device = FileIdentity.read(home)?.info.st_dev else { return listing }
        for (folder, title) in Self.folders {
            if Task.isCancelled { break }
            onProgress(title)
            let path = home + "/" + folder
            guard let (_, info) = FileIdentity.read(path), info.st_mode & S_IFMT == S_IFDIR, info.st_dev == device else { continue }
            guard contents(path) != nil else {
                listing.blocked.append(title)
                continue
            }
            walk(path, depth: 0, inProject: false, device: device, minimum: minimum, into: &listing)
        }
        listing.files.sort { $0.bytes > $1.bytes }
        return listing
    }

    private func walk(
        _ folder: String, depth: Int, inProject: Bool, device: dev_t, minimum: Int64, into listing: inout FileListing
    ) {
        guard depth < 40, !Task.isCancelled, let names = contents(folder) else { return }
        // Bir iş klasörünün herhangi bir yerinde proje dosyası varsa içindeki her
        // şey işaretlenir: çekimler çoğu zaman projenin yanındaki klasörde durur.
        // Kökün kendisi (Masaüstü gibi) sayılmaz, yoksa her şey işaretlenirdi.
        let project = inProject || (depth == 1 && folderSummary(folder, device: device).hasProject)
        for name in names where !name.hasPrefix(".") {
            let path = folder + "/" + name
            guard let (identity, info) = FileIdentity.read(path), info.st_dev == device else { continue }
            let url = URL(fileURLWithPath: path)
            let ext = url.pathExtension.lowercased()
            if info.st_flags & UInt32(bitPattern: SF_DATALESS) != 0 {
                if info.st_mode & S_IFMT == S_IFREG, Int64(info.st_size) >= minimum { listing.cloudCount += 1 }
                continue
            }
            switch info.st_mode & S_IFMT {
            case S_IFREG:
                guard allocated(info) >= minimum, !Self.isUnfinished(name), !Self.untouchable.contains(ext) else { continue }
                if isCloud(url, info) {
                    listing.cloudCount += 1
                    continue
                }
                listing.files.append(
                    UserFile(
                        url: url, bytes: allocated(info), lastTouched: touched(url, info), kind: Self.kind(name),
                        nearProject: project, identity: identity))
            case S_IFDIR:
                if Self.untouchable.contains(ext) || isOffLimits(path, name) { continue }
                let isPackage = (try? url.resourceValues(forKeys: [.isPackageKey]).isPackage) ?? false
                if isPackage {
                    let sum = folderSummary(path, device: device)
                    guard sum.bytes >= minimum else { continue }
                    if isCloud(url, info) {
                        listing.cloudCount += 1
                        continue
                    }
                    listing.files.append(
                        UserFile(
                            url: url, bytes: sum.bytes, lastTouched: max(sum.newest, touched(url, info)),
                            kind: Self.kind(name), nearProject: project, identity: identity,
                            folderState: sum.state))
                } else {
                    walk(path, depth: depth + 1, inProject: project, device: device, minimum: minimum, into: &listing)
                }
            default: continue
            }
        }
    }

    // MARK: Kurallar

    /// Parçası silinirse tamamı bozulan arşivler: hiç gösterilmez.
    private static let untouchable: Set<String> = [
        "photoslibrary", "photolibrary", "aplibrary", "migratedphotolibrary", "fcpbundle", "imovielibrary", "tvlibrary",
        "musiclibrary", "lrlibrary", "lrdata", "lrcat", "lrcat-data", "sparsebundle", "sparseimage", "backupdb", "zoom",
        "pvm", "vmwarevm", "utm", "pst", "olm", "kdbx",
    ]

    private static let projectExtensions: Set<String> = [
        "prproj", "aep", "aepx", "indd", "idml", "ai", "psd", "psb", "drp", "c4d", "blend", "fcpxml", "sesx", "xd", "fig",
        "sketch", "afdesign", "afphoto", "afpub", "logicx",
    ]

    private static func isProject(_ name: String) -> Bool {
        projectExtensions.contains((name as NSString).pathExtension.lowercased())
    }

    static func isUnfinished(_ name: String) -> Bool {
        ["download", "crdownload", "part", "partial", "opdownload"].contains((name as NSString).pathExtension.lowercased())
    }

    private func isOffLimits(_ path: String, _ name: String) -> Bool {
        let lower = name.lowercased()
        if lower.contains("auto-save") || lower.contains("autosave") || lower.contains("autorecover") { return true }
        return ["/Movies/CapCut", "/Movies/JianyingPro", "/Movies/TV", "/Music/Music", "/Music/iTunes"]
            .contains { path == home + $0 }
    }

    static func kind(_ name: String) -> UserFile.Kind {
        switch (name as NSString).pathExtension.lowercased() {
        case "dmg", "pkg", "mpkg", "xip": .installer
        case "mp4", "mov", "m4v", "avi", "mkv", "mxf", "webm", "braw", "r3d", "mts": .video
        case "jpg", "jpeg", "png", "heic", "tif", "tiff", "gif", "webp", "cr2", "cr3", "nef", "arw", "dng", "raw", "raf": .image
        case "psd", "psb", "ai", "indd", "idml", "eps", "aep", "prproj", "fig", "sketch", "xd", "c4d", "blend", "afdesign", "afphoto", "afpub": .design
        case "wav", "mp3", "aif", "aiff", "m4a", "flac", "aac": .audio
        case "zip", "rar", "7z", "tar", "gz", "tgz", "iso": .archive
        case "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "key", "pages", "numbers", "txt", "csv": .document
        default: .other
        }
    }

    // MARK: Yardımcılar

    private func exists(_ path: String) -> Bool { FileIdentity.read(path) != nil }

    private func isCloud(_ url: URL, _ info: stat) -> Bool {
        info.st_flags & UInt32(bitPattern: SF_DATALESS) != 0
            || (try? url.resourceValues(forKeys: [.isUbiquitousItemKey]).isUbiquitousItem) == true
    }

    private func touched(_ url: URL, _ info: stat) -> Date {
        let values = try? url.resourceValues(forKeys: [.addedToDirectoryDateKey, .contentAccessDateKey])
        let dates = [
            Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec)),
            Date(timeIntervalSince1970: TimeInterval(info.st_birthtimespec.tv_sec)),
            values?.addedToDirectoryDate, LastUsed.date(of: url),
        ]
        return dates.compactMap { $0 }.max() ?? Date()
    }

    static func folderState(_ path: String) -> UserFile.FolderState? {
        guard let device = FileIdentity.read(path)?.info.st_dev else { return nil }
        let sum = folderSummary(path, device: device)
        return sum.state
    }

    private static func contents(_ path: String) -> [String]? {
        try? FileManager.default.contentsOfDirectory(atPath: path)
    }

    private static func allocated(_ info: stat) -> Int64 { Int64(info.st_blocks) * 512 }

    private func contents(_ path: String) -> [String]? { Self.contents(path) }
    private func allocated(_ info: stat) -> Int64 { Self.allocated(info) }
    private func folderSummary(_ path: String, device: dev_t) -> Summary {
        Self.folderSummary(path, device: device)
    }

    private struct Summary {
        let bytes: Int64
        let newest: Date
        let count: Int
        let hasProject: Bool
        var state: UserFile.FolderState { .init(bytes: bytes, newest: newest, count: count) }
    }

    private static func folderSummary(_ path: String, device: dev_t) -> Summary {
        var bytes: Int64 = 0
        var count = 0
        var newest = 0
        var hasProject = false
        func visit(_ folder: String, _ depth: Int) {
            guard depth < 60, !Task.isCancelled, let names = contents(folder) else { return }
            // Finder içine bakılan klasöre kendi dosyasını yazar; bu, içindekilerin değiştiği anlamına gelmez.
            for name in names where name != ".DS_Store" {
                let child = folder + "/" + name
                guard let (_, info) = FileIdentity.read(child), info.st_dev == device else { continue }
                count += 1
                if isProject(name) { hasProject = true }
                switch info.st_mode & S_IFMT {
                case S_IFREG:
                    bytes += allocated(info)
                    newest = max(newest, info.st_mtimespec.tv_sec)
                case S_IFDIR where info.st_flags & UInt32(bitPattern: SF_DATALESS) == 0:
                    visit(child, depth + 1)
                default: continue
                }
            }
        }
        visit(path, 0)
        return Summary(bytes: bytes, newest: Date(timeIntervalSince1970: TimeInterval(newest)), count: count, hasProject: hasProject)
    }
}

/// Spotlight'ın bildiği "en son açılma" tarihi.
enum LastUsed {
    static func date(of url: URL) -> Date? {
        guard let item = MDItemCreateWithURL(nil, url as CFURL) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }
}
