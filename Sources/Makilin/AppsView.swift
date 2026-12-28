import AppKit
import MakilinCore
import SwiftUI

@MainActor
final class AppsModel: ObservableObject {
    enum Order: String, CaseIterable, Identifiable {
        case size, unused, name
        var id: String { rawValue }
        var title: String {
            switch self {
            case .size: "En büyük"
            case .unused: "Uzun süredir açılmayan"
            case .name: "İsme göre"
            }
        }
    }

    enum Stage: Equatable { case preparing, ready, closing, removing, failed(String) }

    struct Removal: Identifiable {
        let app: InstalledApp
        var plan: RemovalPlan?
        var stage: Stage = .preparing
        var id: String { app.id }
    }

    @Published var apps: [InstalledApp] = []
    @Published var sizes: [String: Int64] = [:]
    @Published var isLoading = true
    @Published var order: Order = .size
    @Published var search = ""
    @Published var removal: Removal?
    @Published var notice: String?

    /// Temizlik sürerken çöpe yeni bir şey girmesin diye.
    var isBlocked: () -> Bool = { false }

    private let catalog: AppCatalog
    private let log: OperationLog
    private var loading: Task<Void, Never>?

    init(home: String, log: OperationLog) {
        catalog = AppCatalog(home: home)
        self.log = log
    }

