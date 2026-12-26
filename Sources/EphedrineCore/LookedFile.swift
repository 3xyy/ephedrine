import Foundation

// A file shown in Messages, after a click on it.

public enum FileLook: Equatable, Sendable {
    case text(String, cut: Bool), picture(Data, type: String), no(FileProblem)
}

public enum FileProblem: Equatable, Sendable {
    case gone, denied, closed, folder, notShown, tooBig, failed(Int32)

    public init(errno e: Int32) {
        switch e {
        case ENOENT, ENOTDIR: self = .gone
        case EPERM: self = .closed      // macOS keeps the folder closed (Files and Folders)
        case EACCES: self = .denied
        default: self = .failed(e)
        }
    }

    public var words: String {
        switch self {
        case .gone: return "This file isn't there any more."
        case .denied: return "You aren't allowed to read this file."
        case .closed: return "macOS didn't let Ephedrine read this folder. You can allow it in System Settings, under Privacy & Security, Files and Folders."
        case .folder: return "This is a folder. “Show in Finder” opens it."
        case .notShown: return "This kind of file can't be shown here."
        case .tooBig: return "This file is too big to show here."
        case .failed(let e): return "It couldn't be read: \(String(cString: strerror(e)))."
        }
    }
}

public struct LookedFile: Equatable, Sendable { public var look: FileLook, size: Int, changed: Date? }

/// Reads a plain file, once: what's checked is what's read. Text up to `most` bytes, pictures up to 20 MB.
public func lookAtFile(_ path: String, most: Int = 1 << 20) -> LookedFile {
    let fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)   // a pipe would wait forever
    guard fd >= 0 else { return LookedFile(look: .no(FileProblem(errno: errno)), size: 0, changed: nil) }
    defer { close(fd) }
    var st = stat()
    guard fstat(fd, &st) == 0 else { return LookedFile(look: .no(FileProblem(errno: errno)), size: 0, changed: nil) }
    let size = Int(st.st_size), changed = Date(timeIntervalSince1970: Double(st.st_mtimespec.tv_sec))
    func with(_ l: FileLook) -> LookedFile { LookedFile(look: l, size: size, changed: changed) }
    guard st.st_mode & S_IFMT == S_IFREG else { return with(.no(st.st_mode & S_IFMT == S_IFDIR ? .folder : .notShown)) }
    let h = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
    do {
        var d = try h.read(upToCount: 16) ?? Data()
        let type = pictureType(d)
        if type != nil, size > 20 << 20 { return with(.no(.tooBig)) }
        let want = type == nil ? most : 20 << 20
        while d.count <= want, let more = try h.read(upToCount: want + 1 - d.count), !more.isEmpty { d.append(more) }
        if let type { return with(d.count > want ? .no(.tooBig) : .picture(d, type: type)) }
        let cut = d.count > want
        return with(shownText(cut ? d.prefix(want) : d, cut: cut).map { .text($0, cut: cut) } ?? .no(.notShown))
    } catch { return with(.no(.failed(Int32((error as NSError).code)))) }
}

/// By its first bytes, not by its name.
func pictureType(_ d: Data) -> String? {
    let b = [UInt8](d.prefix(16))
    func at(_ i: Int, _ s: String) -> Bool { b.count >= i + s.utf8.count && Array(b[i..<(i + s.utf8.count)]) == Array(s.utf8) }
    if b.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return "image/png" }
    if b.starts(with: [0xFF, 0xD8, 0xFF]) { return "image/jpeg" }
    if at(0, "GIF87a") || at(0, "GIF89a") { return "image/gif" }
    if at(0, "RIFF"), at(8, "WEBP") { return "image/webp" }
    if at(4, "ftyp"), ["heic", "heix", "mif1"].contains(where: { at(8, $0) }) { return "image/heic" }
    return nil
}

/// nil when it isn't text. Cut in the middle of a character, that character goes.
private func shownText(_ d: Data, cut: Bool) -> String? {
    if d.starts(with: [0xFF, 0xFE]) || d.starts(with: [0xFE, 0xFF]) { return String(data: d, encoding: .utf16) }
    guard !d.contains(0) else { return nil }
    // Only newer macOS leaves out the invisible mark some files begin with.
    let d = d.starts(with: [0xEF, 0xBB, 0xBF]) ? d.dropFirst(3) : d
    if let s = String(data: d, encoding: .utf8) { return s }
    if cut { for n in 1...3 { if let s = String(data: d.dropLast(n), encoding: .utf8) { return s } } }
    return nil
}

/// Files "Open" hands to their app. Only documents and pictures: a script would run. Nothing that's marked as a program.
public func canOpenFile(_ path: String) -> Bool {
    guard let real = realpath(path, nil) else { return false }
    defer { free(real) }
    let to = String(cString: real)
    var st = stat()
    guard stat(to, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_mode & 0o111 == 0 else { return false }
    return fileSort(to) == .document || fileSort(to) == .picture
}

/// What Claude wrote as a whole, from its line in the transcript. nil when that line only has changes.
public func writtenWhole(_ line: [String: Any], path: String) -> String? {
    guard let r = line["toolUseResult"] as? [String: Any], r["filePath"] as? String == path, ["create", "update"].contains(r["type"] as? String ?? "") else { return nil }
    return r["content"] as? String
}
