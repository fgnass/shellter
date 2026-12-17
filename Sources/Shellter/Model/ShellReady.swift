import Darwin

/// Tells if a shell waits for a line from the user.
///
/// Line editors (zsh's ZLE, readline in bash, fish) switch the terminal out of canonical
/// mode while they read a line. Before the shell runs its line editor, the terminal is in
/// canonical mode with echo on.
enum ShellReady {
    /// True if the terminal device at `path` (e.g. "/dev/ttys012") is not in canonical mode.
    static func readsLine(_ path: String) -> Bool {
        let fd = open(path, O_RDONLY | O_NOCTTY | O_NONBLOCK)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var t = termios()
        guard tcgetattr(fd, &t) == 0 else { return false }
        return t.c_lflag & tcflag_t(ICANON) == 0
    }

    /// The path of the terminal device that `pid` has as controlling terminal.
    static func ttyPath(of pid: pid_t) -> String? {
        guard let term = ProcessInspector.terminal(of: pid),
              let name = devname(dev_t(bitPattern: term.dev), S_IFCHR)
        else { return nil }
        return "/dev/" + String(cString: name)
    }

    /// Escapes `text` for Ghostty's `text:` action, which reads a Zig string literal.
    static func escapeForTextAction(_ text: String) -> String {
        var out = ""
        for u in text.unicodeScalars {
            if u == "\\" {
                out += "\\\\"
            } else if u.value < 0x20 || u.value == 0x7f {
                out += String(format: "\\x%02x", u.value)
            } else {
                out.unicodeScalars.append(u)
            }
        }
        return out
    }
}
