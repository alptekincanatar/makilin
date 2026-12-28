import Foundation
import Testing

@testable import MakilinCore

/// Gerçek Finder'ın yerine geçen, bellekteki çöp.
private final class FakeFinder: @unchecked Sendable {
    private let lock = NSLock()
    private var _names: [String]
    private var _permission: TrashBin.Permission
    private var _emptied = 0
    /// Boşaltmaya direnen (kilitli) öğeler.
    var stuck: Set<String> = []
    var breaks = false
    var wakes = false

    init(_ names: [String], permission: TrashBin.Permission = .granted) {
        _names = names
        _permission = permission
    }

    var names: [String] { lock.withLock { _names } }
    var emptied: Int { lock.withLock { _emptied } }
    func add(_ name: String) { lock.withLock { _names.append(name) } }

    var part: FinderTrash {
        FinderTrash(
            permission: { _ in self.lock.withLock { self._permission } },
            wake: { self.lock.withLock { if self.wakes { self._permission = .granted } } },
            read: {
                if self.breaks { return .unknown }
                let names = self.names
                return .items(names, bytes: Int64(names.count) * 1000, exact: true)
            },
            empty: { limit in
                self.lock.withLock {
                    guard self._names.count <= limit else { return true }
                    self._emptied += 1
                    self._names = self._names.filter { self.stuck.contains($0) }
                    return false
                }
            },
            repair: {})
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Int64 = 0
    func add(_ n: Int64) { lock.withLock { value += n } }
    var total: Int64 { lock.withLock { value } }
}

@Suite("Çöp Sepeti")
struct TrashTests {
    private func contents(_ bin: TrashBin) async throws -> TrashBin.Contents {
        guard case .full(let contents) = await bin.state() else { throw CocoaError(.fileNoSuchFile) }
        return contents
    }

    /// .Trash klasörü olmayan ev: doğrudan okunamaz, Finder yolu kullanılır.
    private func finderBin(_ box: Sandbox, _ finder: FakeFinder) -> TrashBin {
        TrashBin(tree: box.tree, finder: finder.part, usesFinder: true)
    }

    // MARK: Doğrudan

    @Test("Onaydan sonra çöpe giren dosya silinmez")
    func keepsLateArrivals() async throws {
        let box = try Sandbox()
        try box.file(".Trash/eski.mov", bytes: 5000)
        let bin = TrashBin(tree: box.tree)
        let confirmed = try await contents(bin)
        try box.file(".Trash/teklif.psd", bytes: 5000)
        #expect(await bin.empty(confirmed) == .emptied)
        #expect(!box.exists(".Trash/eski.mov"))
        #expect(box.exists(".Trash/teklif.psd"))
    }

    @Test("Aynı adla gelen başka bir dosya da silinmez")
    func keepsReplaced() async throws {
        let box = try Sandbox()
        try box.file(".Trash/a.txt", bytes: 100)
        let bin = TrashBin(tree: box.tree)
        let confirmed = try await contents(bin)
        try FileManager.default.moveItem(at: box.home.appendingPathComponent(".Trash/a.txt"), to: box.home.appendingPathComponent("a.txt"))
        try box.file(".Trash/a.txt", bytes: 200)
        #expect(await bin.empty(confirmed) == .emptied)
        #expect(box.exists(".Trash/a.txt"))
        #expect(box.exists("a.txt"))
    }

    @Test("Bağlar ve oturum adlı klasörler de boşalır, bağın hedefi kalır")
    func emptiesOddNames() async throws {
        let box = try Sandbox()
        try box.link(".Trash/bag", to: box.outside)
        for name in ["Extensions", "Sessions", "databases", "com.1password.1password", "is.app"] {
            try box.file(".Trash/\(name)/x", bytes: 1000)
        }
        let bin = TrashBin(tree: box.tree)
        let confirmed = try await contents(bin)
        #expect(confirmed.count == 6)
        #expect(await bin.empty(confirmed) == .emptied)
        #expect(await bin.state() == .empty)
        #expect(FileManager.default.fileExists(atPath: box.outside.path))
    }

    @Test("Durdurulursa kalanlar yerinde durur ve bunu söyler")
    func stopsDirect() async throws {
        let box = try Sandbox()
        for n in 0..<5 { try box.file(".Trash/\(n)", bytes: 1000) }
        let bin = TrashBin(tree: box.tree)
        let confirmed = try await contents(bin)
        let done = Counter()
        #expect(await bin.empty(confirmed, isCancelled: { done.total > 0 }, onBytes: { done.add($0) }) == .stopped)
        #expect(try await contents(bin).count == 4)
    }

