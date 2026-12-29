import Darwin

/// Proves that macOS refuses this program's connections. The build script runs it in the signed app.
enum SelfCheck {
    static func run() -> Never {
        let blocked = isNetworkBlocked()
        print(blocked ? "network: blocked" : "network: ALLOWED")
        exit(blocked ? 0 : 1)
    }

    private static func isNetworkBlocked() -> Bool {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(9).bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")

        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        // Outside the sandbox the same call gives ECONNREFUSED, so only EPERM counts.
        return result == -1 && errno == EPERM
    }
}
