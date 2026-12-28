import Foundation
import Testing

@testable import MakilinCore

private let megabyte = 1_100_000

@Suite("Tarama ve temizlik")
struct CleaningTests {
    func scanner(_ box: Sandbox, full: Bool = false) -> CacheScanner {
        CacheScanner(tree: box.tree, hasFullAccess: full, appName: { _ in nil })
    }

    func cleaner(_ box: Sandbox, open: Set<String> = [], busy: Bool = false) -> Cleaner {
        Cleaner(tree: box.tree, running: { RunningApps(bundleIDs: open) }, isOpen: { _ in busy })
    }

    @Test("Tanımadığı klasörü listeye bile almaz")
    func ignoresUnknown() async throws {
        let box = try Sandbox()
        try box.file("Library/Caches/gokki/horzum-1202/kapak.bin", bytes: megabyte)
        try box.file("Library/Caches/Adobe InDesign-yedek-2026-10-14/InDesign SavedData", bytes: megabyte)
        try box.file("Library/Caches/ms-playwright/chrome", bytes: megabyte)
        try box.file("Library/Caches/com.apple.finder/Cache.db", bytes: megabyte)
        try box.file("Library/Caches/com.ornek.uygulama/ozel-veri/1", bytes: megabyte)
        #expect(await scanner(box).scan().isEmpty)
    }

    @Test("Photoshop'un şişen yapay zekâ önbelleğini bulur ve siler")
    func photoshop() async throws {
        let box = try Sandbox()
        let cache = "Library/Caches/com.adobe.Photoshop"
        try box.file("\(cache)/com.apple.e5rt.e5bundlecache/25D/A/model", bytes: 5 * megabyte)
        try box.file("\(cache)/fsCachedData/1", bytes: megabyte)
        try box.file("\(cache)/bilinmeyen/2", bytes: megabyte)
        let items = await scanner(box).scan()
        #expect(items.count == 1)
        let item = try #require(items.first)
        #expect(item.group == .design)
        #expect(item.bytes >= Int64(6 * megabyte))

        let result = cleaner(box).clean(items)
        #expect(result.first?.verdict == .cleaned)
        #expect(result.first?.bytes == item.bytes)
        #expect(!box.exists("\(cache)/com.apple.e5rt.e5bundlecache"))
        #expect(box.exists("\(cache)/bilinmeyen/2"))
    }

    @Test("Aynı önbellek başka programda silinmez")
    func modelCacheOnlyForAdobe() async throws {
        let box = try Sandbox()
        try box.file("Library/Caches/com.ornek.ocr/com.apple.e5rt.e5bundlecache/a", bytes: megabyte)
        #expect(await scanner(box).scan().isEmpty)
    }

    @Test("Program açıksa dokunmaz")
    func skipsOpenApps() async throws {
        let box = try Sandbox()
        try box.file("Library/Caches/com.adobe.Photoshop/fsCachedData/1", bytes: 2 * megabyte)
        let items = await scanner(box).scan()
        let result = cleaner(box, open: ["com.adobe.photoshop"]).clean(items)
        #expect(result.first?.verdict == .skippedOpen)
        #expect(result.first?.bytes == 0)
        #expect(box.exists("Library/Caches/com.adobe.Photoshop/fsCachedData/1"))
    }

    @Test("Veritabanı bir süreçte açıksa dokunmaz")
    func skipsOpenDatabases() async throws {
        let box = try Sandbox()
        try box.file("Library/Caches/com.ornek.uygulama/Cache.db", bytes: 2 * megabyte)
        let items = await scanner(box).scan()
        #expect(items.count == 1)
        #expect(cleaner(box, busy: true).clean(items).first?.verdict == .skippedOpen)
        #expect(box.exists("Library/Caches/com.ornek.uygulama/Cache.db"))
    }

    @Test("Video önbelleği, ortak kullanan programlardan biri bile açıksa bekler", arguments: [
        "com.adobe.PremierePro.27", "com.adobe.AfterEffects.application", "com.adobe.ame.application.27",
    ])
    func sharedCacheWaits(_ app: String) async throws {
        let box = try Sandbox()
        let path = "Library/Application Support/Adobe/Common/Media Cache Files/a.cfa"
        try box.file(path, bytes: 2 * megabyte, daysOld: 40)
        let items = await scanner(box).scan()
        #expect(items.first?.id == "adobe-media")
        #expect(cleaner(box, open: [app]).clean(items).first?.verdict == .skippedOpen)
        #expect(box.exists(path))
        #expect(cleaner(box, open: ["com.adobe.acc.AdobeCreativeCloud"]).clean(items).first?.verdict == .cleaned)
        #expect(!box.exists(path))
        #expect(box.exists("Library/Application Support/Adobe/Common/Media Cache Files"))
    }

