import Darwin

public enum LockState: Sendable, Equatable {
    case locked
    case unlocked
    /// No lock file exists.
    case absent
    case unavailable
}

public enum ActivityProbe {
    /// Queries advisory lock state with `F_GETLK`. Never acquires a lock, so it cannot
    /// block the agent. On macOS this also reports `flock` locks.
    public static func lockState(path: String) -> LockState {
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { return errno == ENOENT ? .absent : .unavailable }
        defer { close(fd) }

        var lock = flock()
        lock.l_type = Int16(F_WRLCK)
        lock.l_whence = Int16(SEEK_SET)
        lock.l_start = 0
        lock.l_len = 0
        guard fcntl(fd, F_GETLK, &lock) != -1 else { return .unavailable }
        return lock.l_type == Int16(F_UNLCK) ? .unlocked : .locked
    }
}