    @Test("Sahte ev klasöründe gerçek Finder'a hiç sorulmaz")
    func neverAsksRealFinder() async throws {
        let box = try Sandbox()
        let bin = TrashBin(tree: box.tree)
        #expect(!bin.usesFinder)
        #expect(await bin.state() == .empty)
        #expect(await bin.empty(.init(count: 3, bytes: 3)) == .failed)
    }

    // MARK: Finder üzerinden

    @Test("Finder: onaylananlar boşalır, kazanılan yer doğru yazılır")
    func finderEmpties() async throws {
        let box = try Sandbox()
        let finder = FakeFinder(["a", "b"])
        let bin = finderBin(box, finder)
        let confirmed = try await contents(bin)
        let freed = Counter()
        #expect(await bin.empty(confirmed, onBytes: { freed.add($0) }) == .emptied)
        #expect(freed.total == 2000)
        #expect(finder.emptied == 1)
    }

    @Test("Finder: onaydan sonra yeni öğe geldiyse hiçbir şey silinmez")
    func finderRefusesLateArrivals() async throws {
        let box = try Sandbox()
        let finder = FakeFinder(["a", "b"])
        let bin = finderBin(box, finder)
        let confirmed = try await contents(bin)
        finder.add("teklif.psd")
        #expect(await bin.empty(confirmed) == .changed)
        #expect(finder.names.count == 3)
        #expect(finder.emptied == 0)
    }

    @Test("Finder: sayı aynı kalsa da içerik değiştiyse silinmez")
    func finderRefusesSwapped() async throws {
        let box = try Sandbox()
        let before = FakeFinder(["a", "b"])
        let confirmed = try await contents(finderBin(box, before))
        let after = FakeFinder(["a", "teklif.psd"])
        #expect(await finderBin(box, after).empty(confirmed) == .changed)
        #expect(after.emptied == 0)
        // Aynı addan ikinci bir tane gelmesi de değişikliktir.
        let twin = FakeFinder(["a", "a"])
        #expect(await finderBin(box, twin).empty(confirmed) == .changed)
    }

    @Test("Finder: son anda giren öğe boşaltmayı durdurur")
    func finderLastMoment() async throws {
        let box = try Sandbox()
        let finder = FakeFinder(["a"])
        let bin = finderBin(box, finder)
        let confirmed = try await contents(bin)
        let result = await bin.empty(confirmed, onCommit: { finder.add("teklif.psd") })
        #expect(result == .changed)
        #expect(finder.names == ["a", "teklif.psd"])
    }

    @Test("Finder: başlamadan durdurulursa hiçbir şey silinmez")
    func finderStops() async throws {
        let box = try Sandbox()
        let finder = FakeFinder(["a"])
        let bin = finderBin(box, finder)
        let confirmed = try await contents(bin)
        #expect(await bin.empty(confirmed, isCancelled: { true }) == .stopped)
        #expect(finder.emptied == 0)
    }

    @Test("Finder: yarım kalan boşaltma ne kadar açtığını söyler, okunamayan başarı sayılmaz")
    func finderPartial() async throws {
        let box = try Sandbox()
        let finder = FakeFinder(["a", "b", "kilitli"])
        finder.stuck = ["kilitli"]
        let bin = finderBin(box, finder)
        let confirmed = try await contents(bin)
        let freed = Counter()
        #expect(await bin.empty(confirmed, onBytes: { freed.add($0) }) == .failed)
        #expect(freed.total == 2000)
        finder.breaks = true
        #expect(await bin.empty(confirmed) == .failed)
        #expect(await bin.state() == .unknown)
    }

    @Test("Finder kapalıysa açılır, izin durumu doğru okunur")
    func permissions() async throws {
        let box = try Sandbox()
        let asleep = FakeFinder(["a"], permission: .finderClosed)
        asleep.wakes = true
        #expect(try await contents(finderBin(box, asleep)).count == 1)
        #expect(await finderBin(box, FakeFinder([], permission: .notAsked)).state() == .needsPermission)
        #expect(await finderBin(box, FakeFinder([], permission: .denied)).state() == .denied)
        #expect(await finderBin(box, FakeFinder([])).state() == .empty)
    }

