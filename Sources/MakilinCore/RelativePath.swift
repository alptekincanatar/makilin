import Foundation

/// Ev klasörüne göre, parça parça doğrulanmış yol. "..", boş parça ya da
/// "/" içeren bir isimle bu tür oluşturulamaz.
public struct RelativePath: Hashable, Sendable, CustomStringConvertible {
    public let components: [String]

    public init?(_ components: [String]) {
        guard !components.isEmpty, components.allSatisfy(Self.isValidComponent) else { return nil }
        self.components = components
    }

    public init?(_ string: String) {
        self.init(string.split(separator: "/", omittingEmptySubsequences: false).map(String.init))
    }

    static func isValidComponent(_ part: String) -> Bool {
        !part.isEmpty && part != "." && part != ".." && !part.contains("/")
            && !part.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F }
    }

    public var description: String { components.joined(separator: "/") }

    public func isInside(_ other: RelativePath) -> Bool {
        components.count > other.components.count && Array(components.prefix(other.components.count)) == other.components
    }
}

enum Glob {
    /// Yalnızca `*` destekler, büyük/küçük harfe bakar.
    static func matches(_ name: String, _ pattern: String) -> Bool {
        let pieces = pattern.split(separator: "*", omittingEmptySubsequences: false).map(String.init)
        guard pieces.count > 1 else { return name == pattern }
        guard let first = pieces.first, let last = pieces.last,
            name.hasPrefix(first), name.count >= first.count + last.count, name.hasSuffix(last)
        else { return false }
        var rest = name.dropFirst(first.count).dropLast(last.count)
        for piece in pieces.dropFirst().dropLast() where !piece.isEmpty {
            guard let range = rest.range(of: piece) else { return false }
            rest = rest[range.upperBound...]
        }
        return true
    }
}
