import MakilinCore
import SwiftUI

struct FilesView: View {
    @ObservedObject var model: FilesModel
    /// Temizlik sürüyor.
    var isBlocked = false
    let onEmptyTrash: () -> Void

    var body: some View {
        Group {
            switch model.phase {
            case .intro: intro
            case .loading: loading
            case .ready: list
            }
        }
        .onAppear { model.loadIfNeeded() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshIfOld()
        }
    }

    private var isDownloads: Bool { model.source == .downloads }
    private var title: String { isDownloads ? "İndirilenler" : "Büyük dosyalar" }

    // MARK: İlk açılış

    private var intro: some View {
        IntroColumn(
            title: title,
            text: isDownloads
                ? "Dosyalar listelenir, seçtiklerin çöpe taşınır." : "200 MB'tan büyük dosyalar listelenir, seçtiklerin çöpe taşınır.",
            facts: [
                ("İzin", isDownloads
                    ? "Mac, İndirilenler klasörü için izin soracak. “İzin Ver”e (eski Mac'lerde “Tamam”a) bas."
                    : "Mac birkaç klasör için ayrı ayrı izin soracak. Hepsinde “İzin Ver”e (eski Mac'lerde “Tamam”a) bas."),
                ("Seçim", "Neyin gideceğini sen seçersin. Hiçbir dosya önceden seçili gelmez."),
                ("Geri alma", "Seçilenler hemen silinmez, Çöp Sepeti'ne taşınır. Yanlışlık olursa geri alırsın."),
            ],
            action: { model.start() }
        ) {
            EmptyView()
        }
    }