    var visible: [InstalledApp] {
        let found = search.isEmpty ? apps : apps.filter { 
            // Türkçe kurallar bilerek kullanılmaz: "indesign", "InDesign"ı bulmalı.
            $0.name.range(of: search, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
        switch order {
        case .name: return found
        case .size: return found.sorted { (sizes[$0.id] ?? -1, $1.name) > (sizes[$1.id] ?? -1, $0.name) }
        // Açılış kaydı olmayanlar yanıltıcı olmasın diye sona konur.
        case .unused: return found.sorted { ($0.lastUsed ?? .distantFuture) < ($1.lastUsed ?? .distantFuture) }
        }
    }

    func loadIfNeeded() { if loading == nil { load() } }

    func load() {
        loading?.cancel()
        isLoading = apps.isEmpty
        loading = Task {
            let catalog = catalog
            let found = await Task.detached(priority: .userInitiated) { catalog.installed() }.value
            guard !Task.isCancelled else { return }
            apps = found
            isLoading = false
            await withTaskGroup(of: (String, Int64).self) { group in
                var waiting = found.makeIterator()
                for _ in 0..<4 {
                    if let app = waiting.next() { group.addTask { (app.id, AppCatalog.size(of: app.url)) } }
                }
                for await (id, bytes) in group {
                    guard !Task.isCancelled else { return group.cancelAll() }
                    sizes[id] = bytes
                    if let app = waiting.next() { group.addTask { (app.id, AppCatalog.size(of: app.url)) } }
                }
            }
        }
    }

    func ask(_ app: InstalledApp) {
        removal = Removal(app: app)
        guard !isVendor(app) else {
            removal?.stage = .ready
            return
        }
        Task {
            let plan = await Task.detached(priority: .userInitiated) { [catalog] in catalog.plan(for: app) }.value
            guard removal?.app == app else { return }
            removal?.plan = plan
            removal?.stage = .ready
        }
    }

    func isVendor(_ app: InstalledApp) -> Bool {
        if case .vendor = app.removal { return true }
        return false
    }

    func isRunning(_ app: InstalledApp) -> Bool { AppCatalog.isRunning(app) }

    func remove() async {
        guard !isBlocked(), let current = removal, let plan = current.plan, current.stage == .ready else { return }
        let app = current.app
        if isRunning(app) {
            removal?.stage = .closing
            AppCatalog.openParts(app).forEach { $0.terminate() }
            // Penceresi kapandığı hâlde arkada kalan parçaya 10 saniye tanınır.
            var patience = 20
            for _ in 0..<240 where patience > 0 {
                guard isRunning(app) else { break }
                guard removal?.app == app else { return }
                if AppCatalog.openParts(app).isEmpty { patience -= 1 }
                try? await Task.sleep(for: .milliseconds(500))
            }
            guard removal?.app == app else { return }
        }
        removal?.stage = .removing
        switch await catalog.remove(plan) {
        case .success(let removed):
            for item in removed.items { log.write("program çöpe taşındı", item.path, bytes: item.bytes) }
            apps.removeAll { $0 == app }
            removal = nil
            notice = "\(app.name) çöpe taşındı (\(Format.size(removed.bytes))). Yer, çöp boşalınca açılır."
        case .failure(.running):
            removal?.stage = .failed(
                "\(app.name) arka planda hâlâ çalışıyor. Ekranın sağ üstünde simgesi varsa oradan çık ya da Mac'ini yeniden başlat, sonra “Vazgeç”e basıp yeniden “Kaldır” de.")
        case .failure(.cancelled):
            removal?.stage = .ready
        case .failure(.changed):
            load()
            removal?.stage = .failed("Program bu arada değişti. Liste yenilendi. “Vazgeç”e basıp yeniden “Kaldır” de.")
        case .failure(.refused):
            removal?.stage = .failed("Mac buna izin vermedi. Uygulamalar klasöründen çöpe elle sürükleyebilirsin.")
        }
    }

    func openVendor(_ url: URL) {
        // Kaldırıcısı olmayan programın kendisini açmak bir işe yaramaz, yeri gösterilir.
        if url == removal?.app.url { NSWorkspace.shared.activateFileViewerSelecting([url]) } else { NSWorkspace.shared.open(url) }
        removal = nil
    }

    /// Kendi kaldırıcısıyla ya da elle kaldırılan programlar listeden düşsün.
    func dropMissing() { apps.removeAll { !FileManager.default.fileExists(atPath: $0.url.path) } }
}

struct AppsView: View {
    @ObservedObject var model: AppsModel
    /// Temizlik sürüyor.
    var isBlocked = false
    let onEmptyTrash: () -> Void

    var body: some View {
        Page {
            HStack(alignment: .top, spacing: 12) {
                Heading("Programlar", "Kullanmadığın programı kaldır. Kaldırılan program önce çöpe gider.")
                Button { model.load() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(IconButtonStyle()).offset(x: IconButtonStyle.inset).help("Yenile").accessibilityLabel("Yenile")
            }
        } content: {
            VStack(spacing: 0) {
                if let notice = model.notice {
                    Banner(symbol: "trash", text: notice) {
                        Button("Çöpü boşalt") { onEmptyTrash() }.buttonStyle(QuietButtonStyle(compact: true)).disabled(isBlocked)
                    }
                }
                HStack(spacing: 8) {
                    Segments(items: AppsModel.Order.allCases, selected: model.order, title: \.title) { model.order = $0 }
                    Spacer()
                    SearchField(text: $model.search)
                }
                .padding(.horizontal, Metric.margin).padding(.bottom, 10)
                if model.isLoading {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ColumnHeader(inset: Metric.icon + Metric.gap, date: "Son açılış", trailingWidth: AppRow.buttonWidth)
                    Hairline().padding(.horizontal, Metric.margin)
                    rows
                }
            }
        } bar: {
            if !model.apps.isEmpty { ActionBar(title: "\(Format.count(model.apps.count)) program", detail: isBlocked ? "Temizlik bitince program kaldırabilirsin." : total) { EmptyView() } }
        }
        .onAppear {
            model.dropMissing()
            model.loadIfNeeded()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.dropMissing()
        }
        .sheet(item: $model.removal) { _ in RemoveSheet(model: model) }
    }

    /// Boyutlar tek tek gelir; toplam, hepsi bilinmeden yazılmaz.
    private var total: String {
        let sizes = model.apps.compactMap { model.sizes[$0.id] }
        return sizes.count == model.apps.count ? "Toplam \(Format.size(sizes.reduce(0, +)))" : "Boyutlar hesaplanıyor"
    }

    private var rows: some View {
        let visible = model.visible
        return PageScroll {
            LazyVStack(spacing: 0) {
                ForEach(visible) { app in
                    AppRow(app: app, bytes: model.sizes[app.id], isBlocked: isBlocked) { model.ask(app) }
                    Hairline().padding(.horizontal, Metric.margin)
                }
                if visible.isEmpty {
                    Text("Bu isimde bir program yok.").font(.text).foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity).padding(.vertical, 48)
                }
            }
        }
    }
}

private struct AppRow: View {
    let app: InstalledApp
    static let buttonWidth: CGFloat = 68

    let bytes: Int64?
    let isBlocked: Bool
    let onRemove: () -> Void
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: Metric.gap) {
            FileIcon(path: app.url.path)
            Text(app.name).font(.row).foregroundStyle(Theme.ink).lineLimit(1)
            Spacer(minLength: 20)
            DateColumn(
                text: app.lastUsed.map { Format.ago($0) } ?? "Kayıt yok",
                spoken: app.lastUsed.map { "Son açılış: \(Format.ago($0))" } ?? "Açılış kaydı yok")
            RowEnd(amount: bytes.map(Format.size) ?? "…", trailingWidth: Self.buttonWidth) {
                Button("Kaldır", action: onRemove).buttonStyle(QuietButtonStyle(compact: true, isPlain: !isHovering))
                    // Çerçevesi görünmezken yazı sayfa kenarına otursun.
                    .offset(x: QuietButtonStyle.compactInset)
                    .accessibilityLabel("\(app.name) programını kaldır")
                    .disabled(isBlocked)
            }
        }
        .frame(height: 46)
        .padding(.horizontal, Metric.margin)
        .background(isHovering ? Theme.hover : .clear)
        .onHover { isHovering = $0 }
    }
}

