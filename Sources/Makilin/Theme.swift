import AppKit
import MakilinCore
import SwiftUI
import UniformTypeIdentifiers

/// Grafit griler ve tek vurgu rengi. Vurgunun anlamı var: silinecek olan, işaretli
/// olan ve o işi başlatan düğme. Geri kalan her şey gridir.
enum Theme {
    /// Liste ve içerik zemini.
    static let page = dynamic(0xFFFFFF, 0x1D1E21)
    static let sidebar = dynamic(0xF4F4F5, 0x161719)
    /// Alttaki işlem çubuğu.
    static let bar = dynamic(0xFAFAFA, 0x222327)
    /// Düğme ve arama kutusu.
    static let control = dynamic(0xFFFFFF, 0x2E3035)
    /// Bitişik düğmelerde seçili olan.
    static let segment = dynamic(0xFFFFFF, 0x484B53)
    static let hover = dynamic(0xF5F5F6, 0x24262A)
    static let selection = dynamic(0xE4E5E8, 0x2F3136)
    static let ink = dynamic(0x1A1B1E, 0xEDEEF0)
    static let muted = dynamic(0x5F6269, 0xA4A7AF)
    /// Yalnızca ok ve boş kutu gibi yazı olmayan işaretler için.
    static let faint = dynamic(0x8E9199, 0x7A7E87)
    static let line = dynamic(0xE7E8EA, 0x2C2E32)
    static let edge = dynamic(0xD2D4D9, 0x41444B)
    /// Disk ve ilerleme çubuklarının boş kısmı.
    static let track = dynamic(0xE1E3E7, 0x363940)
    /// Disk çubuğunun dolu kısmı.
    static let neutral = dynamic(0xA9ACB4, 0x6C7079)
    /// İki görünümde de üstündeki beyaz yazı okunur.
    static let accent = dynamic(0x1C5BE5, 0x2F6BF0)
    static let accentPressed = dynamic(0x164CC4, 0x2459D2)
    static let accentText = dynamic(0x1C5BE5, 0x7FA6FF)
    static let warning = dynamic(0x8F4A00, 0xEBA35A)

    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(
            nsColor: NSColor(name: nil) { appearance in
                let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
                return NSColor(
                    srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                    blue: CGFloat(hex & 255) / 255, alpha: 1)
            })
    }
}

/// Bütün ekranların ortak ölçüleri. Üç listede de onay kutusu, simge ve boyut
/// aynı hizaya düşer.
enum Metric {
    static let margin: CGFloat = 36
    static let headerTop: CGFloat = 40
    static let sidebar: CGFloat = 208
    static let bar: CGFloat = 64
    static let row: CGFloat = 60
    static let fileRow: CGFloat = 52
    static let subrow: CGFloat = 38
    static let gap: CGFloat = 12
    static let check: CGFloat = 16
    static let icon: CGFloat = 28
    static let date: CGFloat = 104
    static let size: CGFloat = 72
    static let trailing: CGFloat = 28
}

extension Font {
    /// Sayfanın en önemli sayısı: "246".
    static let figure = Font.system(size: 48, weight: .semibold)
    static let row = Font.system(size: 13, weight: .medium)
    static let text = Font.system(size: 13)
    static let textStrong = Font.system(size: 13, weight: .semibold)
    static let small = Font.system(size: 12)
    static let tag = Font.system(size: 11, weight: .medium)
}

