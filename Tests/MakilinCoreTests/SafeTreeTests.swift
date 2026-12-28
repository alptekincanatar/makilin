import Darwin
import Foundation
import Testing

@testable import MakilinCore

@Suite("Silme motoru")
struct SafeTreeTests {
    @Test("Önbelleği siler, boyutu ölçümle aynı çıkar")
    func deletesWhatItMeasured() throws {
        let box = try Sandbox()
        try box.file("Library/Caches/com.a.b/fsCachedData/1", bytes: 100_000)
        try box.file("Library/Caches/com.a.b/fsCachedData/alt/2", bytes: 50_000)
        let target = box.path("Library/Caches/com.a.b/fsCachedData")

        let measured = box.tree.run(.measure, target)
        #expect(measured.files == 2)
        #expect(measured.bytes >= 150_000)
        #expect(box.exists("Library/Caches/com.a.b/fsCachedData/1"))

        let deleted = box.tree.run(.delete, target)
        #expect(deleted == measured)
        #expect(!box.exists("Library/Caches/com.a.b/fsCachedData"))
        #expect(box.exists("Library/Caches/com.a.b"))
    }

    @Test("Bağların gösterdiği yere asla dokunmaz")
    func neverFollowsLinks() throws {
        let box = try Sandbox()
        let precious = try box.file("is.bin", in: box.outside)
        // İçerideki bağ: yalnızca bağ kalkar.
        try box.file("Library/Caches/com.a.b/x/1")
        try box.link("Library/Caches/com.a.b/x/kacak", to: box.outside)
        // Hedefin kendisi bağ.
        try box.link("Library/Caches/com.c.d", to: box.outside)

        _ = box.tree.run(.delete, box.path("Library/Caches/com.a.b/x"))
        _ = box.tree.run(.delete, box.path("Library/Caches/com.c.d"))
        #expect(FileManager.default.fileExists(atPath: precious.path))
        #expect(!box.exists("Library/Caches/com.a.b/x"))
        #expect(box.exists("Library/Caches/com.c.d"))
    }

    @Test("Üst klasörlerden biri bağsa hiçbir şey silmez")
    func refusesLinkedParents() throws {
        let box = try Sandbox()
        try box.file("com.a.b/veri/1", in: box.outside)
        try box.link("Library/Caches", to: box.outside)
        #expect(box.tree.expand("Library/Caches/com.a.b/veri").isEmpty)
        let result = box.tree.run(.delete, box.path("Library/Caches/com.a.b/veri"))
        #expect(result.files == 0)
        #expect(FileManager.default.fileExists(atPath: box.outside.appendingPathComponent("com.a.b/veri/1").path))
    }

    @Test("İzin verilen bölgelerin dışını reddeder", arguments: [
        "Documents/tez.docx", "Desktop/x", "Library/Caches", "Library", "Library/Application Support/Figma",
        "Library/Preferences/com.a.plist", "Library/Mail/V10", "Library/Mobile Documents/x/y", ".ssh/id_rsa",
        "Pictures/a/b/c", ".Trash", "Library/Keychains/login.keychain-db", "Library/Containers/com.a/Data/Documents/x/y",
    ])
    func refusesOutsideZones(_ path: String) throws {
        let box = try Sandbox()
        try box.file(path + "/deneme")
        let result = box.tree.run(.delete, box.path(path))
        #expect(result.files == 0)
        #expect(box.exists(path + "/deneme"))
    }

    @Test("Geçersiz yollar hiç oluşturulamaz", arguments: [
        "", "/", "..", "a/../b", "Library/Caches/", "/Library/Caches/x", "a//b", "./a", "a/\u{0}b", "a/b\n",
    ])
    func rejectsBadPaths(_ path: String) {
        #expect(RelativePath(path) == nil)
    }

    @Test("Önbellekteki kurtarma ve çalışma dosyaları kalır", arguments: [
        "InDesign Recovery/a.dat", "AutoRecover/b.bin", "InDesign SavedData", "musteri.psd", "Teklif.INDD",
        "yedek-2026/eski.bin", "Adobe Premiere Pro Auto-Save/p", "draft/1", "film.prproj", "liste.xlsx",
    ])
    func keepsWork(_ path: String) throws {
        let box = try Sandbox()
        try box.file("Library/Caches/Adobe/X/" + path)
        try box.file("Library/Caches/Adobe/X/cop.bin")
        let result = box.tree.run(.delete, box.path("Library/Caches/Adobe/X"))
        #expect(box.exists("Library/Caches/Adobe/X/" + path))
        #expect(!box.exists("Library/Caches/Adobe/X/cop.bin"))
        #expect(result.protected >= 1)
        #expect(result.failed == 0)
    }

    @Test("Yaş sınırı yeni dosyaları korur")
    func respectsAge() throws {
        let box = try Sandbox()
        try box.file("Library/Logs/App/eski.log", daysOld: 40)
        try box.file("Library/Logs/App/yeni.log")
        let result = box.tree.run(.delete, box.path("Library/Logs/App"), options: .init(minAge: 7 * 86_400))
        #expect(result.files == 1)
        #expect(!box.exists("Library/Logs/App/eski.log"))
        #expect(box.exists("Library/Logs/App/yeni.log"))
        #expect(result.failed == 0)
    }

    @Test("Klasörün kendisini bırakıp içini boşaltabilir")
    func keepsRoot() throws {
        let box = try Sandbox()
        try box.file("Library/Caches/com.a.b/ic/1")
        _ = box.tree.run(.delete, box.path("Library/Caches/com.a.b"), options: .init(keepRoot: true))
        #expect(box.exists("Library/Caches/com.a.b"))
        #expect(!box.exists("Library/Caches/com.a.b/ic"))
    }

