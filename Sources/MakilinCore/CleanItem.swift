import Foundation

public enum CleanGroup: String, CaseIterable, Sendable, Identifiable {
    case design, browsers, apps, logs, trash
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .design: "Tasarım ve video programları"
        case .browsers: "İnternet tarayıcıları"
        case .apps: "Diğer programlar"
        case .logs: "Eski kayıt dosyaları"
        case .trash: "Çöp Sepeti"
        }
    }
}

/// Silinecek tek bir yer: doğrulanmış yol ve ona özel sınırlar.
public struct CleanPart: Sendable {
    public let path: RelativePath
    public let options: SafeTree.Options
}

/// Ekranda bir satır: "Photoshop, 154 GB".
public struct CleanItem: Identifiable, Sendable {
    public let id: String
    public let group: CleanGroup
    public let name: String
    /// Bunlardan biri açıksa bu satır temizlenmez.
    public let owners: [String]
    /// Simge göstermek için programın kimliği.
    public let bundleID: String?
    public let parts: [CleanPart]
    public let bytes: Int64
    public let files: Int

    /// Açık olup olmadığına bakılacak veritabanları.
    var databases: [RelativePath] {
        parts.map(\.path).filter { $0.components.last == "Cache.db" }
    }

    public init(
        id: String, group: CleanGroup, name: String, owners: [String], bundleID: String?,
        parts: [CleanPart], bytes: Int64, files: Int
    ) {
        self.id = id
        self.group = group
        self.name = name
        self.owners = owners
        self.bundleID = bundleID
        self.parts = parts
        self.bytes = bytes
        self.files = files
    }
}
