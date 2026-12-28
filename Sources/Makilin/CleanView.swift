import MakilinCore
import SwiftUI

struct CleanView: View {
    @ObservedObject var model: CleanModel
    let onOpen: (Section) -> Void

    var body: some View {
        Group {
            switch model.phase {
            case .welcome: Color.clear
            case .scanning: scanning
            case .ready: if model.isClean { allClean } else { ready }
            case .closing(let names): closing(names)
            case .cleaning: cleaning
            case .done: DoneView(model: model, onOpen: onOpen)
            }
        }
        .sheet(isPresented: $model.isConfirming, onDismiss: { model.trashOnly = false }) { ConfirmSheet(model: model) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await model.refresh() }
        }
        .task { await model.refresh() }
    }

    private func bytes(in group: CleanGroup) -> Int64 {
        group == .trash ? model.trashBytes : model.items(in: group).reduce(0) { $0 + $1.bytes }
    }

    private var found: Int64 { CleanGroup.allCases.reduce(0) { $0 + bytes(in: $1) } }

    // MARK: Tarama

    private var scanning: some View {
        Page {
            Heading(
                found > 0 ? "bulundu" : "Disk taranıyor", "Silinebilecek geçici dosyalar aranıyor. Birkaç saniye sürer, hiçbir şey silinmez.",
                bytes: found > 0 ? found : nil, isLive: true, style: .hero)
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                Hairline().padding(.horizontal, Metric.margin)
                ForEach(CleanGroup.allCases) { group in
                    let size = bytes(in: group)
                    HStack(spacing: Metric.gap) {
                        CheckBox(isOn: false).disabled(true).accessibilityHidden(true)
                        GroupLabel(group: group, text: group.summary)
                        Spacer(minLength: 20)
                        RowEnd(amount: size > 0 ? Format.size(size) : "–", isMuted: size == 0) { EmptyView() }
                    }
                    .frame(height: Metric.row)
                    .padding(.horizontal, Metric.margin)
                    Hairline().padding(.horizontal, Metric.margin)
                }
                PermissionHint().padding(.horizontal, Metric.margin).padding(.top, 16)
            }
        } bar: {
            ActionBar(title: "Taranıyor", detail: model.currentName.isEmpty ? "Hazırlanıyor" : model.currentName) {
                ProgressView().controlSize(.small)
            }
        }
    }

    private var allClean: some View {
        Page {
            Heading("Temizlenecek dosya yok", "Şu an \(Format.size(model.disk.free)) boş yerin var.", style: .hero)
        } content: {
            PageScroll {
                VStack(alignment: .leading, spacing: 0) {
                    DiskOverview(disk: model.disk).padding(.bottom, 36)
                    NextSteps(onOpen: onOpen)
                }
                .padding(.horizontal, Metric.margin)
            }
        } bar: {
            ActionBar {
                Button("Yeniden tara") { Task { await model.scan() } }.buttonStyle(QuietButtonStyle())
                Button("İndirilenlere bak") { onOpen(.downloads) }.buttonStyle(PrimaryButtonStyle())
            }
        }
    }

    // MARK: Hazır

    private var ready: some View {
        let groups = CleanGroup.allCases.filter { $0 != .trash && !model.items(in: $0).isEmpty }
        return Page {
            Heading(
                found > 0 ? "temizlenebilir" : (model.trashCount > 0 ? "Çöp Sepeti boşaltılabilir" : "Temizlenecek geçici dosya yok"),
                model.willEmptyTrash
                    ? "Fotoğraf, belge ve çalışmalarına dokunulmaz. Çöp Sepeti'ndekiler ise kalıcı olarak silinir."
                    : "Fotoğraf, belge ve çalışmalarına dokunulmaz.",
                bytes: found > 0 ? found : nil, isAtLeast: !model.trashIsExact, style: .hero)
        } content: {
            PageScroll {
                VStack(spacing: 0) {
                    Hairline().padding(.horizontal, Metric.margin)
                    ForEach(groups) { group in
                        GroupRow(model: model, group: group)
                        Hairline().padding(.horizontal, Metric.margin)
                    }
                    if model.trash != .empty {
                        TrashRow(model: model)
                        Hairline().padding(.horizontal, Metric.margin)
                    }
                }
            }
        } bar: {
            ActionBar(title: selectionTitle, detail: selectionDetail) {
                Button(model.isPreparing ? "Hazırlanıyor…" : "Temizle") { Task { await model.confirm() } }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.isPreparing || (model.chosenBytes == 0 && !model.willEmptyTrash))
            }
        }
    }

    private var afterCleaning: String {
        "Temizlikten sonra yaklaşık \(Format.size(min(model.disk.free + model.chosenBytes, model.disk.total))) boş yer olur"
    }

    /// Geçici dosya yok, çöp de boşaltılamıyor: işaretlenecek hiçbir şey yok.
    private var hasNothingToChoose: Bool { found == 0 && model.trashCount == 0 }

    /// Her şey seçiliyken seçilen toplam başlıktakiyle aynıdır, yinelenmez.
    private var selectionTitle: String {
        if model.chosenBytes > 0 {
            if model.chosenBytes == found { return afterCleaning }
            return "\(model.willEmptyTrash && !model.trashIsExact ? "En az " : "")\(Format.size(model.chosenBytes)) seçili"
        }
        if hasNothingToChoose { return "Temizlenecek dosya yok" }
        return model.willEmptyTrash ? "Çöp Sepeti seçili" : "Seçim yapılmadı"
    }

    private var selectionDetail: String {
        if hasNothingToChoose { return model.trash == .unknown ? "Çöp Sepeti okunamadı." : "Çöp Sepeti için izin gerekiyor." }
        guard model.chosenBytes > 0 || model.willEmptyTrash else { return "Temizlenecekleri işaretle." }
        return model.chosenBytes > 0 && model.chosenBytes < found ? afterCleaning + "." : "Silmeden önce bir kez daha sorulur."
    }

    // MARK: Sürüyor

    private func closing(_ names: String) -> some View {
        Page {
            Heading("Programlar kapatılıyor", "\(names) kapanınca temizlik kendiliğinden başlar.", style: .hero)
        } content: {
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    Hairline()
                    InfoRow("square.and.arrow.down", "Kaydetme sorusu çıkarsa", "Her zamanki gibi yanıtla.")
                    Hairline()
                    InfoRow("dock.rectangle", "Soru görünmüyorsa", "Ekranın altında programın simgesine tıkla.")
                    Hairline()
                }
                .padding(.horizontal, Metric.margin).padding(.bottom, 28)
                CleaningList(model: model)
            }
        } bar: {
            ActionBar(title: "Kapanması bekleniyor") {
                Button("Vazgeç") { model.stop() }.buttonStyle(QuietButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Bekleme, açık kalanları atla") { model.continueWithoutWaiting() }.buttonStyle(QuietButtonStyle())
            }
        }
    }

    private var cleaning: some View {
        // Finder çöpün boyutunu söylemediyse ortada sayılacak bir hedef yoktur.
        let isMeasured = model.plannedBytes > 0
        let isTrashOnly = model.steps.allSatisfy { $0.id == CleanModel.Step.trash }
        return Page {
            VStack(alignment: .leading, spacing: 20) {
                Heading(
                    isMeasured ? "/ \(Format.size(model.plannedBytes)) temizlendi" : (isTrashOnly ? "Çöp Sepeti boşaltılıyor" : "Temizleniyor"),
                    !isMeasured && isTrashOnly
                        ? "Boyutu bilinmediği için ilerleme gösterilmiyor."
                        : (model.currentName.isEmpty ? "Hazırlanıyor" : "Siliniyor: \(model.currentName)"),
                    bytes: isMeasured ? model.cleanedBytes : nil, isLive: true, style: .hero)
                if isMeasured { ProgressBar(fraction: model.fractionDone) }
            }
        } content: {
            CleaningList(model: model)
        } bar: {
            if model.canStop {
                ActionBar(title: "Açık programlarını kullanabilirsin", detail: "Kapalı olanları temizlik bitene kadar açma.") {
                    Button("Durdur") { model.stop() }.buttonStyle(QuietButtonStyle())
                }
            } else {
                ActionBar(title: "Bu adım durdurulamaz", detail: "Finder çöpü boşaltıyor.") { EmptyView() }
            }
        }
    }
}

