import Foundation

enum HelperClient {
    static let path = ZephyrEnvironment.socket

    static func ping() -> Bool { send("PING", timeout: 0.4) == "PONG \(FanControlService.helperCompatibilityVersion)" }

    static func send(_ line: String, timeout: TimeInterval, path: String = path) -> String? {
        guard var address = SocketIO.address(path: path) else { return nil }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        guard SocketIO.configure(fd) else { return nil }
        let deadline = SocketIO.deadline(after: timeout)
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        if result != 0 {
            guard errno == EINPROGRESS || errno == EAGAIN,
                  SocketIO.wait(fd, events: Int16(POLLOUT), until: deadline) else { return nil }
            var error: Int32 = 0
            var size = socklen_t(MemoryLayout<Int32>.size)
            guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &size) == 0, error == 0 else { return nil }
        }
        guard SocketIO.writeLine(line, to: fd, until: deadline) else { return nil }
        return SocketIO.readLine(fd, limit: 512, until: deadline)
    }
}
