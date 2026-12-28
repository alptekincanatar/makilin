import Foundation

/// Neyin temizlenebileceğinin tam listesi. Burada yazmayan hiçbir klasöre
/// dokunulmaz; "Caches içindeki her şeyi sil" gibi bir kural bilerek yoktur.
/// (Gerçek Mac'lerde Caches içinde elle alınmış yedekler ve müşteri işleri
/// görüldü.)
enum Catalog {
    struct Entry {
        let id: String
        let group: CleanGroup
        let name: String
        let owners: [String]
        let bundleID: String?
        let places: [Place]
        var needsFullAccess = false
    }

    struct Place {
        let pattern: String
        let options: SafeTree.Options
        init(_ pattern: String, _ options: SafeTree.Options = .init()) {
            self.pattern = pattern
            self.options = options
        }
    }

    static let day: TimeInterval = 86_400

    /// Chromium motorunun yeniden oluşturduğu klasörler. Bunların dışındaki her
    /// şey (çerezler, IndexedDB, Service Worker...) kullanıcı verisidir.
    static let chromiumLeaves = [
        "Cache", "Code Cache", "GPUCache", "DawnCache", "DawnGraphiteCache", "DawnWebGPUCache",
        "GrShaderCache", "GraphiteDawnCache", "ShaderCache",
    ]

    /// macOS'un her program için kendisinin yönettiği internet önbelleği.
    static let urlCacheLeaves = [
        "Cache.db", "Cache.db-shm", "Cache.db-wal", "fsCachedData", "WebKit/NetworkCache",
    ]

    static func leaves(_ bases: String..., names: [String] = chromiumLeaves) -> [Place] {
        bases.flatMap { base in names.map { Place("\(base)/\($0)") } }
    }

    // MARK: Tarayıcılar

    private static func chromium(_ id: String, _ name: String, _ owners: [String], _ folder: String) -> Entry {
        let support = "Library/Application Support/\(folder)"
        let caches = "Library/Caches/\(folder)"
        return Entry(
            id: id, group: .browsers, name: name, owners: owners, bundleID: owners.first,
            places: leaves("\(caches)/Default", "\(caches)/Profile *", "\(caches)/Guest Profile")
                + leaves("\(support)/Default", "\(support)/Profile *", "\(support)/Guest Profile", support))
    }

    static let browsers: [Entry] = [
        chromium("chrome", "Google Chrome", ["com.google.Chrome"], "Google/Chrome"),
        chromium("edge", "Microsoft Edge", ["com.microsoft.edgemac"], "Microsoft Edge"),
        chromium("brave", "Brave", ["com.brave.Browser"], "BraveSoftware/Brave-Browser"),
        chromium("vivaldi", "Vivaldi", ["com.vivaldi.Vivaldi"], "Vivaldi"),
        chromium("arc", "Arc", ["company.thebrowser.Browser"], "Arc/User Data"),
        chromium("yandex", "Yandex", ["ru.yandex.desktop.yandex-browser"], "Yandex/YandexBrowser"),
        Entry(
            id: "opera", group: .browsers, name: "Opera", owners: ["com.operasoftware.Opera"],
            bundleID: "com.operasoftware.Opera",
            places: leaves(
                "Library/Caches/com.operasoftware.Opera", "Library/Caches/com.operasoftware.Opera/Default",
                "Library/Application Support/com.operasoftware.Opera/Default",
                names: chromiumLeaves)),
        Entry(
            id: "firefox", group: .browsers, name: "Firefox", owners: ["org.mozilla.firefox*", "org.mozilla.nightly"],
            bundleID: "org.mozilla.firefox",
            places: leaves("Library/Caches/Firefox/Profiles/*", names: ["cache2", "startupCache", "shader-cache"])),
        Entry(
            id: "safari", group: .browsers, name: "Safari", owners: ["com.apple.Safari"], bundleID: "com.apple.Safari",
            places: leaves(
                "Library/Caches/com.apple.Safari", "Library/Containers/com.apple.Safari/Data/Library/Caches/com.apple.Safari",
                names: urlCacheLeaves),
            needsFullAccess: true),
    ]

