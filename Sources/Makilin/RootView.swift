import MakilinCore
import SwiftUI

struct RootView: View {
    @ObservedObject var app: AppModel
    @ObservedObject private var clean: CleanModel

    init(app: AppModel) {
        self.app = app
        clean = app.clean
    }

    var body: some View {
        Group {
            if SelfInstaller.isNeeded {
                InstallView()
            } else if clean.phase == .welcome {
                WelcomeView(model: clean)
            } else {
                HStack(spacing: 0) {
                    Sidebar(app: app, clean: clean)
                    content.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .background(Theme.page)
        .ignoresSafeArea()
        .task { if clean.phase == .scanning, !SelfInstaller.isNeeded { await clean.scan() } }
    }

    @ViewBuilder private var content: some View {
        switch app.section {
        case .clean: CleanView(model: app.clean, onOpen: { app.section = $0 })
        case .downloads: FilesView(model: app.downloads, isBlocked: clean.isWorking, onEmptyTrash: app.goEmptyTrash).id("downloads")
        case .big: FilesView(model: app.big, isBlocked: clean.isWorking, onEmptyTrash: app.goEmptyTrash).id("big")
        case .apps: AppsView(model: app.apps, isBlocked: clean.isWorking, onEmptyTrash: app.goEmptyTrash)
        }
    }
}

private struct Sidebar: View {
    @ObservedObject var app: AppModel
    @ObservedObject var clean: CleanModel

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Makilin").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
                .padding(.leading, 8).padding(.bottom, 6)
            ForEach(Section.allCases) { section in
                SidebarButton(
                    section: section, isSelected: app.section == section, isBusy: section == .clean && clean.isWorking,
                    progress: section == .clean && clean.phase == .cleaning && clean.plannedBytes > 0 ? clean.fractionDone : nil
                ) { app.section = section }
            }
            Spacer(minLength: 16)
            DiskSummary(disk: disk, removable: app.section == .clean ? removable : 0)
                .animation(.easeOut(duration: 0.25), value: removable)
                .padding(.horizontal, 8)
        }
        .padding(.horizontal, 12)
        // Üstte pencere düğmelerinin yeri.
        .padding(.top, 52)
        // Son satır, işlem çubuğunun ikinci satırıyla aynı hizada.
        .padding(.bottom, 15)
        .frame(width: Metric.sidebar)
        .frame(maxHeight: .infinity)
        .background(Theme.sidebar)
        .overlay(alignment: .trailing) { Rectangle().fill(Theme.line).frame(width: 1).accessibilityHidden(true) }
    }

    /// Temizlik sürerken boş yer silinen kadar büyür.
    private var disk: DiskSpace {
        guard clean.phase == .cleaning else { return clean.disk }
        return DiskSpace(total: clean.disk.total, free: clean.disk.free + clean.cleanedBytes)
    }

    private var removable: Int64 {
        switch clean.phase {
        case .cleaning: max(clean.plannedBytes - clean.cleanedBytes, 0)
        // Taranırken henüz hiçbir şey seçili değildir.
        case .done, .welcome, .scanning: 0
        default: clean.chosenBytes
        }
    }
}

extension CleanModel {
    /// Temizliğin ne kadarı bitti, 0–1.
    var fractionDone: Double { plannedBytes > 0 ? min(Double(cleanedBytes) / Double(plannedBytes), 1) : 0 }
}

private struct SidebarButton: View {
    let section: Section
    let isSelected: Bool
    let isBusy: Bool
    let progress: Double?
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: section.symbol).font(.system(size: 14)).frame(width: 20)
                    .foregroundStyle(isSelected ? Theme.ink : Theme.muted)
                Text(section.title).font(.system(size: 13, weight: isSelected ? .semibold : .regular)).foregroundStyle(Theme.ink)
                Spacer(minLength: 0)
                if let progress {
                    Text(Format.percent(progress)).font(.small).monospacedDigit().foregroundStyle(Theme.muted)
                } else if isBusy {
                    ProgressView().controlSize(.mini)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 32)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isSelected ? Theme.selection : (isHovering ? Theme.selection.opacity(0.5) : .clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// İndirilen dosyanın içinden açıldığında önce kurulum yapılır; izinler ve
/// ayarlar kurulu kopyada kalsın diye.
struct InstallView: View {
    @State private var isWorking = false
    @State private var installed = SelfInstaller.installed

    /// Yönetici olmayan hesaplarda program kullanıcının kendi klasörüne kurulur.
    private var explanation: String {
        let isShared = (installed ?? SelfInstaller.folder).path.hasPrefix("/Applications")
        switch (installed == nil, isShared) {
        case (true, true): return "Uygulamalar klasörüne kopyalanır ve oradan açılır."
        case (true, false): return "Bu Mac'e kopyalanır ve oradan açılır."
        case (false, true): return "Bundan sonra Uygulamalar klasöründen açabilirsin."
        case (false, false): return "Bundan sonra açmak için sağ üstteki büyütece Makilin yaz."
        }
    }

    var body: some View {
        IntroColumn(
            title: installed == nil ? "Makilin'i bu Mac'e kur" : "Makilin zaten kurulu", text: explanation, showsIcon: true,
            facts: [
                ("Ne yapar", "Programların biriktirdiği geçici dosyaları bulur ve sen onaylayınca siler."),
                ("Ne kalır", "Fotoğrafların, belgelerin ve çalışmaların kendiliğinden silinmez."),
            ],
            button: installed != nil ? "Makilin'i aç" : (isWorking ? "Kuruluyor…" : "Kur"), isDisabled: isWorking
        ) {
            // Çift tıklama iki kez kurmasın. Başarılı olursa bu kopya zaten kapanır.
            guard !isWorking else { return }
            isWorking = true
            let retry: @MainActor () -> Void = { isWorking = false }
            if let installed { SelfInstaller.launch(installed, onFailure: retry) } else { SelfInstaller.install(onFailure: retry) }
        } extra: {
            EmptyView()
        }
    }
}
