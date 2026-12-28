import Darwin
import Foundation

public struct DiskSpace: Sendable, Equatable {
    public let total: Int64
    /// Şu an gerçekten boş olan yer. Finder daha büyük bir sayı gösterebilir,
    /// çünkü macOS'un "gerekirse silerim" dediği alanı da boş sayar.
    public let free: Int64

    public init(total: Int64, free: Int64) {
        self.total = total
        self.free = max(0, min(free, total))
    }

    public var used: Int64 { total - free }
    public var usedFraction: Double { total > 0 ? Double(used) / Double(total) : 0 }

    public static func current(path: String) -> DiskSpace? {
        var info = statfs()
        guard statfs(path, &info) == 0 else { return nil }
        let block = Int64(info.f_bsize)
        return DiskSpace(total: Int64(info.f_blocks) * block, free: Int64(info.f_bavail) * block)
    }
}