extension String {
    /// Kesme işaretini tipografik yapar ve kapanan tırnağı ekine bağlar. Bağlanmazsa
    /// “Tamam”a satır sonuna denk gelince "a" tek başına alt satıra düşer.
    var typeset: String {
        replacingOccurrences(of: #"(?<=[\p{L}\d])'(?=\p{L})"#, with: "’", options: .regularExpression)
            .replacingOccurrences(of: #"”(?=\p{L})"#, with: "”\u{2060}", options: .regularExpression)
    }
}

// MARK: Düğmeler

/// Ekrandaki tek ana iş. Her ekranda en fazla bir tane bulunur.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.textStrong)
            .lineLimit(1).fixedSize()
            .foregroundStyle(isEnabled ? .white : Theme.muted)
            .padding(.horizontal, 20)
            .frame(minWidth: 112, minHeight: 34)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isEnabled ? (isHovering || configuration.isPressed ? Theme.accentPressed : Theme.accent) : Theme.track)
            )
            .contentShape(Rectangle())
            .onHover { isHovering = $0 }
    }
}

struct QuietButtonStyle: ButtonStyle {
    var compact = false
    /// Küçük düğmede yazı ile kenar arasındaki boşluk.
    static let compactInset: CGFloat = 12
    /// Uzun listelerde her satırda bir düğme çerçevesi olmasın diye yalnızca yazı kalır.
    var isPlain = false
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 12 : 13, weight: .medium))
            .lineLimit(1).fixedSize()
            .foregroundStyle(isEnabled ? Theme.ink : (isPlain ? Theme.faint : Theme.muted))
            .padding(.horizontal, compact ? Self.compactInset : 16)
            .frame(minHeight: compact ? 28 : 34)
            .background(
                RoundedRectangle(cornerRadius: compact ? 6 : 7, style: .continuous)
                    .fill(isEnabled && (isHovering || configuration.isPressed) ? Theme.selection : (isPlain ? .clear : Theme.control))
            )
            .overlay(
                RoundedRectangle(cornerRadius: compact ? 6 : 7, style: .continuous).strokeBorder(isPlain ? .clear : Theme.edge, lineWidth: 1)
            )
            .contentShape(Rectangle())
            .onHover { isHovering = $0 }
    }
}

struct LinkButtonStyle: ButtonStyle {
    @State private var isHovering = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Theme.accentText)
            .underline(isHovering)
            .contentShape(Rectangle())
            .onHover { isHovering = $0 }
    }
}

/// Yalnızca simgeden oluşan küçük düğmeler: yenile, Finder'da göster.
struct IconButtonStyle: ButtonStyle {
    /// Simge ile düğmenin kenarı arasındaki boşluk; simgenin kendisi sayfa kenarına otursun diye düğme bu kadar kaydırılır.
    static let inset: CGFloat = 7
    @State private var isHovering = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(isHovering ? Theme.ink : Theme.muted)
            .frame(width: Metric.trailing, height: Metric.trailing)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isHovering || configuration.isPressed ? Theme.selection : .clear)
            )
            .contentShape(Rectangle())
            .onHover { isHovering = $0 }
    }
}

// MARK: Onay kutusu

/// Satırlardaki kutu. Karışık seçimde çizgi gösterir.
struct CheckBox: View {
    var isOn: Bool
    var isMixed = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let isFilled = isOn || isMixed
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(isFilled ? (isEnabled ? Theme.accent : Theme.neutral) : Theme.control)
            .overlay {
                if isFilled {
                    Image(systemName: isMixed ? "minus" : "checkmark")
                        .font(.system(size: 9.5, weight: .bold)).foregroundStyle(.white)
                } else {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(isEnabled ? Theme.faint : Theme.edge, lineWidth: 1)
                }
            }
            .frame(width: Metric.check, height: Metric.check)
    }
}

/// Kutunun kendisi küçük, tıklanan alan satır boyunca geniştir. Ekran okuyucu
/// sistemin kendi onay kutusunu görür.
struct CheckBoxStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            CheckBox(isOn: configuration.isOn, isMixed: configuration.isMixed)
                .padding(8)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(-8)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.checkbox)
        }
    }
}

// MARK: Sütunlar

