import AppKit
import MakilinCore
import SwiftUI

/// Arka plandaki silme işiyle ekran arasındaki küçük köprü.
final class Progress: @unchecked Sendable {
    private let lock = NSLock()
    private var _bytes: Int64 = 0
    private var _name = ""
    private var _states: [String: CleanModel.Step.State] = [:]
    private var _cancelled = false

    func add(_ bytes: Int64) { lock.withLock { _bytes += bytes } }
    func start(_ id: String, _ name: String) {
        lock.withLock {
            _name = name
            _states[id] = .running
        }
    }
    func finish(_ id: String, _ state: CleanModel.Step.State) { lock.withLock { _states[id] = state } }
    func cancel() { lock.withLock { _cancelled = true } }
    var bytes: Int64 { lock.withLock { _bytes } }
    var name: String { lock.withLock { _name } }
    var states: [String: CleanModel.Step.State] { lock.withLock { _states } }
    var isCancelled: Bool { lock.withLock { _cancelled } }
}

@MainActor
final class CleanModel: ObservableObject {
    enum Phase: Equatable { case welcome, scanning, ready, closing(String), cleaning, done }

    struct Summary: Equatable {
        var bytes: Int64 = 0
        /// Çöp boşaltılması istendiyse sonucu.
        var trash: TrashBin.Emptying?
        /// Finder bazı klasörlerin boyutunu bilmiyordu; gerçek kazanç daha fazla.
        var isAtLeast = false
        var wasStopped = false
        /// Açık olduğu için atlananlar.
        var skipped: [String] = []
        var skippedBytes: Int64 = 0
        /// Bir kısmı silinemeyenler.
        var partly: [String] = []
        /// macOS yeri hemen boşaltmadıysa (Time Machine yerel kopyaları yüzünden).
        var isDelayed = false
        /// Temizlikten hemen önceki boş yer.
        var freeBefore: Int64?
    }

    /// Temizlik sürerken listede bir satır.
    struct Step: Identifiable, Equatable {
        enum State { case waiting, closing, running, done, skipped, partly }
        static let trash = "trash"

        let id: String
        let name: String
        let bundleID: String?
        /// Finder çöpün boyutunu söylemediyse boş kalır.
        let size: String
        var state = State.waiting
    }

    @Published var phase: Phase
    @Published var disk: DiskSpace
    @Published var items: [CleanItem] = []
    @Published var trash: TrashBin.State = .unknown
    @Published var chosen: Set<String> = []
    @Published var trashChosen = true
    /// "Çöpü boşalt" ile gelindi: listedeki öbür kalemlere dokunulmaz.
    @Published var trashOnly = false
    /// Programı şu an açık olan kalemler.
    @Published var openItems: Set<String> = []
    @Published var cleanedBytes: Int64 = 0
    @Published var plannedBytes: Int64 = 0
    @Published var currentName = ""
    /// Onaylanan işin satırları. Canlı seçimden üretilmez: onay penceresi kapanınca
    /// seçim değişir, dokunulmayan kalemler de temizlenmiş gibi görünürdü.
    @Published var steps: [Step] = []
    @Published var summary = Summary()
    @Published var isConfirming = false
    /// "Temizle"ye basıldı, onay penceresi hazırlanıyor.
    @Published var isPreparing = false
    /// Finder çöpü boşaltmaya başladıysa artık durdurulamaz.
    @Published var canStop = true
    /// Finder çöpü boşaltırken çöpleri de boşalacak olan takılı diskler.
    @Published var otherDisks: [String] = []

    var onTrashEmptied: () -> Void = {}

    let home: String
    private let tree: SafeTree
    private let bin: TrashBin
    private let log: OperationLog
    private var progress = Progress()
    private var skipWaiting = false
    private var scanID = 0
    /// Taramadan sonra açılan, kapatılamayan ya da kapatmaya değmeyen
    /// programların kalemleri. Program kapanınca listeye geri gelirler.
    @Published private var held: Set<String> = []

