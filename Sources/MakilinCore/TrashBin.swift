import AppKit
import Foundation

/// Çöp Sepeti. macOS çöpü okumayı kısıtladığı için iki yol vardır:
/// izin varsa doğrudan, yoksa Finder'dan rica ederek.
///
/// Geri dönüşü olmayan tek iş burada yapılır. Bu yüzden boşaltma, kullanıcının
/// onayladığı andaki içeriğe bağlıdır: onaydan sonra çöpe giren bir dosya
/// asla silinmez.
public struct TrashBin: Sendable {
    /// Çöpün belli bir andaki içeriği.
    public struct Contents: Sendable, Equatable {
        public let count: Int
        public let bytes: Int64
        /// Yanlışsa boyut en az bu kadardır.
        public let exact: Bool
        /// Doğrudan okunduğunda öğelerin kimlikleri, Finder'dan sorulduğunda adları.
        var entries: Set<Entry> = []
        var names: [String: Int] = [:]

        public init(count: Int, bytes: Int64, exact: Bool = true) {
            self.count = count
            self.bytes = bytes
            self.exact = exact
        }

        /// Verilen adların hepsi bu içerikte var mı?
        func covers(_ others: [String]) -> Bool {
            Self.tally(others).allSatisfy { name, count in names[name, default: 0] >= count }
        }

        static func tally(_ names: [String]) -> [String: Int] {
            names.reduce(into: [:]) { $0[$1, default: 0] += 1 }
        }
    }

    struct Entry: Sendable, Hashable {
        let name: String
        let inode: ino_t
    }

    public enum State: Sendable, Equatable {
        case empty
        case full(Contents)
        /// Finder'a sormak için kullanıcının bir kez izin vermesi gerekiyor.
        case needsPermission
        /// Kullanıcı izni reddetti; Ayarlar'dan açması gerekir.
        case denied
        case unknown
    }

    public enum Emptying: Sendable, Equatable {
        case emptied
        case stopped
        /// Onaydan sonra çöpe yeni bir şey girdi; hiçbir şey silinmedi.
        case changed
        /// Bir kısmı ya da hiçbiri silinemedi.
        case failed
    }

    public enum Permission: Sendable { case granted, notAsked, denied, finderClosed }

    let tree: SafeTree
    let finder: FinderTrash
    /// Finder her zaman gerçek çöpü bilir. Sahte ev klasöründe ona hiç sorulmaz.
    let usesFinder: Bool

    public init(tree: SafeTree) {
        self.init(tree: tree, finder: .real, usesFinder: tree.home == SafeTree(home: NSHomeDirectory()).home)
    }

    init(tree: SafeTree, finder: FinderTrash, usesFinder: Bool) {
        self.tree = tree
        self.finder = finder
        self.usesFinder = usesFinder
    }

    /// Çöp doğrudan listelenebiliyor mu? (Tam Disk Erişimi verilmişse evet.)
    public var isReadable: Bool {
        let fd = open(tree.home + "/.Trash", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return false }
        guard let dir = fdopendir(fd) else {
            close(fd)
            return false
        }
        defer { closedir(dir) }
        errno = 0
        _ = readdir(dir)
        return errno == 0
    }

    // MARK: Durum

    public func state() async -> State {
        if isReadable { return directState() }
        guard usesFinder else { return .empty }
        var permission = await finder.permission(false)
        if permission == .finderClosed {
            await finder.wake()
            permission = await finder.permission(false)
        }
        switch permission {
        case .granted:
            switch await finder.read() {
            case .items(let names, _, _) where names.isEmpty: return .empty
            case .items(let names, let bytes, let exact):
                var contents = Contents(count: names.count, bytes: bytes, exact: exact)
                contents.names = Contents.tally(names)
                return .full(contents)
            case .denied: return .denied
            case .unknown: return .unknown
            }
        case .notAsked: return .needsPermission
        case .denied: return .denied
        case .finderClosed: return .unknown
        }
    }

    /// macOS'un izin penceresini gösterir.
    public func askPermission() async {
        guard usesFinder, !isReadable else { return }
        if await finder.permission(true) == .finderClosed {
            await finder.wake()
            _ = await finder.permission(true)
        }
    }

    private static let options = SafeTree.Options(protectWork: false)