    @Test("Chrome'da yalnızca önbellek gider; oturumlar, şifreler, çevrimdışı veriler kalır")
    func chrome() async throws {
        let box = try Sandbox()
        let profile = "Library/Application Support/Google/Chrome/Profile 4"
        try box.file("Library/Caches/Google/Chrome/Profile 4/Cache/Cache_Data/f1", bytes: 2 * megabyte)
        try box.file("\(profile)/GPUCache/d", bytes: megabyte)
        let keep = ["Cookies", "Login Data", "History", "IndexedDB/x/1", "Service Worker/CacheStorage/a/b", "Local Storage/l"]
        for name in keep { try box.file("\(profile)/\(name)", bytes: megabyte) }
        let items = await scanner(box).scan()
        #expect(items.map(\.id) == ["chrome"])
        #expect(cleaner(box).clean(items).first?.verdict == .cleaned)
        #expect(!box.exists("Library/Caches/Google/Chrome/Profile 4/Cache"))
        #expect(!box.exists("\(profile)/GPUCache"))
        for name in keep { #expect(box.exists("\(profile)/\(name)")) }
    }

    @Test("Figma'nın gönderilmemiş değişiklikleri kalır")
    func figma() async throws {
        let box = try Sandbox()
        let base = "Library/Application Support/Figma/DesktopProfile/v44"
        try box.file("\(base)/Cache/1", bytes: 2 * megabyte)
        try box.file("\(base)/IndexedDB/1", bytes: 2 * megabyte)
        try box.file("Library/Caches/com.figma.Desktop/fsCachedData/1", bytes: 2 * megabyte)
        let items = await scanner(box).scan()
        #expect(items.map(\.id) == ["figma"])
        _ = cleaner(box).clean(items)
        #expect(!box.exists("\(base)/Cache/1"))
        #expect(!box.exists("Library/Caches/com.figma.Desktop/fsCachedData"))
        #expect(box.exists("\(base)/IndexedDB/1"))
    }

    @Test("Başka programların korumalı klasörlerine tam erişim varken bile girmez")
    func leavesContainersAlone() async throws {
        let box = try Sandbox()
        try box.file("Library/Containers/com.microsoft.Word/Data/Library/Caches/com.microsoft.Word/fsCachedData/1", bytes: 2 * megabyte)
        try box.file("Library/Containers/com.apple.Safari/Data/Library/Caches/com.apple.Safari/fsCachedData/1", bytes: 2 * megabyte)
        #expect(await scanner(box).scan().isEmpty)
        #expect(await scanner(box, full: true).scan().map(\.id) == ["safari"])
    }

    @Test("Üzerinde çalışılan projelerin önizlemeleri kalır")
    func keepsRecentPreviews() async throws {
        let box = try Sandbox()
        let cache = "Library/Caches/Adobe/After Effects/27.0/Disk Cache - Mac.noindex"
        try box.file("\(cache)/00/eski.aecache", bytes: 3 * megabyte, daysOld: 20)
        try box.file("\(cache)/00/yeni.aecache", bytes: 3 * megabyte)
        try box.file("Library/Application Support/Adobe/Common/Media Cache Files/x.prmi", bytes: 3 * megabyte, daysOld: 90)
        let items = await scanner(box).scan()
        #expect(items.map(\.id) == ["aftereffects-disk"])
        _ = cleaner(box).clean(items)
        #expect(!box.exists("\(cache)/00/eski.aecache"))
        #expect(box.exists("\(cache)/00/yeni.aecache"))
    }

    @Test("Katalogdaki her yol güvenlik duvarından geçer, hiçbiri kullanıcı klasörüne bakmaz")
    func catalogIsConsistent() {
        #expect(!Catalog.entries.isEmpty)
        #expect(Set(Catalog.entries.map(\.id)).count == Catalog.entries.count)
        for entry in Catalog.entries {
            #expect(!entry.places.isEmpty, "\(entry.id)")
            for place in entry.places {
                #expect(place.pattern.hasPrefix("Library/"), "\(place.pattern)")
                let sample = place.pattern.replacingOccurrences(of: "*", with: "ornek")
                #expect(RelativePath(sample).map(Protection.allows) == true, "\(place.pattern)")
            }
        }
    }

    @Test func bundleIDs() {
        #expect(Catalog.isBundleID("com.adobe.PremierePro.26"))
        for bad in ["gokki", "Adobe InDesign", "com..x", ".com.x", "com.x.", "com.x/y", "@opencode.x", "com.*", ""] {
            #expect(!Catalog.isBundleID(bad), "\(bad)")
        }
        #expect(CacheScanner.readableName("com.google.GeminiMacOS") == "GeminiMacOS")
        #expect(CacheScanner.readableName("com.figma.Desktop") == "Figma")
    }

    @Test func findsAppBundleFromHelperPath() {
        #expect(RunningApps.outermostApp("/Applications/A.app/Contents/Helpers/B.app/Contents/MacOS/B") == "/Applications/A.app")
        #expect(RunningApps.outermostApp("/usr/sbin/cfprefsd") == nil)
        let photoshop = "/Applications/Adobe Photoshop 2027/Adobe Photoshop 2027.app/Contents"
        #expect(
            RunningApps.isCrashReporter(
                photoshop + "/Frameworks/AdobeCrashReporter.framework/Versions/A/Adobe Crash Processor.app/Contents/MacOS/Adobe Crash Processor"))
        #expect(!RunningApps.isCrashReporter(photoshop + "/MacOS/Adobe Photoshop 2027"))
        #expect(!RunningApps.isCrashReporter(photoshop + "/MacOS/CEP/CEPHtmlEngine/CEPHtmlEngine.app/Contents/MacOS/CEPHtmlEngine"))
        #expect(RunningApps(bundleIDs: ["com.adobe.PremierePro.27"]).contains(anyOf: ["com.adobe.premierepro*"]))
        #expect(!RunningApps(bundleIDs: ["com.google.Chrome.canary"]).contains(anyOf: ["com.google.Chrome"]))
    }
}