    // MARK: Tasarım ve video

    /// Medya önbelleğini ortak kullanan Adobe video programları.
    static let adobeVideo = [
        "com.adobe.PremierePro*", "com.adobe.AfterEffects*", "com.adobe.ame.application*", "com.adobe.Audition*",
        "com.adobe.Prelude*", "com.adobe.CharacterAnimator*", "com.adobe.PremiereRush*", "com.adobe.dynamiclinkmanager*",
    ]

    static let design: [Entry] = [
        Entry(
            id: "adobe-media", group: .design, name: "Adobe video önbelleği", owners: adobeVideo,
            bundleID: "com.adobe.PremierePro.26",
            places: [
                Place(
                    "Library/Application Support/Adobe/Common/Media Cache Files",
                    .init(minAge: 30 * day, keepRoot: true, onlyExtensions: ["cfa", "pek", "ims"])),
                Place(
                    "Library/Application Support/Adobe/Common/Peak Files",
                    .init(minAge: 30 * day, keepRoot: true, onlyExtensions: ["pek"])),
            ]),
        Entry(
            id: "aftereffects-disk", group: .design, name: "After Effects önizlemeleri",
            owners: ["com.adobe.AfterEffects*", "com.adobe.ame.application*"], bundleID: "com.adobe.AfterEffects.application",
            // Üzerinde çalışılan projelerin önizlemeleri kalsın diye son 7 gün korunur.
            places: [Place("Library/Caches/Adobe/After Effects/*/Disk Cache*", .init(minAge: 7 * day, keepRoot: true, onlyExtensions: ["aecache"]))]),
        Entry(
            id: "camera-raw", group: .design, name: "Camera Raw",
            owners: ["com.adobe.Photoshop*", "com.adobe.bridge*", "com.adobe.Lightroom*"], bundleID: "com.adobe.Photoshop",
            places: [Place("Library/Caches/Adobe Camera Raw 2", .init(keepRoot: true, onlyExtensions: ["dat"]))]),
        Entry(
            id: "figma", group: .design, name: "Figma", owners: ["com.figma.Desktop"], bundleID: "com.figma.Desktop",
            places: leaves("Library/Application Support/Figma/DesktopProfile/v*")),
        Entry(
            id: "canva", group: .design, name: "Canva", owners: ["com.canva.*"], bundleID: "com.canva.CanvaDesktop",
            places: leaves("Library/Application Support/Canva")),
    ]

    // MARK: Diğer programlar

    private static func electron(_ id: String, _ name: String, _ owner: String, _ bases: String...) -> Entry {
        Entry(
            id: id, group: .apps, name: name, owners: [owner], bundleID: owner,
            places: bases.flatMap { base in chromiumLeaves.map { Place("Library/Application Support/\(base)/\($0)") } })
    }