private struct ProgressBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { box in
            RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Theme.accent).frame(width: max(box.size.width * fraction, 6))
        }
        .frame(height: 6)
        .background(RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Theme.track))
        .animation(.linear(duration: 0.12), value: fraction)
        .accessibilityElement()
        .accessibilityLabel("İlerleme")
        .accessibilityValue(Format.percent(fraction))
    }
}

/// Silinecekler sırasıyla: bitenler, şu anki ve bekleyenler. Programların kapanması
/// beklenirken de görünür; o sırada kapanacak olanlar öne çıkar.
private struct CleaningList: View {
    @ObservedObject var model: CleanModel

    var body: some View {
        ScrollViewReader { scroll in
            PageScroll {
                VStack(spacing: 0) {
                    Hairline()
                    ForEach(model.steps) { step in
                        row(step)
                        Hairline()
                    }
                }
                .padding(.horizontal, Metric.margin)
            }
            .onChange(of: model.steps.first { $0.state == .running }?.id) { id in
                if let id { scroll.scrollTo(id) }
            }
        }
    }

    private func row(_ step: CleanModel.Step) -> some View {
        let isCurrent = step.state == .running || step.state == .closing
        let isPast = [.done, .skipped, .partly].contains(step.state)
        return HStack(spacing: Metric.gap) {
            Group {
                if step.id == CleanModel.Step.trash {
                    Image(systemName: "trash").font(.system(size: 14)).foregroundStyle(Theme.muted)
                } else {
                    FileIcon(path: AppIcons.path(step.bundleID), size: 20)
                }
            }
            .frame(width: Metric.icon)
            Text(step.name).font(isCurrent ? .textStrong : .text).foregroundStyle(isPast ? Theme.muted : Theme.ink).lineLimit(1)
            if let remark = remark(step.state) {
                Text(remark).font(.small).foregroundStyle(Theme.muted).lineLimit(1).fixedSize()
            }
            Spacer(minLength: 20)
            RowEnd(amount: step.size, isStrong: isCurrent, isMuted: !isCurrent) {
                switch step.state {
                case .waiting: EmptyView()
                case .closing, .running: ProgressView().controlSize(.small)
                // Onay işareti yalnızca gerçekten temizlenenlerde durur.
                case .done: mark("checkmark")
                case .skipped, .partly: mark("minus")
                }
            }
        }
        .frame(height: 40)
        .accessibilityElement(children: .combine)
        .accessibilityValue(spoken(step.state))
    }

