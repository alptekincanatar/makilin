import AppKit
import MakilinCore
import Security

/// DMG'nin içinden açılan Makilin'i Uygulamalar klasörüne kurar ve oradan
/// yeniden açar. Sürükle bırak adımında takılanlar için.
@MainActor
enum SelfInstaller {
    /// macOS indirilen programları ilk açılışta geçici bir yerden çalıştırabilir.
    static let isNeeded = {
        let path = Bundle.main.bundlePath
        return path.hasSuffix(".app") && (path.hasPrefix("/Volumes/") || path.contains("/AppTranslocation/"))
    }()

    /// Bu Mac'te kurulu, açılabilen, aynı ya da daha yeni Makilin. Varsa üstüne yazılmaz.
    static var installed: URL? {
        guard let id = Bundle.main.bundleIdentifier, let mine = version(Bundle.main) else { return nil }
        let folders = [URL(fileURLWithPath: "/Applications"), FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
        return folders.map { $0.appendingPathComponent("Makilin.app") }.first { url in
            guard let bundle = Bundle(url: url), bundle.bundleIdentifier == id, let theirs = version(bundle) else { return false }
            return theirs.compare(mine, options: .numeric) != .orderedAscending && canOpen(url)
        }
    }

    /// İnternetten inip Uygulamalar'a sürüklenen kopyayı macOS "hasarlı" deyip
    /// açmayabilir. O kopya kurulu sayılırsa kurulum hep açılmayan programa gider.
    private static func canOpen(_ app: URL) -> Bool {
        guard getxattr(app.path, "com.apple.quarantine", nil, 0, 0, 0) < 0 else { return false }
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate), nil) == errSecSuccess
    }

    /// Derleme tarihi (yılaygünsaatdakika), sıralanabilir.
    private static func version(_ bundle: Bundle) -> String? { bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String }

    /// Yönetici hesabında herkesin Uygulamalar klasörü, değilse kullanıcınınki.
    static var folder: URL {
        let shared = URL(fileURLWithPath: "/Applications")
        let files = FileManager.default
        return files.isWritableFile(atPath: shared.path) ? shared : files.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
    }

    static func install(onFailure: @escaping @MainActor () -> Void) {
        let files = FileManager.default
        let folder = Self.folder
        let target = folder.appendingPathComponent("Makilin.app")
        let staged = folder.appendingPathComponent(".Makilin-\(UUID().uuidString).app")
        var old: NSURL?
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            try files.copyItem(at: Bundle.main.bundleURL, to: staged)
            // Kullanıcı programı zaten onaylayıp açtı. İşaret kalırsa macOS
            // kurulu kopyayı da geçici yerden çalıştırır ve kurulum hiç bitmez.
            clearQuarantine(staged)
            if files.fileExists(atPath: target.path) {
                // Eski sürüm silinmez, çöpe gider. Başka bir programsa dokunulmaz.
                guard Bundle(url: target)?.bundleIdentifier == Bundle.main.bundleIdentifier else { throw CocoaError(.fileWriteFileExists) }
                try files.trashItem(at: target, resultingItemURL: &old)
            }
            try files.moveItem(at: staged, to: target)
        } catch {
            try? files.removeItem(at: staged)
            // Yenisi konamadıysa eskisi geri gelsin.
            if let old = old as URL?, !files.fileExists(atPath: target.path) { try? files.moveItem(at: old, to: target) }
            let alert = NSAlert()
            alert.messageText = "Kurulamadı"
            alert.informativeText = "Makilin simgesini Uygulamalar klasörüne elle sürükle, sonra oradan aç."
            alert.runModal()
            return onFailure()
        }
        launch(target, onFailure: onFailure)
    }

    static func launch(_ target: URL, onFailure: @escaping @MainActor () -> Void) {
        let settings = NSWorkspace.OpenConfiguration()
        settings.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: target, configuration: settings) { app, _ in
            let opened = app != nil
            Task { @MainActor in if opened { NSApp.terminate(nil) } else { onFailure() } }
        }
    }

    private static func clearQuarantine(_ app: URL) {
        let contents = FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        for url in [app] + contents { removexattr(url.path, "com.apple.quarantine", XATTR_NOFOLLOW) }
    }
}
