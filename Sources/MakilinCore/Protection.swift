import Foundation

/// Kurallar ne derse desin geçerli olan son güvenlik duvarı.
///
/// Mantık "şunları silme" değil, "yalnızca şu bölgelerde silebilirsin"
/// şeklindedir. Listede olmayan her yer kapalıdır.
public enum Protection {
    /// Silmeye izin verilen bölgeler ve bir hedefin en az kaç parça derin
    /// olması gerektiği. Derinlik şartı, bölgenin kendisinin silinmesini önler.
    private static let zones: [(prefix: [String], minDepth: Int)] = [
        (["Library", "Caches"], 3),
        (["Library", "Logs"], 3),
        (["Library", "Application Support"], 4),
        (["Library", "Containers", "com.apple.Safari", "Data", "Library", "Caches"], 7),
        (["Library", "Group Containers", "group.com.apple.coreservices.useractivityd", "shared-pasteboard"], 5),
        (["Library", "iTunes"], 3),
    ]

    /// İzinli bölgelerin içinde olsa bile her zaman kapalı kalan klasörler.
    /// Karşılaştırma büyük/küçük harfe bakmaz, çünkü Mac diskleri de bakmaz.
    private static let forbidden: [[String]] = [
        // Oturumlar, sohbetler, çevrimdışı ve henüz buluta gitmemiş işler
        ["*", "IndexedDB"], ["*", "Local Storage"], ["*", "Session Storage"], ["*", "Service Worker"],
        ["*", "Sessions"], ["*", "File System"], ["*", "WebStorage"], ["*", "blob_storage"], ["*", "databases"], ["*", "Cookies"], ["*", "Login Data"],
        ["*", "Extensions"], ["*", "Local Extension Settings"], ["*", "Sync Extension Settings"],
        ["Library", "Application Support", "Google", "DriveFS"],
        ["Library", "Application Support", "Dropbox"],
        ["Library", "Application Support", "Telegram Desktop"],
        ["Library", "Application Support", "MobileSync"],
        ["Library", "Application Support", "AddressBook"],
        ["Library", "Application Support", "Adobe", "Common", "Motion Graphics Templates"],
        ["Library", "Application Support", "Adobe", "Common", "Plug-ins"],
        // Ekip projelerinde değişiklikler önce buraya yazılır, sonra buluta gider
        ["Library", "Application Support", "Adobe", "Common", "Team Projects Local Hub"],
        // InDesign kurtarma dosyaları burada durur
        ["Library", "Caches", "Adobe InDesign"],
        // Çevrimdışı indirilen müzik
        ["Library", "Caches", "com.spotify.client"],
        // Sistemin kendi önbellekleri: silinirse yazı tipi, ses, arama bozulabilir
        ["Library", "Caches", "CloudKit"], ["Library", "Caches", "FamilyCircle"],
        ["Library", "Caches", "GeoServices"], ["Library", "Caches", "SiriEntityCache"],
        // Kendi kayıtlarımız ve sohbet geçmişi tutan kayıt klasörleri
        ["Library", "Logs", "Makilin"], ["Library", "Logs", "com.openai.codex"], ["Library", "Logs", "Claude"],
        ["Library", "Logs", "NGL"],
    ]

    /// Silinmesi güvenlik yazılımlarını ya da lisansları bozabilecek üreticiler.
    private static let untouchableVendors = [
        "com.crowdstrike", "com.sentinelone", "com.sentinel-labs", "com.eset", "com.jamf", "com.paloaltonetworks",
        "com.cisco", "com.sophos", "com.kaspersky", "com.bitdefender", "com.malwarebytes", "com.microsoft.wdav",
        "com.paceap", "com.native-instruments", "com.avid", "com.izotope", "com.fabfilter", "com.displaylink",
        "com.1password", "com.agilebits", "com.bitwarden", "com.lastpass", "com.dashlane", "io.tailscale",
        "com.nordvpn", "com.cloudflare",
    ]

