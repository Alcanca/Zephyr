import Foundation

protocol FanControlling {
    func setManual(percent: Double) -> String?
    func setAutomatic() -> String?
}

/// The desired mode and its hardware writes form a single transaction.
/// A stale enforcement tick must never run after an acknowledged AUTO.
final class FanControlService {
    static let helperCompatibilityVersion = 6
    private let controller: FanControlling
    private let lock = NSLock()
    private var manualPercent: Double?
    private var authorizedUntil: Date?
    private var recoveryRequired = false
    private let clock: () -> Date

    init(controller: FanControlling, clock: @escaping () -> Date = Date.init) {
        self.controller = controller
        self.clock = clock
    }

    func handle(_ line: String) -> String {
        let command = line.trimmingCharacters(in: .whitespacesAndNewlines)
        // Health checks remain responsive during a slow hardware operation.
        if command == "PING" { return "PONG \(Self.helperCompatibilityVersion)" }
        lock.lock()
        defer { lock.unlock() }
        if command == "AUTO" {
            manualPercent = nil
            authorizedUntil = nil
            let error = controller.setAutomatic()
            recoveryRequired = error != nil
            return response(error)
        }
        guard command.hasPrefix("SET "), let value = Double(command.dropFirst(4)), value.isFinite else {
            return "ERR Invalid command or speed."
        }
        let percent = min(1, max(0, value))
        // An unsuccessful change must not continue enforcing the old or new speed.
        manualPercent = nil
        recoveryRequired = true
        if let error = controller.setManual(percent: percent) { return response(error) }
        recoveryRequired = false
        manualPercent = percent
        authorizedUntil = clock().addingTimeInterval(45)
        return "OK"
    }

    func enforce() -> String? {
        lock.lock()
        defer { lock.unlock() }
        if recoveryRequired {
            if let error = controller.setAutomatic() { return "Automatic recovery will retry: \(error)" }
            recoveryRequired = false
            return nil
        }
        guard let percent = manualPercent else { return nil }
        if authorizedUntil.map({ clock() >= $0 }) ?? true {
            manualPercent = nil; authorizedUntil = nil
            recoveryRequired = true
            let error = controller.setAutomatic()
            if error == nil { recoveryRequired = false }
            return error.map { "Authorization ended. Automatic recovery will retry: \($0)" }
        }
        if let error = controller.setManual(percent: percent) {
            manualPercent = nil
            // A preflight read failure can leave an older manual mode active.
            // Stop enforcing it and attempt to hand control back to macOS.
            recoveryRequired = true
            if let recovery = controller.setAutomatic() {
                return "\(error) Automatic recovery also failed: \(recovery)"
            }
            recoveryRequired = false
            return "\(error) Restored automatic control."
        }
        return nil
    }

    private func response(_ error: String?) -> String {
        error.map { "ERR \($0.replacingOccurrences(of: "\n", with: " "))" } ?? "OK"
    }
}
