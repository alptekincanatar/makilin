import Foundation

/// Kullanıcının onayladığı kalemleri siler. Taramada bulunan yolların dışına
/// çıkmaz ve her kalemden hemen önce programın kapalı olduğuna yeniden bakar.
public struct Cleaner: Sendable {
    public enum Verdict: Sendable, Equatable {
        case cleaned
        /// Program açık olduğu için hiç dokunulmadı.
        case skippedOpen
        /// Bir kısmı silinemedi.
        case partly
    }

    public struct Result: Sendable, Identifiable {
        public let item: CleanItem
        public let verdict: Verdict
        public let bytes: Int64
        public var id: String { item.id }
    }

    let tree: SafeTree
    let running: @Sendable () -> RunningApps
    let isOpen: @Sendable (String) -> Bool

    public init(
        tree: SafeTree, running: @escaping @Sendable () -> RunningApps = { RunningApps.current() },
        isOpen: @escaping @Sendable (String) -> Bool = RunningApps.isOpen
    ) {
        self.tree = tree
        self.running = running
        self.isOpen = isOpen
    }

    private func isBusy(_ item: CleanItem) -> Bool {
        Self.isBusy(item, tree: tree, running: running(), isOpen: isOpen)
    }

    /// Kalemin programı açık mı ya da dosyaları kullanımda mı?
    public static func isBusy(
        _ item: CleanItem, tree: SafeTree, running: RunningApps, isOpen: (String) -> Bool = RunningApps.isOpen
    ) -> Bool {
        if !item.owners.isEmpty, running.contains(anyOf: item.owners) { return true }
        return item.databases.contains { isOpen(tree.home + "/" + $0.description) }
    }

    public func clean(
        _ items: [CleanItem],
        isCancelled: @escaping @Sendable () -> Bool = { false },
        onStart: @Sendable (CleanItem) -> Void = { _ in },
        onBytes: @Sendable (Int64) -> Void = { _ in },
        onFinish: @Sendable (Result) -> Void = { _ in }
    ) -> [Result] {
        var results: [Result] = []
        for item in items {
            if isCancelled() { break }
            onStart(item)
            var outcome = SafeTree.Outcome()
            // Taramadan bu yana program açılmış olabilir; silmeden hemen önce bak.
            var blocked = isBusy(item)
            var lastLook = ContinuousClock.now
            // Büyük bir klasör silinirken program açılırsa hemen bırak.
            func shouldStop() -> Bool {
                if blocked || isCancelled() { return true }
                if !item.owners.isEmpty, lastLook.duration(to: .now) > .milliseconds(250) {
                    blocked = running().contains(anyOf: item.owners)
                    lastLook = .now
                }
                return blocked
            }
            for part in item.parts where !shouldStop() {
                outcome += tree.run(.delete, part.path, options: part.options, isCancelled: shouldStop, onBytes: onBytes)
                if !item.owners.isEmpty, running().contains(anyOf: item.owners) { blocked = true }
            }
            let verdict: Verdict =
                blocked && outcome.files == 0 ? .skippedOpen : (blocked || outcome.failed > 0 ? .partly : .cleaned)
            let result = Result(item: item, verdict: verdict, bytes: outcome.bytes)
            results.append(result)
            onFinish(result)
        }
        return results
    }
}