    private func mark(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted).accessibilityHidden(true)
    }

    private func remark(_ state: CleanModel.Step.State) -> String? {
        switch state {
        case .skipped: "Açık, atlandı"
        case .partly: "Bir kısmı kaldı"
        default: nil
        }
    }

    private func spoken(_ state: CleanModel.Step.State) -> String {
        switch state {
        case .waiting: "bekliyor"
        case .closing: "kapanıyor"
        case .running: "siliniyor"
        case .done: "bitti"
        case .skipped, .partly: ""
        }
    }
}

// MARK: Satırlar

/// Grubun simgesi, adı ve tek satırlık açıklaması.
private struct GroupLabel: View {
    let group: CleanGroup
    let text: String
    var tint = Theme.muted

    var body: some View {
        HStack(spacing: Metric.gap) {
            Image(systemName: group.symbol).font(.system(size: 16)).foregroundStyle(tint).frame(width: Metric.icon)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(group.title).font(.row).foregroundStyle(Theme.ink)
                Text(text.typeset).font(.small).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct GroupRow: View {
    @ObservedObject var model: CleanModel
    let group: CleanGroup
    @State var isExpanded = false
    @State private var isHovering = false

    /// Çok küçük kalemler tek tek yazılmaz, sonda toplanır.
    private static let worthListing: Int64 = 20_000_000

    private var items: [CleanItem] { model.items(in: group) }
    private var total: Int64 { items.reduce(0) { $0 + $1.bytes } }
    private var chosen: Int64 { items.filter { model.chosen.contains($0.id) }.reduce(0) { $0 + $1.bytes } }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Metric.gap) {
                // Bir kısmı seçiliyse kutuda çizgi görünür; boş kutu "hiçbiri" demektir.
                Toggle(sources: items.map(one), isOn: \.self) { Text("") }
                    .toggleStyle(CheckBoxStyle()).labelsHidden()
                    .accessibilityLabel(group.title)
                    .accessibilityValue("\(items.filter { model.chosen.contains($0.id) }.count) / \(items.count) seçili")
                Button { withAnimation(.easeOut(duration: 0.18)) { isExpanded.toggle() } } label: {
                    HStack(spacing: Metric.gap) {
                        GroupLabel(group: group, text: group.summary)
                        Spacer(minLength: 20)
                        // Seçilenlerin toplamı yazar. Hiçbiri seçili değilse boyut soluk görünür, toplama girmez.
                        RowEnd(amount: Format.size(chosen > 0 ? chosen : total), isStrong: chosen > 0, isMuted: chosen == 0) {
                            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.faint)
                                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                                .frame(width: 12)
                        }
                    }
                    .frame(minHeight: Metric.row)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(isExpanded ? "Ayrıntıları gizle" : "Ayrıntıları göster")
            }
            .padding(.horizontal, Metric.margin)
            .background(isHovering ? Theme.hover : .clear)
            .onHover { isHovering = $0 }
            if isExpanded { details }
        }
        // Açılıp kapanırken ayrıntılar alttaki grubun üstüne taşmasın.
        .clipped()
    }