    private static func isForbidden(_ parts: [String]) -> Bool {
        let folded = parts.map { $0.lowercased(with: posix) }
        for rule in forbidden {
            let wanted = rule.map { $0.lowercased(with: posix) }
            if wanted.first == "*" {
                if folded.contains(wanted[1]) { return true }
            } else if folded.count >= wanted.count, Array(folded.prefix(wanted.count)) == wanted {
                return true
            }
        }
        if folded.contains(where: { part in untouchableVendors.contains { part == $0 || part.hasPrefix($0 + ".") } }) {
            return true
        }
        // Apple'ın önbelleklerine dokunulmaz. Tek istisna Safari ve Handoff panosu.
        let allowedApple = ["com.apple.safari", "com.apple.e5rt.e5bundlecache"]
        return parts.first == "Library" && folded.dropFirst(2).contains {
            $0.hasPrefix("com.apple.") && !allowedApple.contains($0)
        }
    }

    static let posix = Locale(identifier: "en_US_POSIX")

    /// "*" ile başlayan kuralların adları: her derinlikte kapalı klasörler.
    private static let closedFolders = Set(forbidden.filter { $0.first == "*" }.map { $0[1].lowercased(with: posix) })

    static func isClosedFolder(_ name: String) -> Bool { closedFolders.contains(name.lowercased(with: posix)) }

    public static func allows(_ path: RelativePath) -> Bool {
        let parts = path.components
        // Çöptekileri kullanıcı kendisi attı; adları ne olursa olsun silinebilir.
        if parts.first == ".Trash" { return parts.count >= 2 }
        guard !isForbidden(parts) else { return false }
        return zones.contains { zone in
            guard parts.count >= zone.minDepth, parts.count > zone.prefix.count else { return false }
            return zip(zone.prefix, parts).allSatisfy { $0 == "*" || $0 == $1 }
        }
    }

    /// Önbelleğin içinde bile olsa asla silinmeyecek isimler: çökme sonrası
    /// kurtarma dosyaları, otomatik kayıtlar, elle alınmış yedekler ve çalışma
    /// dosyaları. (InDesign, kurtarma dosyalarını gerçekten Caches'te tutar.)
    public static func isPrecious(name: String) -> Bool {
        let lower = name.lowercased(with: posix)
        if preciousWords.contains(where: lower.contains) { return true }
        guard let dot = lower.lastIndex(of: "."), dot != lower.startIndex else { return false }
        return workExtensions.contains(String(lower[lower.index(after: dot)...]))
    }

    private static let preciousWords = [
        "recover", "autosave", "auto-save", "auto save", "autosaved", "unsaved",
        "saveddata", "backup", "yedek", "yedeğ", "kopya", "draft", "taslak", "taslağ", "kurtar", "otomatik kay", "kaydedilmemiş", "lost_and_found", "offline",
    ]

    private static let workExtensions: Set<String> = [
        // Adobe
        "psd", "psb", "psdt", "ai", "ait", "indd", "indt", "idml", "indb", "prproj", "aep", "aepx", "aet",
        "mogrt", "sesx", "xd", "lrcat", "lrcat-data", "lrlib", "lrdata", "lrtemplate", "xmp", "acr", "abr", "atn", "asl",
        "inx", "indl", "prel", "idap",
        // Tasarım, 3B, video
        "fig", "sketch", "afdesign", "afphoto", "afpub", "blend", "c4d", "drp", "drt", "dra",
        "fcpbundle", "fcpxml", "fcpxmld", "imovielibrary", "motn", "logicx", "band", "photoslibrary",
        "cr2", "cr3", "nef", "arw", "dng", "raf", "orf", "rw2",
        // Ofis
        "doc", "docx", "docm", "dot", "dotx", "xls", "xlsx", "xlsm", "xlsb", "ppt", "pptx", "pptm",
        "pages", "numbers", "key", "rtf", "rtfd", "odt", "ods", "odp",
        // Posta ve şifre
        "pst", "ost", "olm", "mbox", "emlx", "kdbx", "keychain", "keychain-db",
        // Program ve kütüphaneler: önbelleğe benzeyen yerde duran kurulu yazılım
        "app", "framework", "pdf",
    ]
}
