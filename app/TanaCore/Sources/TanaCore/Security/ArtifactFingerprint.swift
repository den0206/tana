import Darwin

public struct FileTimestamp: Hashable, Sendable {
    public let seconds: Int64
    public let nanoseconds: Int32

    init(_ spec: timespec) {
        seconds = Int64(spec.tv_sec)
        nanoseconds = Int32(spec.tv_nsec)
    }
}

public struct ArtifactFingerprint: Hashable, Sendable {
    public let deviceID: UInt64
    public let inode: UInt64
    public let linkCount: UInt64
    public let fileType: UInt32
    public let sizeBytes: Int64
    public let modifiedAt: FileTimestamp
    public let metadataChangedAt: FileTimestamp

    /// Reads identity with `lstat`, so a symbolic link is described rather than followed.
    public static func read(path: String) -> ArtifactFingerprint? {
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        return ArtifactFingerprint(
            deviceID: UInt64(UInt32(bitPattern: st.st_dev)),
            inode: UInt64(st.st_ino),
            linkCount: UInt64(st.st_nlink),
            fileType: UInt32(st.st_mode & S_IFMT),
            sizeBytes: Int64(st.st_size),
            modifiedAt: FileTimestamp(st.st_mtimespec),
            metadataChangedAt: FileTimestamp(st.st_ctimespec)
        )
    }

    public var isRegularFile: Bool { fileType == UInt32(S_IFREG) }
    public var isDirectory: Bool { fileType == UInt32(S_IFDIR) }
    public var isSymbolicLink: Bool { fileType == UInt32(S_IFLNK) }
}