private struct SearchField: View {
    @Binding var text: String
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Theme.muted).accessibilityHidden(true)
            TextField("", text: $text)
                .textFieldStyle(.plain).font(.text).foregroundStyle(Theme.ink).focused($isFocused)
                .accessibilityLabel("Program ara")
                // Sistemin kendi ipucu yazısı rengi dinlemiyor, yazılmış gibi koyu duruyor.
                .overlay(alignment: .leading) {
                    if text.isEmpty {
                        Text("Program ara").font(.text).foregroundStyle(Theme.muted).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
        }
        .padding(.horizontal, 8)
        .frame(width: 180, height: 28)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.control))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(isFocused ? Theme.accent : Theme.edge, lineWidth: isFocused ? 2 : 1)
        )
        .contentShape(Rectangle())
        .onTapGesture { isFocused = true }
    }
}

struct RemoveSheet: View {
    @ObservedObject var model: AppsModel

    var body: some View {
        if let removal = model.removal {
            SheetFrame {
                HStack(alignment: .top, spacing: 16) {
                    FileIcon(path: removal.app.url.path, size: 48)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(title(removal).typeset).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.ink)
                            .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                        Text(text(removal).typeset).font(.text).foregroundStyle(Theme.muted)
                            .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.bottom, 24)
            } leading: {
                if removal.stage != .removing, !isInformation(removal) {
                    Button("Vazgeç") { model.removal = nil }
                        .buttonStyle(QuietButtonStyle()).keyboardShortcut(.cancelAction)
                }
            } actions: {
                if [.preparing, .closing, .removing].contains(removal.stage) { ProgressView().controlSize(.small) }
                buttons(removal)
            }
            // Sonuç gelmeden Esc ile kapanırsa hata hiç görünmezdi.
            .interactiveDismissDisabled(removal.stage == .removing)
        }
    }

    private func title(_ removal: AppsModel.Removal) -> String {
        if model.isVendor(removal.app) { return removal.app.name }
        if case .failed = removal.stage { return "\(removal.app.name) kaldırılamadı" }
        return "\(removal.app.name) kaldırılsın mı?"
    }

    /// Yapılacak bir iş yok, yalnızca açıklama var.
    private func isInformation(_ removal: AppsModel.Removal) -> Bool {
        if case .vendor(_, nil) = removal.app.removal { return true }
        return false
    }

    private func text(_ removal: AppsModel.Removal) -> String {
        if case .vendor(let message, _) = removal.app.removal { return message }
        switch removal.stage {
        case .preparing: return "Boyutu hesaplanıyor…"
        case .closing: return "Program kapanıyor. Kaydedilsin mi diye sorarsa her zamanki gibi yanıtla. Soruyu göremiyorsan ekranın altında programın simgesine tıkla."
        case .removing: return "Çöpe taşınıyor…"
        case .failed(let message): return message
        case .ready:
            guard let plan = removal.plan else { return "" }
            var lines = ["Program ve geçici dosyaları çöpe taşınır: \(Format.size(plan.appBytes + plan.extraBytes))."]
            if plan.keptBytes > 1_000_000 {
                lines.append("Programda kayıtlı verilerin (\(Format.size(plan.keptBytes))) silinmez.")
            }
            if model.isRunning(removal.app) { lines.append("Program şu an açık, önce kapatılacak.") }
            if removal.app.removal == .needsPassword { lines.append("Mac şifreni sorabilir.") }
            return lines.joined(separator: " ")
        }
    }

    private func openerTitle(_ url: URL) -> String {
        if url == model.removal?.app.url { return "Finder'da göster" }
        if url.lastPathComponent.contains("Creative Cloud") { return "Creative Cloud'u aç" }
        return url.pathExtension == "app" ? "Kaldırıcıyı aç" : "Klasörünü aç"
    }

    @ViewBuilder private func buttons(_ removal: AppsModel.Removal) -> some View {
        if case .vendor(_, let opener) = removal.app.removal {
            if let opener {
                Button(openerTitle(opener).typeset) { model.openVendor(opener) }.buttonStyle(PrimaryButtonStyle())
            } else {
                Button("Tamam") { model.removal = nil }.buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.cancelAction)
            }
        } else if removal.stage == .ready {
            Button("Kaldır") { Task { await model.remove() } }.buttonStyle(PrimaryButtonStyle())
        } else if case .failed = removal.stage {
            Button("Finder'da göster".typeset) { NSWorkspace.shared.activateFileViewerSelecting([removal.app.url]) }
                .buttonStyle(PrimaryButtonStyle())
        }
    }
}