    @Test("Çöpteki belgeler de silinir, bağın hedefi kalır")
    func trashIgnoresWorkProtection() throws {
        let box = try Sandbox()
        let precious = try box.file("asil.psd", in: box.outside)
        try box.file(".Trash/eski.psd")
        try box.link(".Trash/kisayol", to: precious)
        let options = SafeTree.Options(protectWork: false)
        for item in box.tree.expand(".Trash/*") { _ = box.tree.run(.delete, item, options: options) }
        #expect(!box.exists(".Trash/eski.psd"))
        #expect(FileManager.default.fileExists(atPath: precious.path))
    }

    @Test("Kalıplar yalnızca tek klasör adı içinde eşleşir")
    func globs() throws {
        let box = try Sandbox()
        try box.file("Library/Caches/com.adobe.PremierePro.26/m/1")
        try box.file("Library/Caches/com.adobe.PremierePro.25/m/1")
        try box.file("Library/Caches/com.adobe.Photoshop/m/1")
        #expect(box.tree.expand("Library/Caches/com.adobe.PremierePro.*/m").count == 2)
        #expect(box.tree.expand("Library/*/m").isEmpty)
        #expect(Glob.matches("abcabc", "a*c*c"))
        #expect(!Glob.matches("ab", "ab*b"))
        #expect(!Glob.matches("xab", "a*"))
    }

    @Test("Silinemeyen dosya bildirilir, gerisi devam eder")
    func reportsFailures() throws {
        let box = try Sandbox()
        try box.file("Library/Caches/com.a.b/x/1")
        try box.file("Library/Caches/com.a.b/x/saltokunur/2")
        let folder = box.home.appendingPathComponent("Library/Caches/com.a.b/x/saltokunur").path
        #expect(chmod(folder, 0o555) == 0)
        defer { chmod(folder, 0o755) }
        let result = box.tree.run(.delete, box.path("Library/Caches/com.a.b/x"))
        #expect(result.failed == 1)
        #expect(result.files == 1)
    }

    @Test("Finder'da kilitlenmiş dosyanın kilidini açmaz")
    func keepsLocked() throws {
        let box = try Sandbox()
        let locked = try box.file("Library/Caches/com.a.b/x/kilitli")
        #expect(chflags(locked.path, UInt32(UF_IMMUTABLE)) == 0)
        defer { chflags(locked.path, 0) }
        let result = box.tree.run(.delete, box.path("Library/Caches/com.a.b/x"))
        #expect(result.protected == 1)
        #expect(result.failed == 0)
        #expect(box.exists("Library/Caches/com.a.b/x/kilitli"))
    }

    @Test("Yasak listesi her kuraldan üstündür", arguments: [
        "Library/Caches/Adobe InDesign/Version 22.0", "Library/Caches/ADOBE INDESIGN/x",
        "Library/Caches/com.spotify.client", "Library/Caches/com.apple.finder", "Library/Caches/CloudKit",
        "Library/Application Support/Google/Chrome/Default/IndexedDB",
        "Library/Application Support/Google/Chrome/Default/Service Worker/CacheStorage",
        "Library/Application Support/Figma/DesktopProfile/v44/Local Storage",
        "Library/Application Support/Google/DriveFS/123", "Library/Application Support/MobileSync/Backup/a",
        "Library/Logs/Makilin", "Library/Logs/com.openai.codex", "Library/Caches/com.crowdstrike.falcon",
        "Library/Caches/io.tailscale.ipn.macsys", "Library/Containers/com.apple.mail/Data/Library/Caches/x",
        "Library/Group Containers/group.net.whatsapp.WhatsApp.shared/Library/Caches/x",
    ])
    func denyListWins(_ path: String) throws {
        let box = try Sandbox()
        try box.file(path + "/deneme.bin")
        #expect(box.tree.run(.delete, box.path(path)).files == 0)
        #expect(box.exists(path + "/deneme.bin"))
    }

    @Test("Kayıt klasöründe yalnızca kayıt uzantıları silinir, klasörler kalır")
    func onlyExtensions() throws {
        let box = try Sandbox()
        try box.file("Library/Logs/App/a.log", daysOld: 30)
        try box.file("Library/Logs/App/oturum.jsonl", daysOld: 30)
        let result = box.tree.run(
            .delete, box.path("Library/Logs/App"), options: .init(minAge: 7 * 86_400, onlyExtensions: ["log"]))
        #expect(result.files == 1)
        #expect(box.exists("Library/Logs/App/oturum.jsonl"))
        #expect(box.exists("Library/Logs/App"))
    }

    @Test("İptal edilince durur")
    func cancels() throws {
        let box = try Sandbox()
        for index in 0..<20 { try box.file("Library/Caches/com.a.b/x/\(index)") }
        var seen = 0
        _ = box.tree.run(.delete, box.path("Library/Caches/com.a.b/x"), isCancelled: { seen >= 5 }, onBytes: { _ in seen += 1 })
        #expect(seen == 5)
    }
}

@Suite("Biçimlendirme")
struct FormatTests {
    @Test func sizes() {
        #expect(Format.size(0) == "0 KB")
        #expect(Format.size(1_500_000) == "2 MB")
        #expect(Format.size(12_440_000_000) == "12,4 GB")
        #expect(Format.size(164_000_000_000) == "164 GB")
        #expect(Format.size(999_900_000) == "1 GB")
        #expect(Format.size(1_250_000_000_000) == "1,2 TB" || Format.size(1_250_000_000_000) == "1,3 TB")
        #expect(Format.percent(0.834) == "%83")
    }
}