    @Test("Finder'ın cevabı satır sonu ve virgül içeren adlarla da çözülür")
    func parses() {
        let s = "\u{1F}"
        guard case .items(let names, let bytes, let exact) = FinderTrash.parse("3\(s)2\(s)1\(s)a, b\(s)c\nd\(s) e ") else {
            Issue.record("çözülemedi")
            return
        }
        #expect(names == ["a, b", "c\nd", " e "])
        #expect(bytes == 8192 && exact)
        guard case .items(let none, _, _) = FinderTrash.parse("0"), none.isEmpty else {
            Issue.record("boş çözülemedi")
            return
        }
        for bad in ["", "2\(s)1\(s)1\(s)a", "x\(s)1\(s)1\(s)a"] {
            guard case .unknown = FinderTrash.parse(bad) else {
                Issue.record("kabul edilmemeliydi: \(bad)")
                return
            }
        }
    }
}

@Suite("Denetimde bulunanlar")
struct ReviewTests {
    let day: TimeInterval = 86_400

    @Test("Bağlar yaş ve uzantı sınırına uyar")
    func linksRespectFilters() throws {
        let box = try Sandbox()
        try box.link("Library/Caches/com.ornek.x/bag", to: box.outside)
        let path = try #require(RelativePath("Library/Caches/com.ornek.x"))
        _ = box.tree.run(.delete, path, options: .init(minAge: 7 * day))
        #expect(box.exists("Library/Caches/com.ornek.x/bag"))
        _ = box.tree.run(.delete, path, options: .init(onlyExtensions: ["log"]))
        #expect(box.exists("Library/Caches/com.ornek.x/bag"))
    }

    @Test("Oturum klasörleri silinen klasörün derininde de kalır", arguments: ["IndexedDB", "Local Storage", "cookies", "Service Worker", "Sessions"])
    func keepsNestedSessions(_ name: String) throws {
        let box = try Sandbox()
        try box.file("Library/Caches/com.ornek.x/Cache/a/\(name)/1", bytes: 1000)
        try box.file("Library/Caches/com.ornek.x/Cache/a/2", bytes: 1000)
        let path = try #require(RelativePath("Library/Caches/com.ornek.x/Cache"))
        #expect(box.tree.run(.delete, path).protected == 1)
        #expect(box.exists("Library/Caches/com.ornek.x/Cache/a/\(name)/1"))
        #expect(!box.exists("Library/Caches/com.ornek.x/Cache/a/2"))
    }

    @Test("Silme sürerken program açılırsa bırakır, her kalem bittiğinde haber verir")
    func stopsWhenAppOpens() throws {
        let box = try Sandbox()
        for n in 0..<400 { try box.file("Library/Caches/com.ornek.x/Cache/\(n)", bytes: 100) }
        let path = try #require(RelativePath("Library/Caches/com.ornek.x/Cache"))
        let item = CleanItem(
            id: "x", group: .apps, name: "Örnek", owners: ["com.ornek.x"], bundleID: nil,
            parts: [.init(path: path, options: .init())], bytes: 40_000, files: 400)
        let deleted = Counter()
        let finished = Counter()
        let cleaner = Cleaner(
            tree: box.tree, running: { RunningApps(bundleIDs: deleted.total > 0 ? ["com.ornek.x"] : []) }, isOpen: { _ in false })
        let results = cleaner.clean([item], onBytes: { _ in
            deleted.add(1)
            Thread.sleep(forTimeInterval: 0.01)
        }, onFinish: { _ in finished.add(1) })
        #expect(results.first?.verdict == .partly)
        #expect(deleted.total < 200)
        #expect(finished.total == 1)
    }

    @Test("Firefox'un öbür sürümleri açıkken önbelleğe dokunulmaz", arguments: ["org.mozilla.firefoxdeveloperedition", "org.mozilla.nightly"])
    func firefoxEditions(_ id: String) throws {
        let firefox = try #require(Catalog.entries.first { $0.id == "firefox" })
        #expect(RunningApps(bundleIDs: [id]).contains(anyOf: firefox.owners))
    }

    @Test("İçine sonradan iş kaydedilen klasör taşınmaz, yok olan ayrıca söylenir")
    func refusesChangedFolder() throws {
        let box = try Sandbox()
        try box.file("Downloads/is/alt/a.bin", bytes: 5000, daysOld: 5)
        try box.file("Downloads/giden.bin", bytes: 5000)
        let files = FileFinder(home: box.home.path).downloads().files
        let folder = try #require(files.first { $0.name == "is" })
        let gone = try #require(files.first { $0.name == "giden.bin" })
        try box.file("Downloads/is/alt/yeni.psd", bytes: 9000)
        try FileManager.default.removeItem(at: gone.url)
        let mover = TrashMover(home: box.home.path)
        #expect(throws: TrashMover.Failure.changed) { try mover.moveToTrash(folder) }
        #expect(throws: TrashMover.Failure.missing) { try mover.moveToTrash(gone) }
        #expect(box.exists("Downloads/is/alt/yeni.psd"))
    }