    private func directItems() -> [(path: RelativePath, entry: Entry)] {
        let fd = open(tree.home + "/.Trash", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return [] }
        defer { close(fd) }
        // .DS_Store gerçek bir öğe sayılmaz.
        return list(fd).filter { $0 != ".DS_Store" }.compactMap { name in
            guard let path = RelativePath([".Trash", name]), let info = status(fd, name) else { return nil }
            return (path, Entry(name: name, inode: info.st_ino))
        }
    }

    private func directState() -> State {
        let items = directItems()
        guard !items.isEmpty else { return .empty }
        let bytes = items.reduce(Int64(0)) { $0 + tree.run(.measure, $1.path, options: Self.options).bytes }
        var contents = Contents(count: items.count, bytes: bytes)
        contents.entries = Set(items.map(\.entry))
        return .full(contents)
    }

    /// Finder çöpü boşaltırken takılı diskleri de boşaltır. Kullanıcıya bunu
    /// söyleyebilmek için, çöpü olabilecek diğer disklerin adları.
    public func otherDisks() -> [String] {
        guard usesFinder, !isReadable else { return [] }
        let keys: Set<URLResourceKey> = [.volumeIsReadOnlyKey, .volumeIsLocalKey, .volumeIsRootFileSystemKey, .volumeNameKey]
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys), options: [.skipHiddenVolumes]) ?? []
        return volumes.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: keys), values.volumeIsRootFileSystem != true,
                values.volumeIsReadOnly != true, values.volumeIsLocal == true
            else { return nil }
            return values.volumeName
        }
    }

    // MARK: Boşaltma

    /// Yalnızca `confirmed` içindekileri siler. `onCommit`, artık durdurulamayacak
    /// adım başlamadan hemen önce çağrılır.
    public func empty(
        _ confirmed: Contents, isCancelled: @escaping @Sendable () -> Bool = { false },
        onBytes: @Sendable (Int64) -> Void = { _ in }, onCommit: @Sendable () async -> Void = {}
    ) async -> Emptying {
        if isReadable {
            for item in directItems() where confirmed.entries.contains(item.entry) && !isCancelled() {
                _ = tree.run(.delete, item.path, options: Self.options, isCancelled: isCancelled, onBytes: onBytes)
            }
            if !directItems().contains(where: { confirmed.entries.contains($0.entry) }) { return .emptied }
            return isCancelled() ? .stopped : .failed
        }
        guard usesFinder, case .items(let names, let before, _) = await finder.read() else { return .failed }
        if names.isEmpty { return .emptied }
        guard confirmed.covers(names) else { return .changed }
        if isCancelled() { return .stopped }
        await onCommit()
        if await finder.empty(names.count) { return .changed }
        guard case .items(let left, let after, _) = await finder.read() else { return .failed }
        onBytes(max(before - after, 0))
        return left.contains { confirmed.names[$0] != nil } ? .failed : .emptied
    }

    /// Önceki bir boşaltma yarıda kesildiyse Finder'ın uyarı ayarını geri açar.
    public func repairFinderSetting() async {
        guard usesFinder else { return }
        await finder.repair()
    }
}

/// Finder ile konuşan parça. Testlerde sahtesi takılır.
struct FinderTrash: Sendable {
    enum Reading: Sendable {
        case items([String], bytes: Int64, exact: Bool)
        case denied, unknown
    }

    var permission: @Sendable (_ ask: Bool) async -> TrashBin.Permission
    var wake: @Sendable () async -> Void
    var read: @Sendable () async -> Reading
    /// Çöpte `limit` öğeden fazlası varsa hiçbir şey silmez ve `true` döner.
    var empty: @Sendable (_ limit: Int) async -> Bool
    var repair: @Sendable () async -> Void

    static let real = FinderTrash(permission: askSystem, wake: openFinder, read: readFinder, empty: emptyFinder, repair: restoreWarning)

    // MARK: Okuma

    /// Dosya adlarında bulunamayacak bir ayraç.
    private static let separator = "\u{1F}"

    static let readScript = """
        with timeout of 60 seconds
          tell application "Finder"
            set allNames to name of every item of trash
            set n to count of allNames
            if n is 0 then return "0"
            set total to 0
            set exact to 1
            repeat with s in (get physical size of every item of trash)
              try
                set total to total + (s as real)
              on error
                set exact to 0
              end try
            end repeat
          end tell
          set AppleScript's text item delimiters to (character id 31)
          return (n as text) & (character id 31) & ((total / 4096) as integer as text) & (character id 31) & (exact as text) & (character id 31) & (allNames as text)
        end timeout
        """

