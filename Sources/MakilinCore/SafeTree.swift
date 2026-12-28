import Darwin
import Foundation

/// Ölçme ve silme işini yapan tek yer.
///
/// Her adım klasör tanıtıcıları (file descriptor) üzerinden yürür ve hiçbir
/// sembolik bağın içine girmez. Böylece "kontrol ettikten sonra klasör
/// değişti" türü hatalar başka bir yeri silmeye yol açamaz.
/// Ölçme ve silme aynı kodu kullanır: ekranda yazan boyut, silinecek boyuttur.
public struct SafeTree: Sendable {
    public enum Mode: Sendable { case measure, delete }

    public struct Outcome: Sendable, Equatable {
        /// Diskte gerçekten kaplanan bayt.
        public var bytes: Int64 = 0
        public var files = 0
        /// Korunduğu için bilerek bırakılanlar.
        public var protected = 0
        /// Silinmek istenip silinemeyenler.
        public var failed = 0

        public init() {}

        public static func += (a: inout Outcome, b: Outcome) {
            a.bytes += b.bytes
            a.files += b.files
            a.protected += b.protected
            a.failed += b.failed
        }
    }

    public struct Options: Sendable {
        /// Bu süreden yeni dosyalara dokunma.
        public var minAge: TimeInterval
        /// Hedef klasörün kendisi kalsın, yalnızca içi boşalsın.
        public var keepRoot: Bool
        /// Bu isimdeki dosya ve klasörler hangi derinlikte olursa olsun kalır.
        public var excludedNames: Set<String>
        /// Çalışma ve kurtarma dosyalarını koru. Yalnızca Çöp Sepeti için
        /// kapatılır: oradakileri kullanıcı zaten kendisi atmıştır.
        public var protectWork: Bool
        /// Doluysa yalnızca bu uzantılı dosyalar silinir (kayıt dosyaları için).
        public var onlyExtensions: Set<String>

        public init(
            minAge: TimeInterval = 0, keepRoot: Bool = false, excludedNames: Set<String> = [],
            protectWork: Bool = true, onlyExtensions: Set<String> = []
        ) {
            self.minAge = minAge
            self.keepRoot = keepRoot
            self.protectWork = protectWork
            self.onlyExtensions = onlyExtensions
            self.excludedNames = Set(excludedNames.map { $0.lowercased() })
        }
    }

    /// Kullanıcının ev klasörü (testlerde sahte bir klasör).
    public let home: String
    private let maxDepth = 96

    public init(home: String) {
        // Ev klasörünün yolunda bağ varsa bir kez, baştan çözülür.
        if let real = realpath(home, nil) {
            self.home = String(cString: real)
            free(real)
        } else {
            self.home = home
        }
    }

    // MARK: Yol bulma

    /// "Library/Caches/com.adobe.*/x" gibi bir kalıbı diskteki gerçek yollara
    /// çevirir. `*` yalnızca tek bir klasör adının içinde geçerlidir.
    public func expand(_ pattern: String) -> [RelativePath] {
        let parts = pattern.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !parts.isEmpty, parts.allSatisfy(RelativePath.isValidComponent) else { return [] }
        guard let root = openRoot() else { return [] }
        defer { close(root.fd) }

        var found: [RelativePath] = []
        func descend(_ fd: Int32, _ index: Int, _ prefix: [String]) {
            let part = parts[index]
            let isLast = index == parts.count - 1
            let names = part.contains("*") ? list(fd).filter { Glob.matches($0, part) } : [part]
            for name in names.sorted() {
                guard let info = status(fd, name), info.st_uid == getuid(), info.st_dev == root.device else { continue }
                let kind = info.st_mode & S_IFMT
                if isLast {
                    guard kind == S_IFDIR || kind == S_IFREG else { continue }
                    if let path = RelativePath(prefix + [name]) { found.append(path) }
                } else if kind == S_IFDIR {
                    let next = openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                    guard next >= 0 else { continue }
                    descend(next, index + 1, prefix + [name])
                    close(next)
                }
            }
        }
        descend(root.fd, 0, [])
        return found
    }

    // MARK: Ölçme ve silme

    public func run(
        _ mode: Mode,
        _ path: RelativePath,
        options: Options = Options(),
        isCancelled: () -> Bool = { false },
        onBytes: (Int64) -> Void = { _ in }
    ) -> Outcome {
        var outcome = Outcome()
        guard Protection.allows(path) else {
            outcome.protected += 1
            return outcome
        }
        guard let root = openRoot() else {
            outcome.failed += 1
            return outcome
        }

        // Hedefin üst klasörüne kadar, her basamağı doğrulayarak in.
        var parent = root.fd
        defer { close(parent) }
        for name in path.components.dropLast() {
            let next = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard next >= 0 else { return outcome }
            var info = stat()
            guard fstat(next, &info) == 0, info.st_dev == root.device, info.st_uid == getuid() else {
                close(next)
                outcome.protected += 1
                return outcome
            }
            close(parent)
            parent = next
        }

        var walk = Walk(
            mode: mode,
            options: options,
            device: root.device,
            cutoff: options.minAge > 0 ? Date().timeIntervalSince1970 - options.minAge : nil,
            maxDepth: maxDepth
        )
        guard let last = path.components.last, let info = status(parent, last) else { return outcome }
        // Hedefin kendisi bağ ise dokunma: nereyi gösterdiğini bilmiyoruz.
        // Çöpteki bağ ise atılmış bir öğedir; yalnızca bağın kendisi silinir.
        guard info.st_mode & S_IFMT != S_IFLNK || path.components.first == ".Trash" else {
            outcome.protected += 1
            return outcome
        }
        _ = walk.visit(parent, last, depth: 0, keep: options.keepRoot, isCancelled: isCancelled, onBytes: onBytes)
        outcome += walk.outcome
        return outcome
    }