    @Test("Geri al, çöpte aynı adla duran başka dosyayı getirmez")
    func undoChecksIdentity() throws {
        let box = try Sandbox()
        let trashed = try box.file(".Trash/teklif.pdf", bytes: 100)
        let real = try #require(FileIdentity.read(trashed.path)?.info)
        func moved(_ inode: ino_t) -> TrashMover.Moved {
            .init(original: box.home.appendingPathComponent("teklif.pdf"), inTrash: trashed, bytes: 100, device: real.st_dev, inode: inode)
        }
        #expect(TrashMover.putBack(moved(real.st_ino + 1)) == .failed)
        #expect(box.exists(".Trash/teklif.pdf"))
        #expect(TrashMover.putBack(moved(real.st_ino)) == .restored)
        #expect(box.exists("teklif.pdf"))
    }

    @Test("Çöpteyken içi eksilen klasör geri alınınca bunu söyler", arguments: [false, true], [false, true])
    func undoReportsLoss(_ loses: Bool, _ finderLooked: Bool) throws {
        let box = try Sandbox()
        try box.file("Downloads/is/a.bin", bytes: 3000)
        try box.file("Downloads/is/b.bin", bytes: 9000)
        let file = try #require(FileFinder(home: box.home.path).downloads().files.first)
        let trashed = box.home.appendingPathComponent(".Trash/is")
        try FileManager.default.createDirectory(at: trashed.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: file.url, to: trashed)
        if loses { try FileManager.default.removeItem(at: trashed.appendingPathComponent("a.bin")) }
        // Finder, içine bakılan klasöre kendi dosyasını yazar.
        if finderLooked { try Data(count: 6148).write(to: trashed.appendingPathComponent(".DS_Store")) }
        let info = try #require(FileIdentity.read(trashed.path)?.info)
        let moved = TrashMover.Moved(
            original: file.url, inTrash: trashed, bytes: file.bytes, device: info.st_dev, inode: info.st_ino, folderState: file.folderState)
        #expect(TrashMover.putBack(moved) == (loses ? .incomplete : .restored))
        #expect(box.exists("Downloads/is/b.bin"))
    }

    @Test("Finder'da içine bakılan klasör değişmiş sayılmaz, içine dosya konan sayılır")
    func lookingInsideIsNotAChange() throws {
        let box = try Sandbox()
        try box.file("Downloads/is/a.bin", bytes: 9000)
        let file = try #require(FileFinder(home: box.home.path).downloads().files.first)
        let mover = TrashMover(home: box.home.path)
        // Klasörün tarihi kesin değişsin.
        var times = [timeval(tv_sec: 1, tv_usec: 0), timeval(tv_sec: 1, tv_usec: 0)]
        try Data(count: 6148).write(to: file.url.appendingPathComponent(".DS_Store"))
        #expect(utimes(file.url.path, &times) == 0)
        try mover.check(file)
        // Boş ve eski tarihli bir dosya bile fark edilir.
        try box.file("Downloads/is/yeni.txt", bytes: 0)
        #expect(utimes(file.url.path + "/yeni.txt", &times) == 0)
        #expect(throws: TrashMover.Failure.changed) { try mover.check(file) }
    }

    @Test("Proje yan klasördeyse çekimler yine işaretlenir")
    func marksSiblingFootage() throws {
        let box = try Sandbox()
        try box.file("Desktop/Kampanya/01_Proje/film.prproj", bytes: 1000)
        try box.file("Desktop/Kampanya/02_Cekim/gun1/clip.mov", bytes: 900_000)
        try box.file("Desktop/tek.mov", bytes: 800_000)
        let files = FileFinder(home: box.home.path).bigFiles(minimum: 500_000).files
        #expect(files.map(\.name) == ["clip.mov", "tek.mov"])
        #expect(files.map(\.nearProject) == [true, false])
    }

    @Test("Türkçe kurtarma ve yedek adları korunur", arguments: ["Kurtarılan işler", "2. Yedeği", "Kaydedilmemiş", "taslağım", "Otomatik kayıt"])
    func turkishNames(_ name: String) { #expect(Protection.isPrecious(name: name)) }

    @Test("Gün sayısı takvime göre hesaplanır")
    func calendarDays() {
        let calendar = Calendar.current
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 9))!
        let evening = calendar.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 18))!
        #expect(Format.ago(evening, now: now) == "dün")
        #expect(Format.ago(calendar.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 0, minute: 5))!, now: now) == "bugün")
        #expect(Format.ago(calendar.date(byAdding: .day, value: -364, to: now)!, now: now) == "11 ay önce")
        #expect(Format.ago(calendar.date(byAdding: .day, value: -365, to: now)!, now: now) == "1 yıl önce")
    }
}