    static let apps: [Entry] = [
        electron("slack", "Slack", "com.tinyspeck.slackmacgap", "Slack"),
        electron("discord", "Discord", "com.hnc.Discord", "discord"),
        electron("notion", "Notion", "notion.id", "Notion", "Notion/Partitions/*"),
        electron("teams", "Microsoft Teams", "com.microsoft.teams", "Microsoft/Teams"),
        electron("claude", "Claude", "com.anthropic.claudefordesktop", "Claude"),
        Entry(
            id: "vscode", group: .apps, name: "Visual Studio Code", owners: ["com.microsoft.VSCode"],
            bundleID: "com.microsoft.VSCode",
            places: leaves("Library/Application Support/Code", names: chromiumLeaves + ["CachedData", "CachedExtensionVSIXs"])),
        Entry(
            id: "updaters", group: .apps, name: "Eski güncelleme dosyaları", owners: [], bundleID: nil,
            places: ["pending", "update.zip", "installer.zip", "installer.dmg", "current.blockmap"].map {
                Place("Library/Caches/*-updater/\($0)", .init(minAge: 7 * day))
            }),
        Entry(
            id: "iphone-software", group: .apps, name: "iPhone güncelleme dosyaları", owners: ["com.apple.MobileDeviceUpdater"],
            bundleID: nil,
            places: [
                Place("Library/iTunes/iPhone Software Updates", .init(minAge: 7 * day, keepRoot: true, onlyExtensions: ["ipsw"])),
                Place("Library/iTunes/iPad Software Updates", .init(minAge: 7 * day, keepRoot: true, onlyExtensions: ["ipsw"])),
            ]),
        Entry(
            id: "handoff", group: .apps, name: "Eski kopyala-yapıştır kalıntıları", owners: [], bundleID: nil,
            places: [
                Place(
                    "Library/Group Containers/group.com.apple.coreservices.useractivityd/shared-pasteboard/*",
                    .init(minAge: 2 * day))
            ],
            needsFullAccess: true),
    ]

    // MARK: Kayıt dosyaları

    static let logs: [Entry] = [
        Entry(
            id: "logs", group: .logs, name: "Eski kayıt dosyaları", owners: [], bundleID: nil,
            places: [
                Place(
                    "Library/Logs/*",
                    .init(
                        minAge: 7 * day, keepRoot: true,
                        onlyExtensions: ["log", "txt", "gz", "ips", "crash", "diag", "spin", "hang", "old", "1", "2", "3"]))
            ])
    ]

    static let entries = design + browsers + apps + logs

    // MARK: Kimliği belli her program

    /// `~/Library/Caches/<bundle kimliği>` klasöründe yalnızca macOS'un kendi
    /// biçimindeki internet önbelleği alınır; klasörün geri kalanı durur.
    static func generic(bundleID: String, base: String) -> Entry? {
        let lower = bundleID.lowercased()
        guard isBundleID(bundleID), !excludedOwners.contains(where: lower.hasPrefix) else { return nil }
        var names = urlCacheLeaves
        // Yapay zekâ modellerinin derlenmiş kopyaları. Photoshop'un Kaldırma Aracı
        // yüzünden yüzlerce GB'a çıkabiliyor. Program kapalıyken silinince yeniden
        // oluşur; açıkken silinirse araç, program yeniden açılana dek bozulur.
        if ["com.adobe.photoshop", "com.adobe.lightroom", "com.adobe.premierepro"].contains(where: lower.hasPrefix) {
            names.append("com.apple.e5rt.e5bundlecache")
        }
        return Entry(
            id: "app:\(bundleID.lowercased())", group: isDesign(bundleID) ? .design : .apps, name: bundleID,
            owners: [bundleID], bundleID: bundleID, places: names.map { Place("\(base)/\($0)") })
    }

    /// Hep arka planda çalışan ya da gönderilmemiş iş tutabilen programlar.
    private static let excludedOwners = [
        "com.apple.", "com.adobe.acc.", "com.adobe.ccd.", "com.google.googledrive", "com.google.drivefs",
        "com.getdropbox.", "com.dropbox.", "com.microsoft.onedrive", "com.box.",
    ]

    private static func isDesign(_ id: String) -> Bool {
        let lower = id.lowercased()
        return [
            "com.adobe.", "com.figma.", "com.canva.", "com.bohemiancoding.", "com.seriflabs.", "com.lemon.lvoverseas",
            "com.blackmagic-design.", "net.maxon.", "org.blenderfoundation.", "com.pixelmatorteam.", "com.freepik.",
        ].contains { lower.hasPrefix($0) }
    }

    /// Yalnızca harf, rakam, tire ve en az iki noktayla ayrılmış parça.
    static func isBundleID(_ id: String) -> Bool {
        let parts = id.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count >= 2 && parts.count <= 8 && id.count <= 155
            && parts.allSatisfy { part in
                !part.isEmpty && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
            }
    }
}
