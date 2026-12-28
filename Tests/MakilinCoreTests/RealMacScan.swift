import Foundation
import Testing

@testable import MakilinCore

/// Yalnızca elle çalıştırılır ve yalnızca okur:
///   MAKILIN_GERCEK_TARAMA=1 scripts/test.sh --filter RealMacScan
@Suite(.enabled(if: ProcessInfo.processInfo.environment["MAKILIN_GERCEK_TARAMA"] == "1"))
struct RealMacScan {
    @Test func scan() async {
        let tree = SafeTree(home: NSHomeDirectory())
        let start = Date()
        let items = await CacheScanner(tree: tree, hasFullAccess: false).scan()
        let running = RunningApps.current()
        for item in items {
            let open = running.contains(anyOf: item.owners) || item.databases.contains { RunningApps.isOpen(tree.home + "/\($0)") }
            print("\(Format.size(item.bytes))\t\(item.group.rawValue)\t\(item.name)\(open ? "  [açık]" : "")")
        }
        print("toplam", Format.size(items.reduce(0) { $0 + $1.bytes }), "süre", Date().timeIntervalSince(start))
    }
}