/// Bütün listelerin sağ ucu: boyut ve son sütun.
struct RowEnd<Trailing: View>: View {
    let amount: String
    var isStrong = false
    var isMuted = false
    /// Son sütun boş olsa da yeri durur, yoksa boyutlar satırdan satıra kayar.
    var trailingWidth: CGFloat? = Metric.trailing
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: Metric.gap) {
            Text(amount).font(isStrong ? .textStrong : .text).monospacedDigit()
                .foregroundStyle(isMuted ? Theme.muted : Theme.ink)
                .lineLimit(1).fixedSize()
                .frame(width: Metric.size, alignment: .trailing)
            if let trailingWidth {
                ZStack(alignment: .trailing) {
                    Color.clear.frame(width: trailingWidth, height: 1)
                    trailing
                }
            }
        }
    }
}

/// Dosya ve program listelerinin sütun adları.
struct ColumnHeader: View {
    /// Adların başladığı yer.
    let inset: CGFloat
    let date: String
    var trailingWidth: CGFloat = Metric.trailing

    var body: some View {
        HStack(spacing: Metric.gap) {
            Text("Ad").padding(.leading, inset)
            Spacer(minLength: 0)
            Text(date).frame(width: Metric.date, alignment: .leading)
            Text("Boyut").frame(width: Metric.size, alignment: .trailing)
            Color.clear.frame(width: trailingWidth, height: 1)
        }
        .font(.tag).foregroundStyle(Theme.muted)
        .frame(height: 28)
        .padding(.horizontal, Metric.margin)
        .accessibilityHidden(true)
    }
}

/// "5 ay önce", "Bugün"
struct DateColumn: View {
    let text: String
    /// Sütun adını görmeyen ekran okuyucu için tam cümle.
    var spoken: String?

    var body: some View {
        Text(text.prefix(1).uppercased(with: Locale(identifier: "tr")) + text.dropFirst())
            .font(.text).foregroundStyle(Theme.muted).lineLimit(1)
            .frame(width: Metric.date, alignment: .leading)
            .accessibilityLabel(spoken ?? text)
    }
}

// MARK: Sayfa düzeni

/// Sayfa başlığı. `bytes` verilirse sayı öne çıkar: "246 GB temizlenebilir".
struct Heading: View {
    enum Style { case page, hero, intro }

    let title: String
    let text: String
    var bytes: Int64?
    /// Sayının tamamı bilinmiyorsa önüne "En az" yazılır.
    var isAtLeast = false
    /// Sayı sürekli değişiyorsa yazı titremesin diye rakamlar eşit genişlikte olur.
    var isLive = false
    var style: Style = .page

    init(_ title: String, _ text: String, bytes: Int64? = nil, isAtLeast: Bool = false, isLive: Bool = false, style: Style = .page) {
        self.title = title
        self.text = text
        self.bytes = bytes
        self.isAtLeast = isAtLeast
        self.isLive = isLive
        self.style = style
    }

    var body: some View {
        VStack(alignment: .leading, spacing: style == .page ? 6 : 8) {
            Group {
                if let bytes {
                    // Büyük rakamların solundaki boşluk kadar geri çekilir ki yazıyla aynı hizada dursun.
                    figure(bytes).padding(.leading, isAtLeast ? 0 : -1)
                } else {
                    Text(title.typeset).font(.system(size: size, weight: .semibold)).tracking(style == .page ? -0.2 : -0.7)
                }
            }
            .foregroundStyle(Theme.ink)
            .fixedSize(horizontal: false, vertical: true)
            // Sayılı ve sayısız başlıklarda altındaki her şey aynı yerde kalır.
            .frame(minHeight: style == .hero ? 58 : nil, alignment: .bottomLeading)
            .accessibilityAddTraits(.isHeader)
            Text(text.typeset).font(.text).foregroundStyle(Theme.muted).lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var size: CGFloat {
        switch style {
        case .page: 24
        case .hero: 32
        case .intro: 38
        }
    }

    private func figure(_ bytes: Int64) -> Text {
        let parts = Format.sizeParts(bytes)
        let small = Font.system(size: 20)
        return Text(isAtLeast ? "En az  " : "").font(small).foregroundColor(Theme.muted)
            + Text(parts.value).font(isLive ? .figure.monospacedDigit() : .figure).tracking(-1.4)
            + Text("  \(parts.unit) \(title)").font(small).foregroundColor(Theme.muted)
    }
}

/// Başlık üstte, işlem çubuğu altta sabit durur; arada yalnızca içerik değişir.
struct Page<Header: View, Content: View, Bar: View>: View {
    @ViewBuilder var header: Header
    @ViewBuilder var content: Content
    @ViewBuilder var bar: Bar

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, Metric.margin)
                .padding(.top, Metric.headerTop)
                .padding(.bottom, 24)
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            bar
        }
        .background(Theme.page)
    }
}