@Suite("Kullanıcı dosyaları")
struct UserFileTests {
    @Test("İndirilenler: yarım kalanlar ve gizliler görünmez, boyuta göre sıralanır")
    func downloads() throws {
        let box = try Sandbox()
        try box.file("Downloads/kurulum.dmg", bytes: 300_000)
        try box.file("Downloads/klasor/a.bin", bytes: 500_000)
        try box.file("Downloads/inen.crdownload")
        try box.file("Downloads/.gizli")
        try box.link("Downloads/bag", to: box.outside)
        let listing = FileFinder(home: box.home.path).downloads()
        #expect(listing.files.map(\.name) == ["klasor", "kurulum.dmg"])
        #expect(listing.files.last?.kind == .installer)
        #expect(listing.blocked.isEmpty)
    }

    @Test("Büyük dosyalar: fotoğraf arşivi, CapCut ve otomatik kayıtlar hiç görünmez")
    func bigFiles() throws {
        let box = try Sandbox()
        try box.file("Movies/eski.mov", bytes: 900_000)
        try box.file("Desktop/Kampanya/film.mov", bytes: 800_000)
        try box.file("Desktop/Kampanya/film.prproj", bytes: 1000)
        try box.file("Pictures/Fotoğraflar.photoslibrary/originals/1.heic", bytes: 900_000)
        try box.file("Movies/CapCut/User Data/Cache/x.mp4", bytes: 900_000)
        try box.file("Documents/Adobe Premiere Pro Auto-Save/a.mov", bytes: 900_000)
        try box.file("Documents/kucuk.mov", bytes: 1000)
        let files = FileFinder(home: box.home.path).bigFiles(minimum: 500_000).files
        #expect(files.map(\.name) == ["eski.mov", "film.mov"])
        #expect(files.map(\.nearProject) == [false, true])
    }

    @Test("Listelendikten sonra değişen dosya taşınmaz")
    func refusesChanged() throws {
        let box = try Sandbox()
        let url = try box.file("Downloads/a.dmg", bytes: 5000, daysOld: 3)
        let file = try #require(FileFinder(home: box.home.path).downloads().files.first)
        try Data(repeating: 1, count: 9000).write(to: url)
        #expect(throws: TrashMover.Failure.changed) { try TrashMover(home: box.home.path).moveToTrash(file) }
        #expect(box.exists("Downloads/a.dmg"))
    }

