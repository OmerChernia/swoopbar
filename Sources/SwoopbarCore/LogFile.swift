import Foundation

/// A text file that keeps only its newer part, and that only its owner can read.
public final class LogFile {
    private let file: URL, limit: Int
    private var isReady = false
    public init(_ file: URL, limit: Int) { self.file = file; self.limit = limit }

    public func append(_ text: String) {
        let line = Data((text + "\n").utf8)
        if !isReady { prepare() }
        guard let h = try? FileHandle(forUpdating: file) else { isReady = false; return }     // deleted meanwhile: the next line makes it again
        defer { try? h.close() }
        let size = Int((try? h.seekToEnd()) ?? 0)
        guard size + line.count > limit else { try? h.write(contentsOf: line); return }
        try? h.seek(toOffset: 0)
        var data = ((try? h.readToEnd()) ?? Data()).suffix(limit / 2)        // the newer half, from the start of a line
        if let cut = data.firstIndex(of: 10) { data = data.suffix(from: data.index(after: cut)) }
        try? (data + line).write(to: file, options: .atomic)
        protect()
    }
    private func prepare() {
        let m = FileManager.default, folder = file.deletingLastPathComponent()
        try? m.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if !m.fileExists(atPath: file.path) { m.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) }
        protect()
        isReady = true
    }
    /// Also for a folder and a file from before, and for the new file that an atomic write makes.
    private func protect() {
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.deletingLastPathComponent().path)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}