/// Sayfanın kayan bölümü. Fare takılıyken görünen kalın kaydırma çubuğu içeriği
/// daraltmasın diye genişlik dışarıdan verilir; çubuk kenar boşluğuna oturur.
struct PageScroll<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        GeometryReader { box in
            ScrollView {
                // En küçük genişlik verilmezse kaydırma alanı pencereden taşar, kalın çubuk dışarıda kalır.
                content.padding(.bottom, 20).frame(width: box.size.width).frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceIfAvailable()
        }
    }
}

/// İlk açılış ekranları: ne olacağı ve tek düğme, ortada tek sütun.
struct IntroColumn<Extra: View>: View {
    let title: String
    let text: String
    var showsIcon = false
    let facts: [(name: String, text: String)]
    var button = "Başla"
    var isDisabled = false
    let action: () -> Void
    @ViewBuilder var extra: Extra

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsIcon {
                Image(nsImage: NSApp.applicationIconImage).resizable().interpolation(.high).frame(width: 64, height: 64)
                    // Simgenin çevresindeki boş pay kadar sola alınır.
                    .padding(.leading, -6).padding(.bottom, 16)
                    .accessibilityHidden(true)
            }
            Heading(title, text, style: .intro).padding(.bottom, 28)
            extra
            Hairline()
            ForEach(facts, id: \.name) { fact in
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    Text(fact.name).font(.textStrong).foregroundStyle(Theme.ink).frame(width: 88, alignment: .leading)
                    Text(fact.text.typeset).font(.text).foregroundStyle(Theme.muted).lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 13)
                .accessibilityElement(children: .combine)
                Hairline()
            }
            Button(button.typeset, action: action)
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(isDisabled)
                .padding(.top, 28)
        }
        .frame(width: 584)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.page)
    }
}

/// Seçilenlerin toplamı solda, ekrandaki tek ana iş sağda.
struct ActionBar<Actions: View>: View {
    var title = ""
    var detail = ""
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                if !title.isEmpty { Text(title.typeset).font(.textStrong).monospacedDigit().foregroundStyle(Theme.ink) }
                if !detail.isEmpty { Text(detail.typeset).font(.small).monospacedDigit().foregroundStyle(Theme.muted) }
            }
            .lineLimit(1)
            Spacer(minLength: 16)
            actions
        }
        .padding(.horizontal, Metric.margin)
        .frame(height: Metric.bar)
        .background(Theme.bar)
        .overlay(alignment: .top) { Hairline() }
    }
}

struct Hairline: View {
    var body: some View { Rectangle().fill(Theme.line).frame(height: 1).accessibilityHidden(true) }
}

/// Simge, kısa başlık ve açıklama. Kapanma, onay ve sonuç ekranlarında kullanılır.
struct InfoRow<Extra: View>: View {
    let symbol: String
    let title: String
    let text: String
    var amount: String?
    var tint = Theme.muted
    @ViewBuilder var extra: Extra

