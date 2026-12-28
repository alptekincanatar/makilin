#if DEBUG
    import Darwin
    import Foundation

    /// Ekran resimleri için örnek veriler. Dağıtılan sürümde yoktur.
    extension CleanItem {
        public static let demo: [CleanItem] = [
            demo("app:com.adobe.photoshop", .design, "Adobe Photoshop 2027", "com.adobe.Photoshop", 165_000),
            demo("aftereffects-disk", .design, "After Effects önizlemeleri", "com.adobe.AfterEffects", 70_000),
            demo("figma", .design, "Figma", "com.figma.Desktop", 966),
            demo("adobe-media", .design, "Adobe video önbelleği", nil, 467),
            demo("chrome", .browsers, "Google Chrome", "com.google.Chrome", 3_500),
            demo("vscode", .apps, "Visual Studio Code", "com.microsoft.VSCode", 607),
            demo("updaters", .apps, "Eski güncelleme dosyaları", nil, 316),
            demo("logs", .logs, "Eski kayıt dosyaları", nil, 307),
        ]

        private static func demo(_ id: String, _ group: CleanGroup, _ name: String, _ bundleID: String?, _ megabytes: Int64) -> CleanItem {
            CleanItem(id: id, group: group, name: name, owners: [], bundleID: bundleID, parts: [], bytes: megabytes * 1_000_000, files: 100)
        }
    }

    extension FileListing {
        public static let demo: FileListing = {
            func file(_ name: String, _ kind: UserFile.Kind, _ megabytes: Int64, _ days: Double, project: Bool = false) -> UserFile {
                UserFile(
                    url: URL(fileURLWithPath: "/Users/ornek/Downloads/\(name)"), bytes: megabytes * 1_000_000,
                    lastTouched: Date().addingTimeInterval(-days * 86_400), kind: kind, nearProject: project,
                    identity: FileIdentity(stat()))
            }
            return FileListing(
                files: [
                    file("Kampanya çekimi ham.mov", .video, 8_400, 160),
                    file("Photoshop_Kurulum.dmg", .installer, 3_100, 210),
                    file("Müşteri dosyaları", .folder, 1_900, 12, project: true),
                    file("Katalog baskı son.zip", .archive, 860, 45),
                    file("Fotoğraflar-3-001.zip", .archive, 640, 120),
                    file("ZoomInstallerIT.pkg", .installer, 92, 400),
                    file("Teklif 2026.pdf", .document, 4, 3),
                ], cloudCount: 3, blocked: [])
        }()
    }
#endif