    private var details: some View {
        let large = items.filter { $0.bytes >= Self.worthListing }
        // Grupta yalnızca küçükler varsa hepsi yazılır, yoksa açılan grup hiçbir şey söylemezdi.
        let big = large.isEmpty ? items : large
        let small = large.isEmpty ? [] : items.filter { $0.bytes < Self.worthListing }
        let height = items.contains { $0.note != nil } ? 46 : Metric.subrow
        return VStack(spacing: 0) {
            ForEach(big) { item in
                let isOn = model.chosen.contains(item.id)
                HStack(spacing: Metric.gap) {
                    Toggle("", isOn: one(item)).toggleStyle(CheckBoxStyle()).labelsHidden().accessibilityLabel(item.name)
                        .frame(width: Metric.icon)
                    FileIcon(path: AppIcons.path(item.bundleID), size: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Text(item.name).font(.text).foregroundStyle(Theme.ink).lineLimit(1)
                            if model.openItems.contains(item.id) { Tag("Program açık") }
                        }
                        if let note = item.note { Text(note).font(.small).foregroundStyle(Theme.muted).lineLimit(1) }
                    }
                    Spacer(minLength: 12)
                    RowEnd(amount: Format.size(item.bytes), isMuted: !isOn) { EmptyView() }
                }
                .frame(height: height)
            }
            if !small.isEmpty {
                HStack(spacing: Metric.gap) {
                    // Üstündeki adlarla aynı hizada başlar.
                    Text("\(small.count) küçük kalem daha").font(.small).foregroundStyle(Theme.muted)
                        .padding(.leading, Metric.icon + 22 + Metric.gap * 2)
                    Spacer(minLength: 20)
                    RowEnd(amount: Format.size(small.reduce(0) { $0 + $1.bytes }), isMuted: true) { EmptyView() }
                }
                .frame(height: Metric.subrow)
            }
        }
        .padding(.leading, Metric.margin + Metric.check + Metric.gap).padding(.trailing, Metric.margin).padding(.bottom, 8)
    }

    private func one(_ item: CleanItem) -> Binding<Bool> {
        Binding(
            get: { model.chosen.contains(item.id) },
            set: { on in if on { model.chosen.insert(item.id) } else { model.chosen.remove(item.id) } })
    }
}

private struct Tag: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.tag).foregroundStyle(Theme.muted).lineLimit(1).fixedSize()
            .padding(.horizontal, 6).frame(height: 16)
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Theme.edge, lineWidth: 1))
    }
}

private struct TrashRow: View {
    @ObservedObject var model: CleanModel

    var body: some View {
        HStack(spacing: Metric.gap) {
            Toggle("", isOn: model.trashCount == 0 ? .constant(false) : $model.trashChosen).toggleStyle(CheckBoxStyle()).labelsHidden()
                .disabled(model.trashCount == 0).accessibilityLabel("Çöp Sepeti")
            // Geri gelmeyecek tek kalem bu; seçiliyken uyarı renginde durur.
            GroupLabel(group: .trash, text: explanation, tint: model.willEmptyTrash ? Theme.warning : Theme.muted)
            Spacer(minLength: 20)
            switch model.trash {
            case .full(let contents):
                RowEnd(
                    amount: contents.exact || contents.bytes > 0 ? Format.size(contents.bytes) : "", isStrong: model.trashChosen,
                    isMuted: !model.trashChosen
                ) { EmptyView() }
            case .needsPermission:
                Button("İzin ver") { Task { await model.askTrashPermission() } }.buttonStyle(QuietButtonStyle(compact: true))
            case .denied:
                Button("Ayarları aç") { Task { await model.askTrashPermission() } }.buttonStyle(QuietButtonStyle(compact: true))
            case .empty, .unknown: EmptyView()
            }
        }
        .frame(minHeight: Metric.row)
        .padding(.horizontal, Metric.margin)
    }

