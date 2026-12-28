import Darwin
import Foundation

/// Kullanıcının tek tek seçtiği dosyaları Çöp Sepeti'na taşır. Kalıcı silme
/// bu tipte hiç yoktur: taşıma başarısız olursa dosya yerinde kalır.
public struct TrashMover: Sendable {
    public struct Moved: Sendable {
        public let original: URL
        public let inTrash: URL
        public let bytes: Int64
        let device: dev_t
        let inode: ino_t
        var folderState: UserFile.FolderState?
    }

    public enum PutBack: Sendable, Equatable {
        case restored
        /// Yerine kondu ama çöpteyken içinden bir şeyler silinmişti.
        case incomplete
        case failed
    }

    public enum Failure: Error, Sendable, Equatable {
        /// Listelendikten sonra değişmiş.
        case changed
        /// Artık yerinde yok.
        case missing
        /// İzin verilen klasörlerin dışında.
        case notAllowed
        case refused(String)
    }

    let home: String

    public init(home: String) { self.home = SafeTree(home: home).home }

    public func moveToTrash(_ file: UserFile) throws(Failure) -> Moved {
        try check(file)
        var moved = try Self.trash(file.url, bytes: file.bytes)
        moved.folderState = file.folderState
        return moved
    }

    /// Geri al: yalnızca eski yeri boşsa ve çöpteki hâlâ aynı dosyaysa taşır.
    public static func putBack(_ moved: Moved) -> PutBack {
        var info = stat()
        guard lstat(moved.inTrash.path, &info) == 0, info.st_ino == moved.inode, info.st_dev == moved.device else { return .failed }
        guard lstat(moved.original.path, &info) != 0, errno == ENOENT else { return .failed }
        guard (try? FileManager.default.moveItem(at: moved.inTrash, to: moved.original)) != nil else { return .failed }
        guard let before = moved.folderState else { return .restored }
        guard let now = FileFinder.folderState(moved.original.path), now.count >= before.count, now.bytes >= before.bytes
        else { return .incomplete }
        return .restored
    }

    /// Listelenen öğe hâlâ aynı öğe mi ve taşınmasına izin var mı?
    func check(_ file: UserFile) throws(Failure) {
        let url = file.url, path = url.path
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).dropFirst()
        guard path.hasPrefix("/"), parts.allSatisfy({ RelativePath.isValidComponent(String($0)) }) else { throw .notAllowed }
        // Üst klasör gerçekten göründüğü yerde mi (araya bağ girmemiş mi)?
        let parent = url.deletingLastPathComponent().path
        guard let real = realpath(parent, nil) else { throw .missing }
        defer { free(real) }
        guard String(cString: real) == parent else { throw .notAllowed }
        // İzinli altı klasörden birinin içinde; klasörün kendisi değil.
        guard FileFinder.folders.contains(where: { path.hasPrefix("\(home)/\($0.name)/") }) else { throw .notAllowed }
        guard let now = FileIdentity.read(path) else { throw .missing }
        guard let state = file.folderState else {
            guard now.identity == file.identity else { throw .changed }
            return
        }
        // Klasöre Finder'da bakmak bile tarihini değiştirir. Bu yüzden tarihine değil
        // içindekilere bakılır: sonradan bir iş kaydedilmiş olabilir.
        guard now.identity.inode == file.identity.inode, now.identity.device == file.identity.device,
            FileFinder.folderState(path) == state
        else { throw .changed }
    }

    static func trash(_ url: URL, bytes: Int64) throws(Failure) -> Moved {
        guard let info = FileIdentity.read(url.path)?.info else { throw .missing }
        var result: NSURL?
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: &result)
        } catch {
            throw .refused(error.localizedDescription)
        }
        guard let target = result as URL?, FileIdentity.read(url.path) == nil else { throw .refused("Dosya yerinde kaldı.") }
        return Moved(original: url, inTrash: target, bytes: bytes, device: info.st_dev, inode: info.st_ino)
    }
}