    private var loading: some View {
        Page {
            Heading(title, "Dosyalar aranıyor. Hiçbir şey silinmez.")
        } content: {
            VStack(spacing: 12) {
                ProgressView().controlSize(.small)
                Text(model.progressName.isEmpty ? "Taranıyor" : "\(model.progressName) taranıyor")
                    .font(.text).foregroundStyle(Theme.muted)
                // Her klasör için ayrı sorulduğundan süre klasör değişince yeniden başlar.
                PermissionHint().id(model.progressName)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } bar: {
            EmptyView()
        }
    }

    // MARK: Liste

    private var list: some View {
        Page {
            HStack(alignment: .top, spacing: 12) {
                Heading(
                    title,
                    isDownloads
                        ? "İşine yaramayanları seçip çöpe taşı. Yanlışlık olursa geri alabilirsin."
                        : "200 MB'tan büyük dosyaların. Seçmeden önce ne olduğuna bak.")
                Button { model.load() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(IconButtonStyle()).offset(x: IconButtonStyle.inset).help("Yenile").accessibilityLabel("Yenile")
            }
        } content: {
            VStack(spacing: 0) {
                if let notice = model.notice { NoticeBar(notice: notice, model: model, isBlocked: isBlocked, onEmptyTrash: onEmptyTrash) }
                if !model.listing.blocked.isEmpty { blocked }
                if model.listing.files.isEmpty {
                    if !model.listing.blocked.isEmpty {
                        EmptyMessage(
                            symbol: "lock", title: "Gösterilecek dosya yok",
                            text: "İzni kapalı klasörlere bakılamadı." + (model.listing.cloudCount > 0 ? " " + cloudText : ""))
                    } else if model.listing.cloudCount > 0 {
                        EmptyMessage(symbol: "icloud", title: "Gösterilecek dosya yok", text: cloudText)
                    } else {
                        EmptyMessage(
                            symbol: isDownloads ? "tray" : "doc", title: isDownloads ? "İndirilenler boş" : "Büyük dosya yok",
                            text: isDownloads ? "Bu klasörde dosya yok." : "200 MB'tan büyük bir dosya bulunamadı.")
                    }
                } else {
                    controls
                    ColumnHeader(inset: Metric.check + Metric.icon + Metric.gap * 2, date: "Son kullanım")
                    Hairline().padding(.horizontal, Metric.margin)
                    rows
                }
            }
        } bar: {
            if !model.listing.files.isEmpty { footer }
        }
    }

    private var cloudText: String {
        "\(Format.count(model.listing.cloudCount)) iCloud dosyası gösterilmiyor. Silinirse diğer cihazlardan da gider."
    }

    private var controls: some View {
        HStack(spacing: 8) {
            Segments(items: model.filters, selected: model.filter, title: \.title) { model.filter = $0 }
            Spacer()
            if !model.visible.isEmpty {
                Button(model.selection.count == model.visible.count ? "Seçimi kaldır" : "Hepsini seç") { model.toggleAll() }
                    .buttonStyle(QuietButtonStyle(compact: true))
            }
        }
        .padding(.horizontal, Metric.margin).padding(.bottom, 10)
    }

    private var rows: some View {
        let visible = model.visible
        return PageScroll {
            LazyVStack(spacing: 0) {
                ForEach(visible) { file in
                    FileRow(file: file, isOn: model.selection.contains(file.id), showsFolder: !isDownloads) {
                        model.toggle(file)
                    } onReveal: {
                        model.reveal(file)
                    }
                    Hairline().padding(.horizontal, Metric.margin)
                }
                if visible.isEmpty {
                    Text("Bu filtrede dosya yok.").font(.text).foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity).padding(.vertical, 48)
                }
            }
        }
    }

    private var footer: some View {
        ActionBar(title: footerTitle, detail: footerDetail) {
            Button(model.isMoving ? "Taşınıyor…" : "Çöpe taşı") { Task { await model.moveSelection() } }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(model.selected.isEmpty || model.isMoving || isBlocked)
        }
    }

    private var footerTitle: String {
        model.selected.isEmpty
            ? "Seçim yapılmadı" : "\(Format.size(model.selectedBytes)) seçili"
    }

    private var footerDetail: String {
        if isBlocked { return "Temizlik bitince taşıyabilirsin." }
        if !model.selected.isEmpty { return "\(Format.count(model.selected.count)) öğe. Yer, çöp boşalınca açılır." }
        return model.listing.cloudCount > 0 ? cloudText : "Çöpe taşınacakları işaretle."
    }

    private var blocked: some View {
        Banner(
            symbol: "lock",
            text: "\(ListFormatter.turkish(model.listing.blocked)) için izin kapalı. “Ayarları aç”a bas, Makilin'in altındaki klasörleri aç. Mac sorarsa “Çık ve Yeniden Aç”a bas, sormazsa Makilin'i kapatıp yeniden aç."
        ) {
            Button("Ayarları aç") { SystemSettings.open(.files) }.buttonStyle(QuietButtonStyle(compact: true))
        }
    }
}

private struct FileRow: View {
    let file: UserFile
    let isOn: Bool
    let showsFolder: Bool
    let onToggle: () -> Void
    let onReveal: () -> Void
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: Metric.gap) {
            Button(action: onToggle) {
                HStack(spacing: Metric.gap) {
                    CheckBox(isOn: isOn)
                    FileIcon(path: file.url.path)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(file.name).font(.row).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                        HStack(spacing: 3) {
                            // Uyarı hiç kısalmaz, yer yetmezse yanındaki ayrıntı kısalır.
                            if let warning {
                                HStack(spacing: 4) {
                                    Image(systemName: "exclamationmark.triangle").font(.system(size: 11))
                                    Text(warning).font(.system(size: 12, weight: .medium))
                                }
                                .foregroundStyle(Theme.warning).lineLimit(1).fixedSize()
                            }
                            Text(warning == nil ? kind : "· " + (showsFolder ? folder : kind)).font(.small).foregroundStyle(Theme.muted).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 20)
                    DateColumn(text: Format.ago(file.lastTouched))
                    RowEnd(amount: Format.size(file.bytes), trailingWidth: nil) { EmptyView() }
                }
                .frame(height: Metric.fileRow)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // Uzun adlar satırda kısalır; tamamı üzerine gelince okunur.
            .help("\(file.name)\n\(folder)")
            .accessibilityLabel([file.name, Format.size(file.bytes), kind, Format.ago(file.lastTouched), warning].compactMap(\.self).joined(separator: ", "))
            .accessibilityAddTraits(isOn ? .isSelected : [])
            Button(action: onReveal) { Image(systemName: "folder") }
                .buttonStyle(IconButtonStyle()).offset(x: IconButtonStyle.inset).help("Finder'da göster".typeset).accessibilityLabel("\(file.name) dosyasını Finder'da göster")
        }
        .padding(.horizontal, Metric.margin)
        .background(isHovering ? Theme.hover : .clear)
        .onHover { isHovering = $0 }
    }

    private var warning: String? {
        guard file.nearProject else { return nil }
        return file.kind == .folder ? "İçinde proje dosyası var" : "Bir projede kullanılıyor olabilir"
    }

    private var folder: String { file.url.deletingLastPathComponent().lastPathComponent.folderTitle }
    private var kind: String { showsFolder ? "\(file.kind.title) · \(folder)" : file.kind.title }
}

extension String {
    /// "Downloads" -> "İndirilenler"
    var folderTitle: String { FileFinder.folders.first { $0.name == self }?.title ?? self }
}

private struct NoticeBar: View {
    let notice: FilesModel.Notice
    @ObservedObject var model: FilesModel
    let isBlocked: Bool
    let onEmptyTrash: () -> Void

    var body: some View {
        Banner(symbol: "trash", text: notice.text) {
            if notice.canUndo {
                Button("Geri al") { Task { await model.undo() } }.buttonStyle(QuietButtonStyle(compact: true)).disabled(model.isMoving || isBlocked)
            }
            if notice.offersTrash {
                Button("Çöpü boşalt") { onEmptyTrash() }.buttonStyle(QuietButtonStyle(compact: true)).disabled(isBlocked)
            }
        }
    }
}