    /// Açık bir programı kapattırmaya değecek en küçük kazanç.
    private static let worthClosing: Int64 = 100_000_000

    init(home: String, skipsWelcome: Bool = UserDefaults.standard.bool(forKey: "tanisildi")) {
        self.home = home
        tree = SafeTree(home: home)
        bin = TrashBin(tree: tree)
        log = OperationLog(home: home)
        disk = DiskSpace.current(path: home) ?? DiskSpace(total: 1, free: 0)
        phase = skipsWelcome ? .scanning : .welcome
    }

    /// Kapatma ya da silme sürüyor; bu sırada başka hiçbir iş başlatılmaz.
    var isWorking: Bool {
        switch phase {
        case .closing, .cleaning: true
        default: false
        }
    }

    // MARK: Toplamlar

    private var trashContents: TrashBin.Contents? {
        if case .full(let contents) = trash { return contents }
        return nil
    }

    var trashBytes: Int64 { trashContents?.bytes ?? 0 }
    var trashCount: Int { trashContents?.count ?? 0 }
    var trashIsExact: Bool { trashContents?.exact ?? true }

    /// Finder, içini saymadığı klasörlerin boyutunu söylemez.
    var trashSize: String {
        if trashIsExact { return Format.size(trashBytes) }
        return trashBytes > 0 ? "en az \(Format.size(trashBytes))" : "boyutu bilinmiyor"
    }
    var willEmptyTrash: Bool { (trashChosen || trashOnly) && trashCount > 0 }
    var chosenItems: [CleanItem] { trashOnly ? [] : items.filter { chosen.contains($0.id) && !held.contains($0.id) } }
    var chosenBytes: Int64 { chosenItems.reduce(0) { $0 + $1.bytes } + (willEmptyTrash ? trashBytes : 0) }
    var openChosen: [CleanItem] { chosenItems.filter { openItems.contains($0.id) } }
    var isClean: Bool { items.allSatisfy { held.contains($0.id) } && trash == .empty }

    func items(in group: CleanGroup) -> [CleanItem] { items.filter { $0.group == group && !held.contains($0.id) } }

    // MARK: Tarama

    func finishWelcome() {
        UserDefaults.standard.set(true, forKey: "tanisildi")
        phase = .scanning
        Task {
            await bin.askPermission()
            await scan()
        }
    }

    /// Her çağrı öncekini geçersiz kılar: ekrana yalnızca en yeni tarama yazar.
    func scan() async {
        guard !isWorking else { return }
        scanID += 1
        let mine = scanID
        phase = .scanning
        isConfirming = false
        items = []
        chosen = []
        held = []
        // Az önce boşaltılan çöpün boyutu yeniden bulunmuş gibi görünmesin.
        trash = .unknown
        currentName = ""
        summary = Summary()
        cleanedBytes = 0
        refreshDisk()

        let scanner = CacheScanner(tree: tree, hasFullAccess: bin.isReadable)
        async let trashState = bin.state()
        let show: @Sendable (CleanItem) -> Void = { [weak self] item in
            Task { @MainActor in
                guard let self, self.scanID == mine, self.phase == .scanning else { return }
                self.items.append(item)
                self.currentName = item.name
            }
        }
        let found = await Task.detached(priority: .userInitiated) { await scanner.scan(onFound: show) }.value
        // Finder izni beklenirken son bulunan programın adı ekranda kalmasın.
        if mine == scanID { currentName = "Çöp Sepeti" }
        let state = await trashState
        let open = await Task.detached { [tree] in Self.busy(found, tree: tree) }.value
        guard mine == scanID else { return }
        trash = state
        // Kapatmaya değmeyen ya da kapatılamayan (arka planda çalışan)
        // programların kalemleri gizlenir, programları kapanınca geri gelir.
        items = found
        held = Self.notWorthAsking(found, open)
        openItems = open
        chosen = Set(items.map(\.id))
        phase = .ready
    }