    private var explanation: String {
        switch model.trash {
        case .full(let contents):
            // Boyut kesin değilse "en az 4,2 GB" ya da "boyutu bilinmiyor" yazar.
            "\(Format.count(contents.count)) öğe\(contents.exact ? "" : ", \(model.trashSize)"). Boşaltınca geri gelmez."
        case .needsPermission: "Boşaltmak için izin gerekiyor. “İzin ver”e bas, Mac bir kez soracak."
        case .denied: "İzin kapalı. Ayarlar'da Makilin'in altındaki Finder'ı aç."
        case .empty: "Boş."
        case .unknown: "Şu an okunamadı. Ekranın altındaki çöp simgesine sağ tıklayıp “Çöpü Boşalt”a basabilirsin."
        }
    }
}

extension CleanGroup {
    var symbol: String {
        switch self {
        case .design: "paintbrush.pointed"
        case .browsers: "globe"
        case .apps: "square.grid.2x2"
        case .logs: "doc.text"
        case .trash: "trash"
        }
    }

    /// Tek satıra sığan açıklama: ne siliniyor, ne kalıyor.
    var summary: String {
        switch self {
        case .design: "Geçici dosyalar. Çalışmalarına dokunulmaz."
        case .browsers: "Geçici dosyalar. Şifreler, geçmiş ve oturumlar kalır."
        case .apps: "Geçici dosyalar. Sohbetler, ayarlar ve hesaplar kalır."
        case .logs: "Programların eski hata ve işlem notları."
        case .trash: "Daha önce çöpe attıkların."
        }
    }
}

extension CleanItem {
    var note: String? {
        switch id {
        case "app:com.adobe.photoshop": "Yapay zekâ geçici dosyaları"
        case "aftereffects-disk": "Gerekirse yeniden oluşturulur"
        case "adobe-media": "30 günden eski önizlemeler"
        default: nil
        }
    }
}

@MainActor
enum AppIcons {
    private static var known: [String: String?] = [:]
    static func path(_ bundleID: String?) -> String? {
        guard let bundleID else { return nil }
        if let hit = known[bundleID] { return hit }
        let path = locate(bundleID) ?? otherVersion(of: bundleID)
        known[bundleID] = path
        return path
    }

    private static func locate(_ bundleID: String) -> String? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)?.path
    }

    /// Adobe her sürüme ayrı kimlik verir (PremierePro.26, PremierePro.27).
    /// Eski sürümden kalan önbellek, yüklü sürümün simgesiyle görünsün.
    private static func otherVersion(of bundleID: String) -> String? {
        guard let dot = bundleID.lastIndex(of: "."), let version = Int(bundleID[bundleID.index(after: dot)...]), version < 1000
        else { return nil }
        let near = (max(version - 4, 1)...version + 8).reversed()
        return near.lazy.compactMap { locate("\(bundleID[..<dot]).\($0)") }.first
    }
}

extension View {
    @ViewBuilder func scrollBounceIfAvailable() -> some View {
        if #available(macOS 13.3, *) { scrollBounceBehavior(.basedOnSize) } else { self }
    }
}

// MARK: Onay

/// Onay pencerelerinin ortak düzeni: soru, olacakların dökümü, altta düğmeler.
struct SheetFrame<Content: View, Leading: View, Actions: View>: View {
    @ViewBuilder var content: Content
    @ViewBuilder var leading: Leading
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 0) {
            content.padding(.horizontal, 24).padding(.top, 24)
            HStack(spacing: 8) {
                leading
                Spacer(minLength: 8)
                actions
            }
            .padding(.horizontal, 24)
            .frame(height: Metric.bar)
            .background(Theme.bar)
            .overlay(alignment: .top) { Hairline() }
        }
        .frame(width: 540)
        .background(Theme.page)
    }
}

struct ConfirmSheet: View {
    @ObservedObject var model: CleanModel

