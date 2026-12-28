import Foundation

/// Mac'in dili ne olursa olsun Türkçe yazan biçimlendiriciler.
public enum Format {
    private static let turkish = Locale(identifier: "tr_TR")

    /// Finder gibi 1 GB = 1.000.000.000 bayt.
    public static func size(_ bytes: Int64) -> String {
        let (value, unit) = sizeParts(bytes)
        return "\(value) \(unit)"
    }

    public static func sizeParts(_ bytes: Int64) -> (value: String, unit: String) {
        let units = ["KB", "MB", "GB", "TB"]
        var value = Double(max(bytes, 0)) / 1000
        var index = 0
        while index < units.count - 1, value >= 999.5 {
            value /= 1000
            index += 1
        }
        let digits = index >= 2 && value < 99.95 ? 1 : 0
        let text = value.formatted(.number.precision(.fractionLength(0...digits)).locale(turkish))
        return (text, units[index])
    }

    public static func percent(_ fraction: Double) -> String {
        "%\(Int((min(max(fraction, 0), 1) * 100).rounded()))"
    }

    public static func count(_ number: Int) -> String {
        number.formatted(.number.locale(turkish))
    }

    /// "bugün", "3 gün önce", "2 ay önce", "1 yıl önce"
    public static func ago(_ date: Date, now: Date = Date()) -> String {
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case ..<1: return "bugün"
        case 1: return "dün"
        case 2..<30: return "\(days) gün önce"
        // 360. günden sonra "12 ay önce" çıkmasın.
        case 30..<365: return "\(min(days / 30, 11)) ay önce"
        default: return "\(days / 365) yıl önce"
        }
    }
}
