import Foundation

final class HelperServer {
    private let path: String
    private let control: FanControlService
    private let clients = DispatchSemaphore(value: 8)

    init(path: String, control: FanControlService) {
        self.path = path
        self.control = control
    }

    func run() -> Int32 {
        guard var address = SocketIO.address(path: path) else { return 1 }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return 1 }
        defer { close(fd); unlink(path) }
        unlink(path)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, chmod(path, 0o666) == 0, listen(fd, 8) == 0 else { return 1 }
        while true {
            let client = accept(fd, nil, nil)
            if client < 0 {
                if errno == EINTR { continue }
                return 1
            }
            guard SocketIO.configure(client), clients.wait(timeout: .now()) == .success else {
                close(client)
                continue
            }
            DispatchQueue.global(qos: .userInitiated).async { [self] in
                defer { close(client); clients.signal() }
                guard let line = SocketIO.readLine(client, limit: 128, until: SocketIO.deadline(after: 1)) else { return }
                let response: String
                if line == "PING" || line == "AUTO" {
                    // Health checks and thermal recovery stay available if another check fails.
                    response = control.handle(line)
                } else if line.hasPrefix("SET ") {
                    guard HelperAuthentication.trustedPeer(client) else {
                        _ = SocketIO.writeLine("ERR Client authentication failed.", to: client, until: SocketIO.deadline(after: 1))
                        return
                    }
                    response = control.handle(line)
                } else {
                    response = "ERR Client authentication failed."
                }
                _ = SocketIO.writeLine(response, to: client, until: SocketIO.deadline(after: 1))
            }
        }
    }
}
