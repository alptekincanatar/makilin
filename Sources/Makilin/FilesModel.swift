import AppKit
import MakilinCore
import SwiftUI

/// "İndirilenler" ve "Büyük dosyalar" ekranlarının ortak beyni.
@MainActor
final class FilesModel: ObservableObject {
    enum Source { case downloads, big }
    enum Phase: Equatable { case intro, loading, ready }

    enum Filter: String, CaseIterable, Identifiable {
        case all, installers, videos, old
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: "Hepsi"
            case .installers: "Kurulum dosyaları"
            case .videos: "Videolar"
            case .old: "3 aydan eski"
            }
        }
    }

    struct Notice: Equatable {
        var text: String
        var canUndo: Bool
        var offersTrash: Bool
    }

    @Published var phase: Phase
    @Published var listing = FileListing()
    @Published var progressName = ""
    @Published var filter: Filter = .all { didSet { if filter != oldValue { selection = [] } } }
    @Published var selection: Set<String> = []
    @Published var notice: Notice?
    @Published var isMoving = false

    /// Temizlik sürerken çöpe yeni bir şey girmesin diye.
    var isBlocked: () -> Bool = { false }
    /// Öbür liste aynı dosyayı gösteriyor olabilir.
    var onChange: () -> Void = {}
    var isStale = false

    let source: Source
    private let finder: FileFinder
    private let mover: TrashMover
    private let log: OperationLog
    private var lastMoved: [TrashMover.Moved] = []
    private var loading: Task<Void, Never>?
    private var loadedAt = Date.distantPast

    private var seenKey: String { source == .downloads ? "indirilenlerAcildi" : "buyukDosyalarAcildi" }

    init(source: Source, home: String, log: OperationLog) {
        self.source = source
        self.log = log
        finder = FileFinder(home: home)
        mover = TrashMover(home: home)
        let key = source == .downloads ? "indirilenlerAcildi" : "buyukDosyalarAcildi"
        phase = UserDefaults.standard.bool(forKey: key) ? .loading : .intro
    }

    var filters: [Filter] { source == .downloads ? [.all, .installers, .old] : [.all, .videos, .old] }

    var visible: [UserFile] {
        switch filter {
        case .all: listing.files
        case .installers: listing.files.filter { $0.kind == .installer }
        case .videos: listing.files.filter { $0.kind == .video }
        case .old: listing.files.filter { $0.isOlder(thanDays: 90) }
        }
    }

    var selected: [UserFile] { visible.filter { selection.contains($0.id) } }
    var selectedBytes: Int64 { selected.reduce(0) { $0 + $1.bytes } }

    func start() {
        UserDefaults.standard.set(true, forKey: seenKey)
        load()
    }

    func loadIfNeeded() {
        if phase == .loading, loading == nil { load() } else if phase == .ready, isStale { load(quietly: true) }
    }

    /// Makilin'e geri dönüldüğünde liste eskimişse yenilenir. Seçim yapılmışsa bozulmaz.
    func refreshIfOld() {
        guard phase == .ready, selection.isEmpty, !isMoving, Date().timeIntervalSince(loadedAt) > 60 else { return }
        load(quietly: true)
    }

    func load(quietly: Bool = false) {
        loading?.cancel()
        isStale = false
        if !quietly {
            phase = .loading
            selection = []
        }
        progressName = ""
        loading = Task {
            let show: @Sendable (String) -> Void = { [weak self] name in
                Task { @MainActor in self?.progressName = name }
            }
            let work = Task.detached(priority: .userInitiated) { [finder, source] in
                source == .downloads ? finder.downloads() : finder.bigFiles(onProgress: show)
            }
            let result = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled else { return }
            listing = result
            // Sessiz yenileme sürerken çöpe taşınanlar listeye geri dönmesin, seçim bozulmasın.
            listing.files.removeAll { !FileManager.default.fileExists(atPath: $0.url.path) }
            selection.formIntersection(listing.files.map(\.id))
            loadedAt = Date()
            phase = .ready
        }
    }

    func toggle(_ file: UserFile) {
        if selection.contains(file.id) { selection.remove(file.id) } else { selection.insert(file.id) }
    }

    func toggleAll() {
        let ids = Set(visible.map(\.id))
        selection = selection.isSuperset(of: ids) ? [] : ids
    }

    func reveal(_ file: UserFile) { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }

    func moveSelection() async {
        let batch = selected
        guard !batch.isEmpty, !isMoving, !isBlocked() else { return }
        isMoving = true
        notice = nil
        let (moved, failed) = await Task.detached(priority: .userInitiated) { [mover, log] in
            var moved: [TrashMover.Moved] = []
            var failed: [(file: UserFile, reason: TrashMover.Failure)] = []
            for file in batch {
                do throws(TrashMover.Failure) {
                    let item = try mover.moveToTrash(file)
                    log.write("çöpe taşındı", item.original.path, bytes: item.bytes)
                    moved.append(item)
                } catch { failed.append((file, error)) }
            }
            return (moved, failed)
        }.value
        lastMoved = moved
        let missing = failed.filter { $0.reason == .missing }.map(\.file)
        let changed = failed.filter { $0.reason == .changed }.map(\.file)
        let refused = failed.filter { $0.reason != .missing && $0.reason != .changed }.map(\.file)
        let gone = Set(moved.map(\.original.path) + missing.map(\.id))
        listing.files.removeAll { gone.contains($0.id) }
        selection = []
        isMoving = false

        var text: [String] = []
        if !moved.isEmpty {
            text.append("\(moved.count) öğe çöpe taşındı (\(Format.size(moved.reduce(0) { $0 + $1.bytes }))). Yer, çöp boşalınca açılır.")
        }
        if !missing.isEmpty { text.append("\(Self.names(missing)) zaten yerinde yok.") }
        if !changed.isEmpty { text.append("\(Self.names(changed)) bu arada değişti ve taşınmadı. Liste yenilendi, istersen yeniden seç.") }
        if !refused.isEmpty { text.append("\(Self.names(refused)) taşınamadı, yerinde duruyor.") }
        notice = Notice(text: text.joined(separator: " "), canUndo: !moved.isEmpty, offersTrash: !moved.isEmpty)
        onChange()
        if !changed.isEmpty { load(quietly: true) }
    }

    private static func names(_ files: [UserFile]) -> String {
        files.count > 2 ? "\(files.count) öğe" : ListFormatter.turkish(files.map(\.name))
    }

    func undo() async {
        let batch = lastMoved
        // Çöp boşaltılırken geri alınan klasörün içi silinmeye devam ederdi.
        guard !batch.isEmpty, !isMoving, !isBlocked() else { return }
        lastMoved = []
        isMoving = true
        let results = await Task.detached { [log] in
            batch.map { item in
                let result = TrashMover.putBack(item)
                if result != .failed { log.write("çöpten geri alındı", item.original.path, bytes: item.bytes) }
                return result
            }
        }.value
        isMoving = false
        let failed = results.filter { $0 == .failed }.count
        let incomplete = results.filter { $0 == .incomplete }.count
        var text: [String] = []
        if failed < batch.count { text.append("\(batch.count - failed) öğe eski yerine kondu.") }
        if incomplete > 0 { text.append("\(incomplete) klasörün içindekilerin bir kısmı çöpteyken silinmişti.") }
        if failed > 0 {
            text.append("\(failed) öğe geri konamadı. Çöp Sepeti'ni aç, oradaysa öğeyi dışarı sürükle. Çöp boşaltıldıysa geri gelmez.")
        }
        notice = Notice(text: text.joined(separator: " "), canUndo: false, offersTrash: false)
        onChange()
        load(quietly: true)
    }

    /// Çöp boşaldıktan sonra "Geri al" bir işe yaramaz.
    func forgetMoved() {
        lastMoved = []
        notice = nil
    }
}