    var body: some View {
        let open = model.openChosen
        SheetFrame {
            VStack(alignment: .leading, spacing: 0) {
                Text(isTrashOnly ? "Çöp Sepeti boşaltılsın mı?" : "\(atLeast)\(Format.size(model.chosenBytes)) temizlensin mi?")
                    .font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 16)
                if !isTrashOnly {
                    Hairline()
                    InfoRow(
                        "doc", "Geçici dosyalar silinir", "Programlar bu dosyaları gerektiğinde yeniden oluşturur.",
                        amount: Format.size(model.chosenItems.reduce(0) { $0 + $1.bytes }))
                }
                if model.willEmptyTrash {
                    Hairline()
                    InfoRow(
                        "trash", isTrashOnly ? "Kalıcı olarak silinir" : "Çöp Sepeti kalıcı olarak boşaltılır", trashText, amount: model.trashIsExact ? model.trashSize : nil, tint: Theme.warning
                    ) {
                        Button("Önce çöpe bak") {
                            NSWorkspace.shared.open(URL(fileURLWithPath: model.home + "/.Trash"))
                        }
                        .buttonStyle(LinkButtonStyle())
                        .padding(.top, 3)
                    }
                }
                if !open.isEmpty {
                    Hairline()
                    InfoRow(
                        "macwindow", "Açık programlar kapatılır",
                        "\(names(open)) şu an açık. Önce işini kaydet: tarayıcıdaki yarım yazılar ve gizli sekmeler kaybolabilir."
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 6)
        } leading: {
            Button("Vazgeç") { model.isConfirming = false }.buttonStyle(QuietButtonStyle()).keyboardShortcut(.cancelAction)
        } actions: {
            if open.isEmpty {
                Button(isTrashOnly ? "Çöpü boşalt" : "Temizle") { Task { await model.clean(closingApps: false) } }
                    .buttonStyle(PrimaryButtonStyle()).keyboardShortcut(enter)
            } else {
                Button("Açık kalsın, gerisini temizle") { Task { await model.clean(closingApps: false) } }
                    .buttonStyle(QuietButtonStyle())
                Button("Kapat ve temizle") { Task { await model.clean(closingApps: true) } }
                    .buttonStyle(PrimaryButtonStyle()).keyboardShortcut(enter)
            }
        }
    }

    private var isTrashOnly: Bool { model.chosenItems.isEmpty && model.willEmptyTrash }

    private var atLeast: String { model.willEmptyTrash && !model.trashIsExact ? "En az " : "" }

    /// Geri dönüşü olmayan ya da program kapatan iş, art arda Enter'a basınca başlamasın.
    private var enter: KeyboardShortcut? { model.willEmptyTrash || !model.openChosen.isEmpty ? nil : .defaultAction }

    private var trashText: String {
        let size = model.trashIsExact ? "" : ", \(model.trashSize)"
        let disks = model.otherDisks.isEmpty ? "" : " Takılı disklerin (\(ListFormatter.turkish(model.otherDisks))) çöpü de buna dahil."
        return "\(Format.count(model.trashCount)) öğe silinecek\(size). Bunlar geri gelmez.\(disks)"
    }

    private func names(_ items: [CleanItem]) -> String {
        var seen = Set<String>()
        let names = items.flatMap { CleanModel.closable($0).compactMap(\.localizedName) }.filter { seen.insert($0).inserted }
        return ListFormatter.turkish(names.isEmpty ? items.map(\.name) : names)
    }
}

extension ListFormatter {
    /// "Photoshop, Chrome ve Figma"
    static func turkish(_ names: [String]) -> String {
        guard names.count > 1, let last = names.last else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " ve " + last
    }
}

// MARK: Bitti

/// Temizlikten sonra hâlâ yer gerekiyorsa bakılacak öbür ekranlar.
private struct NextSteps: View {
    let onOpen: (Section) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Daha fazla yer gerekiyorsa").font(.textStrong).foregroundStyle(Theme.ink).padding(.bottom, 12)
                .accessibilityAddTraits(.isHeader)
            ForEach([Section.downloads, .big, .apps]) { section in
                Hairline()
                NextStepRow(section: section, hint: hint(section)) { onOpen(section) }
            }
            Hairline()
        }
    }

    private func hint(_ section: Section) -> String {
        switch section {
        case .downloads: "Eski kurulum dosyaları ve arşivler"
        case .big: "200 MB'tan büyük dosyalar"
        case .apps: "Kullanılmayan programlar"
        case .clean: ""
        }
    }
}

