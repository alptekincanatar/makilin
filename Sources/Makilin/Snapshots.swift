#if DEBUG
    import AppKit
    import MakilinCore
    import SwiftUI

    /// Ekranları örnek verilerle resme döker. Yalnızca geliştirirken kullanılır.
    @MainActor
    enum Snapshots {
        static func write(to folder: URL) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let home = FileManager.default.temporaryDirectory.appendingPathComponent("makilin-resim-\(getpid())")
            try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: home) }

            NSApp.applicationIconImage = NSImage(contentsOfFile: "Resources/Makilin.icns") ?? NSApp.applicationIconImage
            // MAKILIN_TEMA=acik ya da koyu verilirse yalnızca o görünüm çizilir; ikisi aynı anda çalıştırılabilir.
            let themes = ["acik": [false], "koyu": [true]][ProcessInfo.processInfo.environment["MAKILIN_TEMA"] ?? ""] ?? [false, true]
            let standard = CGSize(width: 1020, height: 700)
            let smallest = CGSize(width: 940, height: 640)
            for (name, setUp) in screens {
                let sizes = ["2-hazir", "5-indirilenler", "3-temizleniyor", "3b-kapaniyor", "5c-buyuk"].contains(name) ? [standard, smallest] : [standard]
                for (size, dark) in sizes.flatMap({ size in themes.map { (size, $0) } }) {
                    let app = AppModel(home: home.path)
                    let prepare = {
                        app.clean.disk = DiskSpace(total: 994_000_000_000, free: 172_000_000_000)
                        setUp(app)
                    }
                    prepare()
                    let suffix = (size == standard ? "" : "-kucuk") + (dark ? "-koyu" : "")
                    render(RootView(app: app), size, dark, folder.appendingPathComponent("\(name)\(suffix).png"), again: prepare)
                }
            }

            for dark in themes {
                let suffix = dark ? "-koyu.png" : ".png"
                let programs = AppModel(home: home.path)
                programs.clean.phase = .ready
                programs.section = .apps
                render(
                    RootView(app: programs), smallest, dark, folder.appendingPathComponent("7-programlar" + suffix), wait: dark ? 4 : 6,
                    again: { programs.clean.disk = DiskSpace(total: 994_000_000_000, free: 172_000_000_000) })
                if let app = programs.apps.apps.first(where: { !programs.apps.isVendor($0) }) {
                    programs.apps.ask(app)
                    render(RemoveSheet(model: programs.apps), CGSize(width: 540, height: 176), dark, folder.appendingPathComponent("kaldir" + suffix), wait: 3)
                    programs.apps.removal?.stage = .failed("Mac buna izin vermedi. Uygulamalar klasöründen çöpe elle sürükleyebilirsin.")
                    render(RemoveSheet(model: programs.apps), nil, dark, folder.appendingPathComponent("kaldir-olmadi" + suffix))
                }

                render(InstallView().background(Theme.page), standard, dark, folder.appendingPathComponent("0-kurulum" + suffix), again: {})

                let app = AppModel(home: home.path)
                fill(app)
                let group = CGSize(width: 780, height: 252)
                render(
                    GroupRow(model: app.clean, group: .design, isExpanded: true).background(Theme.page), group, dark,
                    folder.appendingPathComponent("acik-grup" + suffix))
                app.clean.chosen.remove("figma")
                app.clean.chosen.remove("aftereffects-disk")
                render(
                    GroupRow(model: app.clean, group: .design, isExpanded: true).background(Theme.page), group, dark,
                    folder.appendingPathComponent("yarim-grup" + suffix))
                app.clean.trashOnly = true
                app.clean.trash = .full(.init(count: 3, bytes: 0, exact: false))
                render(ConfirmSheet(model: app.clean), nil, dark, folder.appendingPathComponent("onay-cop" + suffix))
                app.clean.trashOnly = false
                fill(app)
                app.clean.openItems = ["app:com.adobe.photoshop", "chrome"]
                render(ConfirmSheet(model: app.clean), nil, dark, folder.appendingPathComponent("onay" + suffix))
            }
        }

        private static let screens: [(String, (AppModel) -> Void)] = [
            ("1-karsilama", { $0.clean.phase = .welcome }),
            ("1b-taraniyor", {
                fill($0)
                $0.clean.chosen = []
                $0.clean.trash = .unknown
                $0.clean.items.removeLast(3)
                $0.clean.currentName = "Google Chrome"
                $0.clean.phase = .scanning
            }),
            ("2-hazir", { fill($0) }),
            ("2c-secili", {
                fill($0)
                $0.clean.chosen = ["aftereffects-disk", "figma", "logs"]
                $0.clean.trashChosen = false
            }),
            ("2b-bos-secim", {
                fill($0)
                $0.clean.chosen = []
                $0.clean.trash = .needsPermission
            }),
            ("2d-secilemez", {
                $0.clean.trash = .denied
                $0.clean.phase = .ready
            }),
            ("3-temizleniyor", {
                fill($0)
                $0.clean.phase = .cleaning
                $0.clean.plannedBytes = $0.clean.chosenBytes
                $0.clean.cleanedBytes = 187_000_000_000
                $0.clean.currentName = "After Effects önizlemeleri"
                $0.clean.steps = steps($0, ["app:com.adobe.photoshop": .done, "aftereffects-disk": .running])
            }),
            ("3c-atlanan", {
                fill($0)
                $0.clean.phase = .cleaning
                $0.clean.plannedBytes = $0.clean.chosenBytes - 165_000_000_000
                $0.clean.cleanedBytes = 71_400_000_000
                $0.clean.currentName = "Google Chrome"
                $0.clean.steps = steps($0, [
                    "app:com.adobe.photoshop": .skipped, "aftereffects-disk": .done, "figma": .partly, "adobe-media": .done, "chrome": .running,
                ])
            }),
            ("3d-cop-boyutsuz", {
                fill($0)
                $0.clean.trash = .full(.init(count: 3, bytes: 0, exact: false))
                $0.clean.trashOnly = true
                $0.clean.phase = .cleaning
                $0.clean.canStop = false
                $0.clean.currentName = "Çöp Sepeti"
                $0.clean.steps = steps($0, ["trash": .running])
            }),
            ("3b-kapaniyor", {
                fill($0)
                $0.clean.openItems = ["app:com.adobe.photoshop", "chrome"]
                $0.clean.phase = .closing("Adobe Photoshop 2027 ve Google Chrome")
                $0.clean.steps = steps($0, ["app:com.adobe.photoshop": .closing, "chrome": .closing])
            }),
            ("4-bitti", {
                $0.clean.disk = DiskSpace(total: 994_000_000_000, free: 418_000_000_000)
                $0.clean.phase = .done
                $0.clean.trash = .empty
                $0.clean.summary = .init(bytes: 246_000_000_000, trash: .emptied, skipped: ["Google Chrome"], skippedBytes: 3_500_000_000, freeBefore: 172_000_000_000)
            }),
            ("4b-cop-bitti", {
                $0.clean.phase = .done
                $0.clean.summary = .init(bytes: 0, trash: .emptied, isAtLeast: true)
            }),
            ("4c-cop-kaldi", {
                $0.clean.phase = .done
                $0.clean.summary = .init(bytes: 0, trash: .failed)
            }),
            ("4d-temiz", {
                $0.clean.trash = .empty
                $0.clean.phase = .ready
            }),
            ("5-indirilenler", {
                $0.clean.phase = .ready
                $0.section = .downloads
                $0.downloads.phase = .ready
                $0.downloads.listing = .demo
                $0.downloads.selection = Set(FileListing.demo.files.prefix(2).map(\.id))
            }),
            ("5b-tasindi", {
                $0.clean.phase = .ready
                $0.section = .downloads
                $0.downloads.phase = .ready
                $0.downloads.listing = FileListing(files: Array(FileListing.demo.files.dropFirst(2)), cloudCount: 3, blocked: [])
                $0.downloads.notice = .init(text: "2 öğe çöpe taşındı (11,5 GB). Yer, çöp boşalınca açılır.", canUndo: true, offersTrash: true)
            }),
            ("5c-buyuk", {
                $0.clean.phase = .ready
                $0.section = .big
                $0.big.phase = .ready
                $0.big.listing = FileListing(files: FileListing.demo.files, cloudCount: 3, blocked: ["Masaüstü", "Belgeler"])
            }),
            ("5d-izin-yok", {
                $0.clean.phase = .ready
                $0.section = .big
                $0.big.phase = .ready
                $0.big.listing = FileListing(files: [], cloudCount: 3, blocked: ["Masaüstü", "Belgeler", "İndirilenler", "Filmler"])
            }),
            ("6-ilk-indirilenler", {
                $0.clean.phase = .ready
                $0.section = .downloads
                $0.downloads.phase = .intro
            }),
        ]

        private static func steps(_ app: AppModel, _ states: [String: CleanModel.Step.State]) -> [CleanModel.Step] {
            app.clean.plannedSteps().map {
                var step = $0
                step.state = states[$0.id] ?? .waiting
                return step
            }
        }

        /// Örnek kalemlerde programın tam kimliği yoksa gerçek katalogdaki yazılır ki simgesi bulunsun.
        private static let icons = ["aftereffects-disk": "com.adobe.AfterEffects.application", "adobe-media": "com.adobe.PremierePro.26"]

        private static func fill(_ app: AppModel) {
            app.clean.items = CleanItem.demo.map {
                CleanItem(
                    id: $0.id, group: $0.group, name: $0.name, owners: $0.owners, bundleID: icons[$0.id] ?? $0.bundleID, parts: $0.parts,
                    bytes: $0.bytes, files: $0.files)
            }
            app.clean.chosen = Set(CleanItem.demo.map(\.id))
            app.clean.openItems = ["app:com.adobe.photoshop"]
            app.clean.trash = .full(.init(count: 214, bytes: 4_200_000_000))
            app.clean.phase = .ready
        }

        /// Ekran dışında çizilen pencere: önde duruyormuş gibi görünür, ekrana hiç gelmez.
        private final class OffscreenWindow: NSWindow {
            override var isKeyWindow: Bool { true }
            override var isMainWindow: Bool { true }
            override func constrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect { frame }
        }

        /// `again`, ekran açılınca yapılan gerçek ölçümlerin üstüne örnek verileri yeniden yazar.
        private static func render<V: View>(
            _ view: V, _ size: CGSize?, _ dark: Bool, _ file: URL, wait: Double = 0.7, again: (() -> Void)? = nil
        ) {
            let host = NSHostingView(rootView: view)
            let size = size ?? host.fittingSize
            host.sizingOptions = []
            // Tam ekranlar pencere düğmeleriyle birlikte çizilir ki üst boşluk gerçekteki gibi görünsün.
            let isFull = again != nil
            let window = OffscreenWindow(
                contentRect: CGRect(origin: CGPoint(x: -9000, y: -9000), size: size),
                styleMask: isFull ? [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView] : [.borderless], backing: .buffered,
                defer: false)
            // Farenin gerçek yeri satırların üzerine gelinmiş gibi göstermesin.
            window.ignoresMouseEvents = true
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = host
            window.setContentSize(size)
            window.orderFrontRegardless()
            RunLoop.main.run(until: Date().addingTimeInterval(wait))
            if let again {
                again()
                RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            }
            let target: NSView = isFull ? host.superview ?? host : host
            guard let image = target.bitmapImageRepForCachingDisplay(in: target.bounds) else { return }
            target.cacheDisplay(in: target.bounds, to: image)
            try? image.representation(using: .png, properties: [:])?.write(to: file)
            window.orderOut(nil)
        }

        // MARK: Baştan sona deneme

        /// Sahte ev klasöründe gerçek tarama ve gerçek silme yapar, her adımı resimler.
        static func drive(home: String, to folder: URL) async {
            precondition(home != NSHomeDirectory() && home.contains("makilin-sahte"))
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let app = AppModel(home: home)
            app.clean.phase = .welcome
            let size = CGSize(width: 1020, height: 700)
            let host = NSHostingView(rootView: RootView(app: app))
            host.sizingOptions = []
            let window = NSWindow(
                contentRect: CGRect(origin: CGPoint(x: -9000, y: -9000), size: size), styleMask: [.borderless], backing: .buffered,
                defer: false)
            window.contentView = host
            window.setContentSize(size)
            window.orderFrontRegardless()

            func shot(_ name: String) async {
                try? await Task.sleep(for: .seconds(1))
                guard let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
                host.cacheDisplay(in: host.bounds, to: image)
                try? image.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name).png"))
            }
            func until(_ what: String, _ done: () -> Bool) async {
                for _ in 0..<300 where !done() { try? await Task.sleep(for: .milliseconds(100)) }
                print(done() ? "tamam:" : "TAKILDI:", what)
            }

            func check(_ what: String, _ ok: Bool) { print(ok ? "tamam:" : "HATA:", what) }

            await shot("a1-karsilama")
            app.clean.finishWelcome()
            await until("tarama") { app.clean.phase == .ready }
            for item in app.clean.items { print("  bulundu", item.id, Format.size(item.bytes), app.clean.openItems.contains(item.id) ? "açık" : "") }
            print("  çöp", app.clean.trash)
            await shot("a2-hazir")
            // Güvenlik: gerçek programları kapatmamak için açık olanlar seçilmez.
            app.clean.chosen.subtract(app.clean.openItems)
            // Sabırsız kullanıcı: "Temizle"ye üst üste basar.
            async let first: Void = app.clean.confirm()
            async let second: Void = app.clean.confirm()
            _ = await (first, second)
            check("onay penceresi açıldı", app.clean.isConfirming)
            let late = URL(fileURLWithPath: home + "/.Trash/sonradan-gelen.psd")
            let work = Task { await app.clean.clean(closingApps: false) }
            let again = Task { await app.clean.clean(closingApps: false) }
            await until("temizlik başladı") { app.clean.isWorking }
            try? Data(repeating: 1, count: 4096).write(to: late)
            app.downloads.phase = .ready
            check("temizlik sürerken çöpe taşınamaz, geri alınamaz", app.downloads.isBlocked())
            app.goEmptyTrash()
            check("temizlik sürerken ekran değişmez", app.clean.isWorking)
            _ = await (work.value, again.value)
            print("  sonuç", app.clean.summary)
            check("temizlik bitti", app.clean.phase == .done && app.clean.summary.trash == .emptied)
            check("onaydan sonra çöpe giren dosya duruyor", FileManager.default.fileExists(atPath: late.path))
            await shot("a3-bitti")

            // Kullanıcı çöpün işaretini kaldırmıştı: "Çöpü boşalt"tan vazgeçince öyle kalmalı.
            app.clean.trashChosen = false
            app.goEmptyTrash()
            await until("çöp onayı") { app.clean.isConfirming }
            check("yalnızca çöp soruluyor", app.clean.chosenItems.isEmpty && app.clean.trashCount == 1)
            await app.clean.clean(closingApps: false)
            check("çöp boşaldı", !FileManager.default.fileExists(atPath: late.path))
            app.clean.trashOnly = false
            check("çöpün işareti değişmedi", !app.clean.trashChosen)
            app.clean.trashChosen = true
            await app.clean.scan()
            print("  ikinci tarama", app.clean.items.map(\.id), app.clean.trash, "temiz:", app.clean.isClean)
            await shot("a4-tertemiz")

            app.downloads.phase = .intro
            app.section = .downloads
            app.downloads.start()
            await until("indirilenler") { app.downloads.phase == .ready }
            print("  indirilenler", app.downloads.listing.files.map(\.name))
            await shot("a5-indirilenler")
            // Bu dosya gerçek çöpe gidip hemen geri gelir; izi kalmaz.
            if let file = app.downloads.listing.files.last {
                app.downloads.selection = [file.id]
                await app.downloads.moveSelection()
                check("çöpe taşındı", !FileManager.default.fileExists(atPath: file.url.path) && app.downloads.notice?.canUndo == true)
                check("öbür liste yenilenecek", app.big.isStale)
                await shot("a5b-tasindi")
                await app.downloads.undo()
                check("geri alındı", FileManager.default.fileExists(atPath: file.url.path))
                await until("liste yenilendi") { app.downloads.listing.files.contains { $0.id == file.id } }
            }
            app.section = .big
            app.big.start()
            await until("büyük dosyalar") { app.big.phase == .ready }
            print("  büyük", app.big.listing.files.map { "\($0.name) \($0.nearProject)" })
            await shot("a6-buyuk")
            // Sessiz yenileme seçimi bozmaz, silinen dosyayı geri getirmez.
            app.big.selection = Set(app.big.listing.files.map(\.id))
            let before = app.big.selection
            app.big.isStale = true
            app.big.loadIfNeeded()
            try? await Task.sleep(for: .seconds(1))
            check("sessiz yenileme seçimi korudu", !before.isEmpty && app.big.selection == before)

            if let path = ProcessInfo.processInfo.environment["MAKILIN_KUKLA"] {
                await driveClosing(app.clean, home: home, bundle: path, check: check)
            }
        }

        /// Sahte bir programı açıp kapatır. Yalnızca onun kalemi seçilir, gerçek programlara dokunulmaz.
        private static func driveClosing(_ model: CleanModel, home: String, bundle: String, check: (String, Bool) -> Void) async {
            let id = "app:com.ornek.kukla"
            let cache = URL(fileURLWithPath: home + "/Library/Caches/com.ornek.kukla/fsCachedData/1")
            let helper = bundle + "/Contents/Helpers/yardimci"
            let reporter = bundle + "/Contents/Frameworks/AdobeCrashReporter.framework/Versions/A/yardimci"
            var isLeft: Bool { FileManager.default.fileExists(atPath: cache.path) }

            /// Programı açar, listeyi tarar ve onay penceresine kadar gelir.
            func open(_ helper: String, lives seconds: Int) async -> Process? {
                try? FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? Data(count: 150_000_000).write(to: cache)
                let process = Process()
                process.executableURL = URL(fileURLWithPath: bundle + "/Contents/MacOS/kukla")
                process.arguments = [helper, String(seconds)]
                try? process.run()
                for _ in 0..<50 {
                    try? await Task.sleep(for: .milliseconds(100))
                    if NSWorkspace.shared.runningApplications.contains(where: { $0.processIdentifier == process.processIdentifier && $0.bundleIdentifier == "com.ornek.kukla" }) { break }
                }
                await model.scan()
                model.trashChosen = false
                model.chosen = [id]
                await model.confirm()
                guard model.isConfirming, model.openChosen.map(\.id) == [id] else {
                    check("sahte program açık görünüyor", false)
                    process.terminate()
                    return nil
                }
                return process
            }
            func timed(_ work: () async -> Void) async -> Double {
                let start = Date()
                await work()
                return Date().timeIntervalSince(start)
            }

            if await open(helper, lives: 4) != nil {
                let time = await timed { await model.clean(closingApps: true) }
                check("kapatılan programın yardımcısı beklendi (\(Int(time)) sn)", !isLeft && model.summary.skipped.isEmpty)
            }
            if let process = await open(helper, lives: 4) {
                process.terminate()
                try? await Task.sleep(for: .milliseconds(500))
                await model.clean(closingApps: true)
                check("elle kapatıp hemen basınca da temizlendi", !isLeft && model.summary.skipped.isEmpty)
            }
            if let process = await open(helper, lives: 8) {
                process.terminate()
                process.waitUntilExit()
                await model.refresh()
                check("elle kapatılan programın kalemi listede kaldı", model.isConfirming && model.chosenItems.map(\.id) == [id])
                await model.clean(closingApps: false)
                check("sonra temizlendi", !isLeft)
            }
            if await open(reporter, lives: 300) != nil {
                let time = await timed { await model.clean(closingApps: true) }
                check("çökme bildiricisi engel olmadı (\(Int(time)) sn)", !isLeft && time < 5)
            }
            if await open(helper, lives: 300) != nil {
                let work = Task { await model.clean(closingApps: true) }
                try? await Task.sleep(for: .seconds(3))
                let time = await timed {
                    model.continueWithoutWaiting()
                    await work.value
                }
                check("arka planda çalışan programa dokunulmadı", isLeft && !model.summary.skipped.isEmpty)
                check("“Bekleme” düğmesi hemen işledi (\(Int(time)) sn)", time < 4)
                await model.scan()
                check("çalışan parçanın kalemi gizlendi", model.items(in: .apps).allSatisfy { $0.id != id })
                let kill = Process()
                kill.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
                // Tam yol /private/var ve /var diye iki türlü yazılabildiğinden geçici klasörün adıyla aranır.
                let folder = URL(fileURLWithPath: bundle).deletingLastPathComponent().lastPathComponent
                kill.arguments = ["-f", folder + "/Kukla.app/Contents/Helpers/yardimci"]
                try? kill.run()
                kill.waitUntilExit()
                try? await Task.sleep(for: .milliseconds(500))
                await model.refresh()
                check("parça kapanınca kalem geri geldi", model.items(in: .apps).contains { $0.id == id })
            }
        }
    }
#endif