    // MARK: Yardımcılar

    private func openRoot() -> (fd: Int32, device: dev_t)? {
        guard home.hasPrefix("/"), home.split(separator: "/").count >= 2 else { return nil }
        let fd = open(home, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == getuid() else {
            close(fd)
            return nil
        }
        return (fd, info.st_dev)
    }
}

/// Bir klasördeki isimler. "." ve ".." hariç.
func list(_ fd: Int32) -> [String] {
    let copy = openat(fd, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
    guard copy >= 0 else { return [] }
    guard let dir = fdopendir(copy) else {
        close(copy)
        return []
    }
    defer { closedir(dir) }
    var names: [String] = []
    while let entry = readdir(dir) {
        let name = withUnsafePointer(to: &entry.pointee.d_name) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { String(cString: $0) }
        }
        if name != ".", name != ".." { names.append(name) }
    }
    return names
}

func status(_ fd: Int32, _ name: String) -> stat? {
    var info = stat()
    return fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 ? info : nil
}

private struct Walk {
    let mode: SafeTree.Mode
    let options: SafeTree.Options
    let device: dev_t
    let cutoff: TimeInterval?
    let maxDepth: Int
    var outcome = SafeTree.Outcome()

    /// Bir öğeyi ölçer ya da siler. Öğe yerinde kaldıysa `true` döner; böylece
    /// üst klasör, içinde korunan bir şey varken silinmeye çalışılmaz.
    mutating func visit(
        _ parent: Int32, _ name: String, depth: Int, keep: Bool,
        isCancelled: () -> Bool, onBytes: (Int64) -> Void
    ) -> Bool {
        if isCancelled() || depth > maxDepth { return true }
        guard let info = status(parent, name) else { return false }

        if options.excludedNames.contains(name.lowercased())
            || (options.protectWork && Protection.isPrecious(name: name))
        {
            outcome.protected += 1
            return true
        }

        // Başkasına ait, kilitli ya da sistemin koruduğu öğeler. Kilidi asla açmayız:
        // Finder'da "Kilitli" işareti kullanıcının açık isteğidir.
        if info.st_uid != getuid() || info.st_flags & Self.lockedFlags != 0 {
            outcome.protected += 1
            return true
        }

        switch info.st_mode & S_IFMT {
        case S_IFLNK:
            // Bağın yalnızca kendisi kalkar, gösterdiği yer asla.
            if !options.onlyExtensions.isEmpty { return true }
            if let cutoff, newest(info) > cutoff { return true }
            return finishFile(parent, name, info, onBytes)

        case S_IFREG:
            // iCloud'da duran, bu Mac'te yer kaplamayan dosyalar.
            if info.st_flags & UInt32(bitPattern: SF_DATALESS) != 0 {
                outcome.protected += 1
                return true
            }
            if let cutoff, newest(info) > cutoff { return true }
            if !options.onlyExtensions.isEmpty {
                let ext = (name as NSString).pathExtension.lowercased()
                guard options.onlyExtensions.contains(ext) else { return true }
            }
            return finishFile(parent, name, info, onBytes)

        case S_IFDIR:
            // Oturum ve veritabanı klasörleri hangi derinlikte olursa olsun kapalı.
            guard info.st_dev == device, !(options.protectWork && Protection.isClosedFolder(name)) else {
                outcome.protected += 1
                return true
            }
            let fd = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else {
                outcome.failed += 1
                return true
            }
            defer { close(fd) }
            var opened = stat()
            guard fstat(fd, &opened) == 0, opened.st_dev == info.st_dev, opened.st_ino == info.st_ino else {
                outcome.failed += 1
                return true
            }
            var leftovers = false
            for child in list(fd) {
                if visit(fd, child, depth: depth + 1, keep: false, isCancelled: isCancelled, onBytes: onBytes) {
                    leftovers = true
                }
            }
            if leftovers || keep { return true }
            // Yaş sınırı varken yeni açılmış boş klasörler de kalsın.
            if let cutoff, newest(info) > cutoff { return true }
            // Belirli uzantılar silinirken klasör düzeni olduğu gibi kalır.
            if !options.onlyExtensions.isEmpty { return true }
            if mode == .delete, unlinkat(parent, name, AT_REMOVEDIR) != 0 {
                if errno == ENOENT { return false }
                outcome.failed += 1
                return true
            }
            return false

        default:
            // Soket, boru, aygıt: çalışan bir programa ait olabilir.
            return true
        }
    }

    private static let lockedFlags =
        UInt32(UF_IMMUTABLE) | UInt32(UF_APPEND) | UInt32(UF_DATAVAULT)
        | UInt32(SF_IMMUTABLE) | UInt32(SF_APPEND) | UInt32(SF_RESTRICTED) | UInt32(SF_NOUNLINK)

    /// Değiştirilme ve oluşturulma tarihlerinin yenisi esas alınır.
    private func newest(_ info: stat) -> TimeInterval {
        TimeInterval(max(info.st_mtimespec.tv_sec, info.st_birthtimespec.tv_sec))
    }

    private mutating func finishFile(
        _ parent: Int32, _ name: String, _ info: stat, _ onBytes: (Int64) -> Void
    ) -> Bool {
        let links = max(Int64(info.st_nlink), 1)
        let bytes = Int64(info.st_blocks) * 512 / links
        if mode == .delete, unlinkat(parent, name, 0) != 0 {
            if errno == ENOENT { return false }
            outcome.failed += 1
            return true
        }
        outcome.bytes += bytes
        outcome.files += 1
        onBytes(bytes)
        return false
    }
}
