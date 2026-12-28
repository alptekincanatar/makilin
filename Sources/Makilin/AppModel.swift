import AppKit
import MakilinCore
import SwiftUI

enum Section: String, CaseIterable, Identifiable {
    case clean, downloads, big, apps
    var id: String { rawValue }

    var title: String {
        switch self {
        case .clean: "Temizlik"
        case .downloads: "İndirilenler"
        case .big: "Büyük dosyalar"
        case .apps: "Programlar"
        }
    }

    var symbol: String {
        switch self {
        case .clean: "internaldrive"
        case .downloads: "arrow.down.circle"
        case .big: "doc"
        case .apps: "square.grid.2x2"
        }
    }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var section: Section = .clean
    let clean: CleanModel
    let downloads: FilesModel
    let big: FilesModel
    let apps: AppsModel

    init(home: String) {
        let log = OperationLog(home: home)
        clean = CleanModel(home: home)
        downloads = FilesModel(source: .downloads, home: home, log: log)
        big = FilesModel(source: .big, home: home, log: log)
        apps = AppsModel(home: home, log: log)

        // Temizlik sürerken çöpe yeni bir şey girmesin.
        let isBusy: () -> Bool = { [weak clean] in clean?.isWorking ?? false }
        downloads.isBlocked = isBusy
        big.isBlocked = isBusy
        apps.isBlocked = isBusy
        // Aynı dosya iki listede birden olabilir.
        downloads.onChange = { [weak big] in big?.isStale = true }
        big.onChange = { [weak downloads] in downloads?.isStale = true }
        clean.onTrashEmptied = { [weak downloads, weak big, weak apps] in
            downloads?.forgetMoved()
            big?.forgetMoved()
            apps?.notice = nil
        }
    }

    var isMovingFiles: Bool { downloads.isMoving || big.isMoving }

    /// Dosyalar çöpe taşındıktan sonra "Çöpü boşalt" denince.
    func goEmptyTrash() {
        section = .clean
        Task { await clean.emptyTrashOnly() }
    }

    func openLog() {
        let file = clean.logFile
        guard FileManager.default.fileExists(atPath: file.path) else {
            let alert = NSAlert()
            alert.messageText = "Henüz bir şey silinmedi"
            alert.informativeText = "Makilin bir şey sildiğinde ya da çöpe taşıdığında burada listelenir."
            alert.runModal()
            return
        }
        NSWorkspace.shared.open(file)
    }
}