    init(
        _ symbol: String, _ title: String, _ text: String, amount: String? = nil, tint: Color = Theme.muted,
        @ViewBuilder extra: () -> Extra = { EmptyView() }
    ) {
        self.symbol = symbol
        self.title = title
        self.text = text
        self.amount = amount
        self.tint = tint
        self.extra = extra()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Metric.gap) {
            // Simgelerin boyu farklıdır; satırın yüksekliğini değiştirmesinler diye tek satırlık yerin üstüne çizilir.
            Text(" ").font(.textStrong).frame(width: Metric.icon)
                .overlay { Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(tint).fixedSize() }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: Metric.gap) {
                    Text(title.typeset).font(.textStrong).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                    if let amount {
                        Spacer(minLength: 0)
                        Text(amount).font(.textStrong.monospacedDigit()).foregroundStyle(Theme.ink)
                    }
                }
                Text(text.typeset).font(.text).foregroundStyle(Theme.muted).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                extra
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 14)
    }
}

/// Listede gösterecek bir şey olmadığında.
struct EmptyMessage: View {
    let symbol: String
    let title: String
    let text: String

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 24)).foregroundStyle(Theme.faint)
                .padding(.bottom, 6).accessibilityHidden(true)
            Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.ink)
            Text(text.typeset).font(.text).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                .frame(maxWidth: 380)
        }
        .padding(Metric.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Liste üstündeki bildirim ve izin satırı.
struct Banner<Actions: View>: View {
    let symbol: String
    let text: String
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(Theme.muted)
                .frame(width: 16).padding(.trailing, 2).accessibilityHidden(true)
            Text(text.typeset).font(.text).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            actions
        }
        .padding(.leading, 12).padding(.trailing, 8).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.hover))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
        .padding(.horizontal, Metric.margin).padding(.bottom, 16)
    }
}

/// Listenin sırasını ya da süzgecini seçen bitişik düğmeler.
struct Segments<Item: Identifiable & Equatable>: View {
    let items: [Item]
    let selected: Item
    let title: (Item) -> String
    let onSelect: (Item) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items) { item in
                let isOn = item == selected
                Button { onSelect(item) } label: {
                    Text(title(item)).font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isOn ? Theme.ink : Theme.muted)
                        .lineLimit(1).fixedSize()
                        .padding(.horizontal, 12).frame(height: 24)
                        .background {
                            if isOn {
                                RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Theme.segment)
                                    .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Theme.edge.opacity(0.7), lineWidth: 1))
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.track))
    }
}

/// Tarama uzarsa çıkar: macOS'un izin penceresi başka bir pencerenin arkasında
/// kalmış ya da gözden kaçmış olabilir, tarama cevap gelene dek bekler.
struct PermissionHint: View {
    var delay = 6.0
    @State private var isVisible = false

    var body: some View {
        Text("Mac izin sorduysa açılan pencerede “İzin Ver”e (eski Mac'lerde “Tamam”a) bas.".typeset)
            .font(.text).foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
            .opacity(isVisible ? 1 : 0)
            .accessibilityHidden(!isVisible)
            .task {
                try? await Task.sleep(for: .seconds(delay))
                if !Task.isCancelled { withAnimation { isVisible = true } }
            }
    }
}

/// Program ya da dosya simgesi. Simgesi bulunamayan kalemlerde düz belge işareti çıkar.
struct FileIcon: View {
    let path: String?
    var size: CGFloat = Metric.icon

    var body: some View {
        Group {
            if let path {
                Image(nsImage: Self.image(path)).resizable().interpolation(.high)
            } else {
                Image(systemName: "doc").font(.system(size: size * 0.62)).foregroundStyle(Theme.muted)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    /// Dosya yerinde yoksa (az önce taşındıysa) simge uzantısından bulunur.
    private static func image(_ path: String) -> NSImage {
        if FileManager.default.fileExists(atPath: path) { return NSWorkspace.shared.icon(forFile: path) }
        let suffix = (path as NSString).pathExtension
        return NSWorkspace.shared.icon(for: suffix.isEmpty ? .folder : UTType(filenameExtension: suffix) ?? .data)
    }
}
