import MakilinCore
import SwiftUI

/// Diskin tamamını tek çubukta gösterir: dolu kısım gri, silinecek ya da az önce
/// açılan kısım vurgu rengi, boş yer açık.
struct DiskBar: View {
    let disk: DiskSpace
    /// Vurgu rengiyle ayrılan kısım; doluluğun sonunda durur.
    var marked: Int64 = 0
    var height: CGFloat = 6

    private struct Part: Identifiable {
        let id: Int
        let color: Color
        let bytes: Int64
    }

    var body: some View {
        let marked = min(max(marked, 0), disk.used)
        let parts = [
            Part(id: 0, color: Theme.neutral, bytes: disk.used - marked), Part(id: 1, color: Theme.accent, bytes: marked),
            Part(id: 2, color: Theme.track, bytes: disk.free),
        ].filter { $0.bytes > 0 }
        GeometryReader { box in
            let widths = Self.widths(parts.map(\.bytes), in: box.size.width - CGFloat(max(parts.count - 1, 0)) * 2)
            HStack(spacing: 2) {
                ForEach(Array(zip(parts, widths)), id: \.0.id) { part, width in
                    Rectangle().fill(part.color).frame(width: width)
                }
            }
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: min(height / 2, 4), style: .continuous))
        .accessibilityHidden(true)
    }

    /// Çok küçük kısım da görünür kalır; payı en geniş kısımdan alınır.
    private static func widths(_ bytes: [Int64], in space: CGFloat) -> [CGFloat] {
        let sum = CGFloat(bytes.reduce(0, +))
        var widths = bytes.map { max(space * CGFloat($0) / sum, 4) }
        guard let widest = widths.indices.max(by: { widths[$0] < widths[$1] }) else { return [] }
        widths[widest] = max(widths[widest] - (widths.reduce(0, +) - space), 0)
        return widths
    }
}

/// Çubuktaki rengin ne olduğunu söyleyen küçük kare.
private struct Swatch: View {
    let color: Color

    var body: some View {
        RoundedRectangle(cornerRadius: 2, style: .continuous).fill(color).frame(width: 8, height: 8)
    }
}

/// Kenar çubuğunun altındaki disk özeti.
struct DiskSummary: View {
    let disk: DiskSpace
    /// Temizlenince açılacak yer. Yalnızca Temizlik ekranında gösterilir.
    let removable: Int64

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Disk").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.ink)
                Spacer()
                Text(Format.size(disk.total)).font(.small).monospacedDigit().foregroundStyle(Theme.muted)
            }
            DiskBar(disk: disk, marked: removable)
            VStack(spacing: 6) {
                if removable > 0 { row(Theme.accent, "Temizlenecek", removable) }
                row(Theme.neutral, removable > 0 ? "Kalacak" : "Dolu", max(disk.used - removable, 0))
                row(Theme.track, "Boş", disk.free)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "Diskin \(Format.percent(disk.usedFraction)) dolu. \(Format.size(disk.free)) boş\(removable > 0 ? ", \(Format.size(removable)) temizlenebilir" : "").")
    }

    private func row(_ color: Color, _ title: String, _ bytes: Int64) -> some View {
        HStack(spacing: 8) {
            Swatch(color: color)
            Text(title).foregroundStyle(Theme.muted)
            Spacer(minLength: 4)
            Text(Format.size(bytes)).monospacedDigit().foregroundStyle(Theme.ink)
        }
        .font(.small)
    }
}

/// Sayfa genişliğinde disk çubuğu ve altında açıklaması. Temizlikten sonra az önce
/// açılan yer ayrı renkte görünür.
struct DiskOverview: View {
    let disk: DiskSpace
    /// Diskte az önce açılan yer.
    var freed: Int64 = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            DiskBar(disk: DiskSpace(total: disk.total, free: disk.free - freed), marked: freed, height: 12)
            HStack(spacing: 20) {
                item(Theme.neutral, "Dolu", disk.used)
                if freed > 0 { item(Theme.accent, "Az önce açılan", freed) }
                item(Theme.track, freed > 0 ? "Önceden boş" : "Boş", disk.free - freed)
                Spacer(minLength: 0)
                Text("Toplam \(Format.size(disk.total))").foregroundStyle(Theme.muted)
            }
            .font(.small).monospacedDigit().lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }

    private func item(_ color: Color, _ title: String, _ bytes: Int64) -> some View {
        HStack(spacing: 6) {
            Swatch(color: color)
            Text(title).foregroundStyle(Theme.muted)
            Text(Format.size(bytes)).foregroundStyle(Theme.ink)
        }
    }
}
