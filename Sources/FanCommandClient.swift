import Foundation

enum FanCommandResult {
    case needsInstallation
    case reply(String?)
}

enum FanCommandClient {
    private static let queue = DispatchQueue(label: "com.alcanca.zephyr.commands")

    static func send(_ command: String) async -> FanCommandResult {
        await withCheckedContinuation { continuation in
            queue.async {
                if command == "AUTO", let reply = HelperClient.send(command, timeout: 90) {
                    continuation.resume(returning: .reply(reply))
                    return
                }
                guard HelperClient.ping() else {
                    continuation.resume(returning: .needsInstallation)
                    return
                }
                continuation.resume(returning: .reply(HelperClient.send(command, timeout: 90)))
            }
        }
    }
}