    static func parse(_ output: String) -> Reading {
        if output == "0" { return .items([], bytes: 0, exact: true) }
        let parts = output.components(separatedBy: separator)
        guard parts.count >= 4, let count = Int(parts[0]), let blocks = Int64(parts[1]), parts.count - 3 == count else { return .unknown }
        return .items(Array(parts[3...]), bytes: blocks * 4096, exact: parts[2] == "1")
    }

    private static let readFinder: @Sendable () async -> Reading = {
        let answer = await AppleScript.run(readScript)
        guard answer.succeeded else { return answer.wasDenied ? .denied : .unknown }
        return parse(answer.output)
    }

    // MARK: Boşaltma

    // Finder'ın kendi "emin misin" penceresi, biz zaten sorduğumuz için geçici
    // olarak kapatılıp eski haline getirilir.
    static let emptyScript = """
        on run argv
          set most to (item 1 of argv) as integer
          tell application "Finder"
            set n to count of items of trash
            if n is 0 then return "bos"
            if n > most then return "yeni"
            set old to warns before emptying of trash
            try
              set warns before emptying of trash to false
              with timeout of 1800 seconds
                empty trash
              end timeout
            on error m number e
              set warns before emptying of trash to old
              error m number e
            end try
            set warns before emptying of trash to old
          end tell
          return "tamam"
        end run
        """

    private static let warningKey = "finderUyarisiGeriAcilacak"

    private static let emptyFinder: @Sendable (Int) async -> Bool = { limit in
        let warns = await AppleScript.run("tell application \"Finder\" to get warns before emptying of trash")
        if warns.output == "true" { UserDefaults.standard.set(true, forKey: warningKey) }
        let answer = await AppleScript.run(emptyScript, arguments: [String(limit)])
        if answer.succeeded { UserDefaults.standard.removeObject(forKey: warningKey) } else { await restoreWarning() }
        return answer.succeeded && answer.output == "yeni"
    }

    private static let restoreWarning: @Sendable () async -> Void = {
        guard UserDefaults.standard.bool(forKey: warningKey), await askSystem(false) == .granted else { return }
        let answer = await AppleScript.run("tell application \"Finder\" to set warns before emptying of trash to true")
        if answer.succeeded { UserDefaults.standard.removeObject(forKey: warningKey) }
    }

    // MARK: İzin

    private static let askSystem: @Sendable (Bool) async -> TrashBin.Permission = { ask in
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let finder = NSAppleEventDescriptor(bundleIdentifier: "com.apple.finder")
                guard let target = finder.aeDesc else { return continuation.resume(returning: .finderClosed) }
                switch Int(AEDeterminePermissionToAutomateTarget(target, typeWildCard, typeWildCard, ask)) {
                case Int(noErr): continuation.resume(returning: .granted)
                case Int(errAEEventNotPermitted): continuation.resume(returning: .denied)
                case Int(procNotFound): continuation.resume(returning: .finderClosed)
                default: continuation.resume(returning: .notAsked)
                }
            }
        }
    }

    private static let openFinder: @Sendable () async -> Void = {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder") else { return }
        let settings = NSWorkspace.OpenConfiguration()
        settings.activates = false
        _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: settings)
        try? await Task.sleep(for: .seconds(1.5))
    }
}

/// Sabit metinli betikleri çalıştırır. Dosya adları betiğin içine asla
/// yazılmaz, yalnızca ayrı parametre olarak geçirilir.
enum AppleScript {
    struct Answer: Sendable {
        let succeeded: Bool
        let output: String
        let error: String
        var wasDenied: Bool { error.contains("-1743") }
        var wasCancelled: Bool { error.contains("-128") }
    }

    static func run(_ script: String, arguments: [String] = []) async -> Answer {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = ["-e", script] + arguments
                let out = Pipe()
                let err = Pipe()
                process.standardOutput = out
                process.standardError = err
                process.standardInput = FileHandle.nullDevice
                do { try process.run() } catch {
                    return continuation.resume(returning: Answer(succeeded: false, output: "", error: "\(error)"))
                }
                let output = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                let error = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                process.waitUntilExit()
                // Yalnızca osascript'in eklediği son satır sonu atılır; adlar bozulmaz.
                continuation.resume(
                    returning: Answer(
                        succeeded: process.terminationStatus == 0,
                        output: output.hasSuffix("\n") ? String(output.dropLast()) : output, error: error))
            }
        }
    }
}