private struct NextStepRow: View {
    let section: Section
    let hint: String
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Metric.gap) {
                Image(systemName: section.symbol).font(.system(size: 16)).foregroundStyle(Theme.muted).frame(width: Metric.icon)
                VStack(alignment: .leading, spacing: 3) {
                    Text(section.title).font(.row).foregroundStyle(Theme.ink)
                    Text(hint.typeset).font(.small).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 20)
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isHovering ? Theme.ink : Theme.faint).frame(width: 12)
            }
            .frame(height: Metric.fileRow)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}

private struct DoneView: View {
    @ObservedObject var model: CleanModel
    let onOpen: (Section) -> Void

    var body: some View {
        let result = model.summary
        Page {
            Heading(
                title(result),
                result.wasStopped
                    ? (result.bytes > 0 ? "Temizlik yarıda durduruldu. Kalanlar yerinde duruyor." : "Temizlik durduruldu.")
                    : "Şu an \(Format.size(model.disk.free)) boş yerin var.",
                bytes: result.bytes > 0 ? result.bytes : nil, isAtLeast: result.isAtLeast, style: .hero)
        } content: {
            PageScroll {
                VStack(alignment: .leading, spacing: 0) {
                    DiskOverview(disk: model.disk, freed: freed(result)).padding(.bottom, 36)
                    ForEach(Array(notes(result).enumerated()), id: \.offset) { _, note in
                        Hairline()
                        InfoRow(note.symbol, note.title, note.text)
                    }
                    if !notes(result).isEmpty { Hairline().padding(.bottom, 36) }
                    NextSteps(onOpen: onOpen)
                }
                .padding(.horizontal, Metric.margin)
            }
        } bar: {
            ActionBar {
                Button("Tamam") { Task { await model.scan() } }
                    .buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction)
            }
        }
    }

    /// Silinen değil, diskte gerçekten açılan yer: macOS bir kısmını sonra açabilir, bir kısmı da takılı diskte açılmış olabilir.
    private func freed(_ result: CleanModel.Summary) -> Int64 {
        guard let before = result.freeBefore else { return 0 }
        return max(min(result.bytes, model.disk.free - before), 0)
    }

    private func title(_ result: CleanModel.Summary) -> String {
        if result.bytes > 0 { return "temizlendi" }
        switch result.trash {
        case .emptied: return "Çöp Sepeti boşaltıldı"
        case .failed: return "Çöp Sepeti tam boşalmadı"
        default: return "Hiçbir şey silinmedi"
        }
    }

    private func notes(_ result: CleanModel.Summary) -> [(symbol: String, title: String, text: String)] {
        var notes: [(symbol: String, title: String, text: String)] = []
        if result.isDelayed {
            notes.append((
                "clock", "Boş yer gecikmeli görünebilir",
                "Mac bu yeri çoğu zaman bir gün içinde kendiliğinden açar. Yedeklerine dokunulmadı, bir şey yapman gerekmiyor."
            ))
        }
        if !result.skipped.isEmpty {
            notes.append((
                "macwindow", "\(ListFormatter.turkish(result.skipped)) temizlenmedi",
                "Program ya da arka planda çalışan bir parçası açıktı. Programı kapat, “Tamam”a bas ve yeniden temizle. \(Format.size(result.skippedBytes)) daha açılır."
            ))
        }
        if !result.partly.isEmpty {
            notes.append((
                "info.circle", "Bazı dosyalar kaldı", "\(ListFormatter.turkish(result.partly)) için bazı dosyalar kullanımdaydı. Bir şey yapman gerekmiyor."
            ))
        }
        if result.trash == .failed {
            notes.append((
                "trash", result.bytes > 0 ? "Çöp Sepeti tam boşalmadı" : "Çöpte kalanlar var",
                "Kalanlara bakmak için ekranın altındaki çöp simgesine tıkla. Silmek için sağ tıkla ve “Çöpü Boşalt”a bas."
            ))
        }
        if result.trash == .changed {
            notes.append((
                "trash", "Çöp Sepeti boşaltılmadı",
                "Bu arada çöpe yeni bir şey girdi. Yanlışlıkla silinmesin diye çöpe dokunulmadı. “Tamam”a basıp yeniden deneyebilirsin."
            ))
        }
        if model.trash == .denied || model.trash == .needsPermission {
            notes.append((
                "trash", "Çöp Sepeti'ne dokunulmadı",
                "İzin verilmedi. “Tamam”a bas, sonra listede Çöp Sepeti'nin yanındaki düğmeyle izin ver."
            ))
        }
        return notes
    }
}