    private static func isWorthAsking(_ item: CleanItem) -> Bool {
        item.bytes >= worthClosing && !closable(item).isEmpty
    }

    private static func notWorthAsking(_ items: [CleanItem], _ open: Set<String>) -> Set<String> {
        Set(items.filter { open.contains($0.id) && !isWorthAsking($0) }.map(\.id))
    }

    private func busyNow(_ items: [CleanItem]) async -> Set<String> {
        await Task.detached { [tree] in Self.busy(items, tree: tree) }.value
    }

    private nonisolated static func busy(_ items: [CleanItem], tree: SafeTree) -> Set<String> {
        let running = RunningApps.current()
        return Set(items.filter { Cleaner.isBusy($0, tree: tree, running: running) }.map(\.id))
    }

    /// Kullanıcının pencereyle kullandığı, kapatması istenebilecek programlar.
    static func closable(_ item: CleanItem) -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { app in
            guard app.activationPolicy == .regular, let id = app.bundleIdentifier else { return false }
            return RunningApps(bundleIDs: [id]).contains(anyOf: item.owners)
        }
    }

    func refreshDisk() {
        if let now = DiskSpace.current(path: home) { disk = now }
    }

    func refreshOpenApps() async {
        guard phase == .ready else { return }
        let current = items
        let mine = scanID
        var open = await busyNow(current)
        var hidden = Self.notWorthAsking(current, open)
        // Az önce kapatılan programın yardımcıları birkaç saniye daha yaşayabilir.
        // Kalemi hemen gizlersek kullanıcı kapattığı hâlde temizlenmez.
        // Açık gördüğümüz bir program kapandıysa daha uzun, küçük kalemlerde hiç beklenmez.
        let large = Set(current.filter { $0.bytes >= Self.worthClosing }.map(\.id))
        for second in 0..<15 {
            let fresh = hidden.subtracting(held).intersection(large)
            guard !fresh.isEmpty, second < 5 || !fresh.isDisjoint(with: openItems), phase == .ready, mine == scanID else { break }
            try? await Task.sleep(for: .seconds(1))
            open = await busyNow(current)
            hidden = Self.notWorthAsking(current, open)
        }
        guard phase == .ready, mine == scanID else { return }
        openItems = open
        held = hidden
    }

    func askTrashPermission() async {
        if trash == .denied {
            SystemSettings.open(.automation)
            return
        }
        await bin.askPermission()
        await refreshTrash()
    }

    func refreshTrash() async {
        guard phase == .ready else { return }
        let state = await bin.state()
        if phase == .ready { trash = state }
    }

    /// Ekrana dönüldüğünde: başka yerde çöpe bir şey atılmış, program açılmış olabilir.
    func refresh() async {
        guard phase == .ready || phase == .done else { return }
        refreshDisk()
        await refreshOpenApps()
        await refreshTrash()
        // Onay beklerken çöp Finder'dan boşaltıldıysa sorulacak bir şey kalmamıştır.
        if isConfirming, chosenItems.isEmpty, !willEmptyTrash { isConfirming = false }
    }

    func repairFinderSetting() async { await bin.repairFinderSetting() }

    // MARK: Temizlik

    func confirm() async {
        guard phase == .ready, !isPreparing, !isConfirming else { return }
        isPreparing = true
        defer { isPreparing = false }
        if !trashOnly { await refreshOpenApps() }
        await refreshTrash()
        guard phase == .ready, chosenBytes > 0 || willEmptyTrash else { return }
        otherDisks = willEmptyTrash ? bin.otherDisks() : []
        isConfirming = true
    }

    /// Dosyalar çöpe taşındıktan sonra "Çöpü boşalt" denince yalnızca çöp sorulur.
    func emptyTrashOnly() async {
        guard !isWorking else { return }
        if phase != .ready { await scan() }
        guard phase == .ready, !isPreparing, !isConfirming else { return }
        trashOnly = true
        await confirm()
        if !isConfirming { trashOnly = false }
    }

    /// Şu anki seçimle temizlik başlasa listede görünecek satırlar.
    func plannedSteps() -> [Step] {
        var steps = chosenItems.map { Step(id: $0.id, name: $0.name, bundleID: $0.bundleID, size: Format.size($0.bytes)) }
        if willEmptyTrash {
            let size = trashIsExact || trashBytes > 0 ? Format.size(trashBytes) : ""
            steps.append(Step(id: Step.trash, name: "Çöp Sepeti", bundleID: nil, size: size))
        }
        return steps
    }

    private func show(_ progress: Progress) {
        cleanedBytes = progress.bytes
        currentName = progress.name
        let states = progress.states
        for index in steps.indices {
            if let state = states[steps[index].id], state != steps[index].state { steps[index].state = state }
        }
    }

    private func markClosing(_ ids: Set<String>) {
        for index in steps.indices {
            let state = ids.contains(steps[index].id) ? Step.State.closing : .waiting
            if state != steps[index].state { steps[index].state = state }
        }
    }

    func clean(closingApps: Bool) async {
        guard phase == .ready else { return }
        // Onaylanan ne ise o: bundan sonra listeye ya da çöpe girenler bu işin dışında.
        let batch = chosenItems
        let confirmed = willEmptyTrash ? trashContents : nil
        let toClose = closingApps ? openChosen : []
        let hadOtherDisks = !otherDisks.isEmpty
        let progress = Progress()
        self.progress = progress
        steps = plannedSteps()
        isConfirming = false
        summary = Summary()
        cleanedBytes = 0
        currentName = ""
        canStop = true
        refreshDisk()
        let freeBefore = disk.free

        if !toClose.isEmpty {
            markClosing(Set(toClose.map(\.id)))
            await close(toClose, progress)
            markClosing([])
            if progress.isCancelled {
                phase = .ready
                await refresh()
                return
            }
        }

        let trashPart = confirmed?.bytes ?? 0
        plannedBytes = batch.reduce(0) { $0 + $1.bytes } + trashPart
        phase = .cleaning
        // Açık bırakılan programların payı hedefe katılmaz, yoksa çubuk yarıda kalır.
        let open = await Task.detached { [tree] in Self.busy(batch, tree: tree) }.value
        plannedBytes = batch.filter { !open.contains($0.id) }.reduce(0) { $0 + $1.bytes } + trashPart

        let ticker = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled else { return }
                show(progress)
            }
        }

        let cleaner = Cleaner(tree: tree)
        let results = await Task.detached(priority: .userInitiated) { [log] in
            cleaner.clean(
                batch, isCancelled: { progress.isCancelled }, onStart: { progress.start($0.id, $0.name) },
                onBytes: { progress.add($0) },
                // Kalem kalem yazılır ki yarıda çıkılsa bile ne silindiği belli olsun.
                onFinish: {
                    progress.finish($0.id, Self.state($0.verdict, stopped: progress.isCancelled))
                    log.write(Self.logWord($0.verdict, stopped: progress.isCancelled), $0.item.name, bytes: $0.bytes)
                })
        }.value

        if let confirmed, !progress.isCancelled {
            progress.start(Step.trash, "Çöp Sepeti")
            let before = progress.bytes
            let outcome = await bin.empty(
                confirmed, isCancelled: { progress.isCancelled }, onBytes: { progress.add($0) },
                onCommit: { [log, weak self] in
                    log.write("çöp boşaltılıyor", "\(confirmed.count) öğe", bytes: confirmed.bytes)
                    await self?.lockStop()
                })
            summary.trash = outcome
            progress.finish(Step.trash, outcome == .emptied ? .done : (outcome == .failed ? .partly : .waiting))
            log.write(Self.logWord(outcome), "\(confirmed.count) öğe", bytes: progress.bytes - before)
            if outcome == .emptied { onTrashEmptied() }
        }
        ticker.cancel()
        canStop = true

        for result in results {
            switch result.verdict {
            case .cleaned: break
            case .skippedOpen:
                summary.skipped.append(result.item.name)
                summary.skippedBytes += result.item.bytes
            case .partly: if !progress.isCancelled { summary.partly.append(result.item.name) }
            }
        }
        summary.bytes = progress.bytes
        summary.isAtLeast = confirmed?.exact == false && summary.trash == .emptied
        summary.wasStopped = progress.isCancelled && summary.trash != .emptied
        summary.freeBefore = freeBefore
        show(progress)
        // Diskin yeni durumu birkaç saniye geç yansıyabilir.
        try? await Task.sleep(for: .seconds(1))
        refreshDisk()
        // Takılı diskin çöpü de boşaldıysa bu Mac'te az yer açılması normaldir.
        summary.isDelayed = !hadOtherDisks && summary.bytes > 5_000_000_000 && disk.free - freeBefore < summary.bytes / 2
        phase = .done
    }

    private func lockStop() { canStop = false }

    private nonisolated static func state(_ verdict: Cleaner.Verdict, stopped: Bool) -> Step.State {
        switch verdict {
        case .skippedOpen: .skipped
        case .cleaned where !stopped: .done
        case .cleaned, .partly: .partly
        }
    }

    private nonisolated static func logWord(_ verdict: Cleaner.Verdict, stopped: Bool) -> String {
        switch verdict {
        case .skippedOpen: "dokunulmadı, programı açıktı"
        case .cleaned where !stopped: "temizlendi"
        case .cleaned, .partly: "bir kısmı temizlendi"
        }
    }

    private nonisolated static func logWord(_ outcome: TrashBin.Emptying) -> String {
        switch outcome {
        case .emptied: "çöp boşaltıldı"
        case .stopped: "çöp boşaltma durduruldu"
        case .changed: "çöp boşaltılmadı, içine yeni öğe girmişti"
        case .failed: "çöp tam boşaltılamadı"
        }
    }

    func stop() { progress.cancel() }
    func continueWithoutWaiting() { skipWaiting = true }

    /// Programlara "çık" der, zorlamaz: kaydedilmemiş iş varsa kararı kullanıcı verir.
    private func close(_ items: [CleanItem], _ progress: Progress) async {
        var seen = Set<pid_t>()
        let apps = items.flatMap(Self.closable).filter { seen.insert($0.processIdentifier).inserted }
        skipWaiting = false
        // Kullanıcı programı kendisi kapattıysa yalnızca yardımcıları beklenir.
        phase = .closing(ListFormatter.turkish(apps.isEmpty ? items.map(\.name) : apps.compactMap(\.localizedName)))
        apps.forEach { $0.terminate() }
        let deadline = Date().addingTimeInterval(180)
        while Date() < deadline, !skipWaiting, !progress.isCancelled {
            let left = apps.filter { !$0.isTerminated }
            guard !left.isEmpty else { break }
            phase = .closing(ListFormatter.turkish(left.compactMap(\.localizedName)))
            markClosing(await busyNow(items))
            try? await Task.sleep(for: .milliseconds(400))
        }
        // Yardımcı süreçler ana programdan sonra kapanır; en çok 15 saniye beklenir.
        let closed = items.filter { Self.closable($0).isEmpty }
        let limit = Date().addingTimeInterval(15)
        while Date() < limit, !skipWaiting, !progress.isCancelled {
            let busy = await busyNow(closed)
            guard !busy.isEmpty else { break }
            markClosing(busy)
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    var logFile: URL { log.file }
    var operationLog: OperationLog { log }
}

/// Sistem Ayarları'nın ilgili sayfasını açar.
enum SystemSettings {
    enum Page: String {
        case automation = "Privacy_Automation"
        case files = "Privacy_FilesAndFolders"
        case appManagement = "Privacy_AppBundles"
    }

    static func open(_ page: Page) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(page.rawValue)") else { return }
        NSWorkspace.shared.open(url)
    }
}
