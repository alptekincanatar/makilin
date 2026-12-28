import AppKit
import Darwin
import SwiftUI

@main
struct MakilinApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("Makilin", id: "ana") {
            RootView(app: delegate.model)
                .frame(minWidth: 940, minHeight: 640)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1020, height: 700)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .help) {
                Button("Makilin ne sildi?") { delegate.model.openLog() }
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel(home: AppDelegate.home)

    /// Denemelerde gerçek dosyalara dokunmamak için sahte bir ev klasörü
    /// verilebilir. Dağıtılan sürümde bu yol yoktur.
    private static var home: String {
        #if DEBUG
            if let fake = ProcessInfo.processInfo.environment["MAKILIN_HOME"] { return fake }
        #endif
        return NSHomeDirectory()
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Derin klasörlerde çok sayıda klasör aynı anda açık tutulur.
        var limit = rlimit()
        if getrlimit(RLIMIT_NOFILE, &limit) == 0 {
            limit.rlim_cur = min(limit.rlim_max, 8192)
            setrlimit(RLIMIT_NOFILE, &limit)
        }
        // iCloud'da duran dosyalar yalnızca bakıldığı için inmesin.
        setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
            if let folder = ProcessInfo.processInfo.environment["MAKILIN_RESIM"] {
                let folder = URL(fileURLWithPath: folder)
                if let home = ProcessInfo.processInfo.environment["MAKILIN_HOME"] {
                    Task {
                        await Snapshots.drive(home: home, to: folder)
                        exit(0)
                    }
                } else {
                    Snapshots.write(to: folder)
                    exit(0)
                }
            }
        #endif
        NSApp.activate(ignoringOtherApps: true)
        Task { await model.clean.repairFinderSetting() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let clean = model.clean
        guard clean.phase == .cleaning else {
            clean.stop()
            guard model.isMovingFiles else { return .terminateNow }
            finish(sender) { [model] in !model.isMovingFiles }
            return .terminateLater
        }
        let alert = NSAlert()
        if clean.canStop {
            alert.messageText = "Temizlik sürüyor"
            alert.informativeText = "Şimdi çıkarsan temizlik yarıda kalır. Daha sonra devam edebilirsin."
            alert.addButton(withTitle: "Temizliğe devam et")
            alert.addButton(withTitle: "Durdur ve çık")
        } else {
            alert.messageText = "Çöp Sepeti boşaltılıyor"
            alert.informativeText = "Bu adım durdurulamaz. Şimdi çıksan da çöp boşalır."
            alert.addButton(withTitle: "Bekle")
            alert.addButton(withTitle: "Çık")
        }
        guard alert.runModal() == .alertSecondButtonReturn else {
            // Kırmızı düğme pencereyi çoktan kapattı; ilerleme görünsün diye geri getir.
            // Dönüşten önce yapılmalı, yoksa "son pencere kapandı" diye yeniden sorulur.
            sender.windows.first { !($0 is NSPanel) && $0.styleMask.contains(.titled) }?.makeKeyAndOrderFront(nil)
            return .terminateCancel
        }
        guard clean.phase == .cleaning, clean.canStop else { return .terminateNow }
        clean.stop()
        finish(sender) { clean.phase != .cleaning }
        return .terminateLater
    }

    /// Yarım kalan işin kaydı yazılsın diye çıkışı bekletir, en çok 10 saniye.
    /// Zamanlayıcı olay döngüsüne bağlıdır: ana kuyruk tıkansa bile çıkış gerçekleşir.
    private func finish(_ sender: NSApplication, _ isDone: @escaping @MainActor () -> Bool) {
        let deadline = Date().addingTimeInterval(10)
        let timer = Timer(timeInterval: 0.1, repeats: true) { timer in
            MainActor.assumeIsolated {
                guard isDone() || Date() > deadline else { return }
                timer.invalidate()
                sender.reply(toApplicationShouldTerminate: true)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
    }
}