    @Test("Araya bağ girerse ya da klasör dışındaysa taşınmaz")
    func refusesEscapes() throws {
        let box = try Sandbox()
        try box.file("Downloads/x/a.bin")
        let file = try #require(FileFinder(home: box.home.path).downloads().files.first)
        try box.file("Downloads-eski/x/a.bin", in: box.root)
        try FileManager.default.moveItem(at: box.home.appendingPathComponent("Downloads"), to: box.root.appendingPathComponent("tasindi"))
        try box.link("Downloads", to: box.root.appendingPathComponent("tasindi"))
        #expect(throws: TrashMover.Failure.notAllowed) { try TrashMover(home: box.home.path).moveToTrash(file) }
        #expect(FileManager.default.fileExists(atPath: box.root.appendingPathComponent("tasindi/x/a.bin").path))
    }
}

@Suite("Program kaldırma")
struct AppTests {
    func makeApp(_ box: Sandbox, _ path: String, id: String) throws {
        try box.file("\(path)/Contents/MacOS/x", in: box.root)
        let plist = ["CFBundleIdentifier": id, "CFBundleShortVersionString": "1.0"] as NSDictionary
        plist.write(to: box.root.appendingPathComponent("\(path)/Contents/Info.plist"), atomically: true)
    }

    @Test("Listeler, gizler ve doğru kaldırma yolunu seçer")
    func lists() throws {
        let box = try Sandbox()
        try makeApp(box, "Apps/Deneme.app", id: "com.ornek.deneme")
        try makeApp(box, "Apps/Safari.app", id: "com.apple.Safari")
        try makeApp(box, "Apps/iMovie.app", id: "com.apple.iMovieApp")
        try makeApp(box, "Apps/Adobe Photoshop 2027/Adobe Photoshop 2027.app", id: "com.adobe.Photoshop")
        try makeApp(box, "Apps/Paket/Ana.app", id: "com.ornek.ana")
        try makeApp(box, "Apps/Paket/uninstall.app", id: "com.ornek.sil")
        let apps = AppCatalog(home: box.home.path, roots: [box.root.appendingPathComponent("Apps").resolvingSymlinksInPath().path]).installed()
        #expect(apps.map(\.name) == ["Adobe Photoshop 2027", "Ana", "Deneme", "iMovie"])
        #expect(apps.first { $0.name == "Deneme" }?.removal == .simple)
        for name in ["Adobe Photoshop 2027", "Ana"] {
            guard case .vendor = apps.first(where: { $0.name == name })?.removal else {
                Issue.record("\(name) doğrudan silinmemeli")
                continue
            }
        }
    }

    @Test("Yalnızca tam kimlikle eşleşen geçici dosyalar plana girer")
    func plansExactly() throws {
        let box = try Sandbox()
        try makeApp(box, "Apps/Deneme.app", id: "com.ornek.deneme")
        try box.file("Library/Caches/com.ornek.deneme/1")
        try box.file("Library/Caches/com.ornek.deneme2/1")
        try box.file("Library/Caches/com.ornek/1")
        try box.file("Library/Logs/com.ornek.deneme/musteri.psd")
        try box.file("Library/Application Support/com.ornek.deneme/veri")
        try box.file("Library/Preferences/com.ornek.deneme.plist")
        let catalog = AppCatalog(home: box.home.path, roots: [box.root.appendingPathComponent("Apps").resolvingSymlinksInPath().path])
        let app = try #require(catalog.installed().first)
        let plan = catalog.plan(for: app)
        #expect(plan.extras.map(\.lastPathComponent) == ["com.ornek.deneme"])
        #expect(plan.extras.first?.path.contains("/Caches/") == true)
        #expect(plan.keptData?.path.hasSuffix("Application Support/com.ornek.deneme") == true)
        #expect(plan.appBytes > 0)
    }

    @Test("İki kopya varsa ortak dosyalara dokunmaz")
    func siblingCopies() throws {
        let box = try Sandbox()
        try makeApp(box, "Apps/Deneme.app", id: "com.ornek.deneme")
        try makeApp(box, "Apps/Deneme Beta.app", id: "com.ornek.deneme")
        try box.file("Library/Caches/com.ornek.deneme/1")
        let catalog = AppCatalog(home: box.home.path, roots: [box.root.appendingPathComponent("Apps").resolvingSymlinksInPath().path])
        let app = try #require(catalog.installed().first)
        #expect(catalog.plan(for: app).extras.isEmpty)
    }
}
