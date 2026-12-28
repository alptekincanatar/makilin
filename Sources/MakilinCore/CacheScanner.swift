import AppKit
import Foundation

/// Temizlenebilecek her şeyi bulur ve ölçer. Hiçbir şeyi değiştirmez.
public struct CacheScanner: Sendable {
    /// Bundan küçük kalemler listeyi kalabalıklaştırmasın.
    static let minimumBytes: Int64 = 1_000_000

    let tree: SafeTree
    let hasFullAccess: Bool
    let appName: @Sendable (String) -> String?

    public init(
        tree: SafeTree, hasFullAccess: Bool,
        appName: @escaping @Sendable (String) -> String? = CacheScanner.installedAppName
    ) {
        self.tree = tree
        self.hasFullAccess = hasFullAccess
        self.appName = appName
    }

    /// Bulunan kalemleri büyükten küçüğe döndürür; her biri bulundukça
    /// `onFound` çağrılır.
    public func scan(onFound: @escaping @Sendable (CleanItem) -> Void = { _ in }) async -> [CleanItem] {
        let entries = allEntries()
        let limit = max(2, min(ProcessInfo.processInfo.activeProcessorCount - 2, 8))
        var items: [CleanItem] = []
        await withTaskGroup(of: CleanItem?.self) { group in
            var pending = entries.makeIterator()
            for _ in 0..<limit {
                guard let entry = pending.next() else { break }
                group.addTask { measure(entry) }
            }
            while let result = await group.next() {
                if let item = result {
                    items.append(item)
                    onFound(item)
                }
                if !Task.isCancelled, let entry = pending.next() { group.addTask { measure(entry) } }
            }
        }
        return items.sorted { $0.bytes == $1.bytes ? $0.name < $1.name : $0.bytes > $1.bytes }
    }

    func allEntries() -> [Catalog.Entry] {
        var entries = Catalog.entries.filter { hasFullAccess || !$0.needsFullAccess }
        let named = Set(entries.compactMap { $0.group == .browsers ? $0.bundleID?.lowercased() : nil })

        func addGeneric(_ id: String, base: String) {
            guard !named.contains(id.lowercased()), let entry = Catalog.generic(bundleID: id, base: base) else { return }
            // Figma gibi elle yazılmış bir kaydı varsa oraya eklenir, yeni satır açılmaz.
            if let index = entries.firstIndex(where: { $0.bundleID?.lowercased() == id.lowercased() && $0.owners.count == 1 }) {
                entries[index] = entries[index].adding(entry.places)
            } else {
                entries.append(entry.named(appName(id) ?? Self.readableName(id)))
            }
        }

        for path in tree.expand("Library/Caches/*") {
            if let id = path.components.last { addGeneric(id, base: path.description) }
        }
        return entries
    }

    private func measure(_ entry: Catalog.Entry) -> CleanItem? {
        var parts: [CleanPart] = []
        var total = SafeTree.Outcome()
        var seen = Set<RelativePath>()
        for place in entry.places {
            for path in tree.expand(place.pattern) where seen.insert(path).inserted {
                if Task.isCancelled { return nil }
                let outcome = tree.run(.measure, path, options: place.options, isCancelled: { Task.isCancelled })
                guard outcome.files > 0 else { continue }
                total += outcome
                parts.append(CleanPart(path: path, options: place.options))
            }
        }
        guard total.bytes >= Self.minimumBytes else { return nil }
        return CleanItem(
            id: entry.id, group: entry.group, name: entry.name, owners: entry.owners, bundleID: entry.bundleID,
            parts: parts, bytes: total.bytes, files: total.files)
    }

    // MARK: İsimler

    public static let installedAppName: @Sendable (String) -> String? = { id in
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        let name = url.deletingPathExtension().lastPathComponent
        return name.unicodeScalars.filter { !$0.properties.isDefaultIgnorableCodePoint }.map(String.init).joined()
    }

    /// "com.google.GeminiMacOS" -> "GeminiMacOS"
    static func readableName(_ id: String) -> String {
        let known = [
            "com.adobe.premierepro": "Adobe Premiere Pro", "com.adobe.aftereffects": "Adobe After Effects",
            "com.adobe.ame.application": "Adobe Media Encoder", "com.adobe.lightroom": "Adobe Lightroom",
            "com.adobe.photoshop": "Adobe Photoshop", "com.adobe.indesign": "Adobe InDesign",
            "com.adobe.illustrator": "Adobe Illustrator", "com.adobe.bridge": "Adobe Bridge",
        ]
        if let match = known.first(where: { id.lowercased().hasPrefix($0.key) }) { return match.value }
        let generic: Set<String> = ["mac", "macos", "app", "desktop", "client", "helper"]
        let parts = id.split(separator: ".").map(String.init)
        let last = parts.last(where: { !generic.contains($0.lowercased()) && Int($0) == nil }) ?? id
        return last.prefix(1).uppercased(with: Protection.posix) + last.dropFirst()
    }
}

extension Catalog.Entry {
    func adding(_ more: [Catalog.Place]) -> Self {
        .init(id: id, group: group, name: name, owners: owners, bundleID: bundleID, places: places + more, needsFullAccess: needsFullAccess)
    }

    func named(_ name: String) -> Self {
        .init(id: id, group: group, name: name, owners: owners, bundleID: bundleID, places: places, needsFullAccess: needsFullAccess)
    }
}
