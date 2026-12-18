import Foundation

@MainActor
func testManualControl() async throws {
    func check(_ ok: Bool, _ message: String) { precondition(ok, message); print("PASS: " + message) }
    #if ZEPHYR_SANDBOX
    let identifier = "com.alcanca.zephyr.sandbox"
    #else
    let identifier = "com.alcanca.zephyr"
    #endif
    check(ZephyrEnvironment.bundleIdentifier == identifier, "Fan commands are bound to \(identifier)")
    check(HelperAuthentication.clientRequirement == "anchor apple generic and identifier \"\(identifier)\" and certificate leaf[subject.OU] = \"ZZ66TJVT3B\"", "Only the Developer ID signed Zephyr app may command the fans")

    var commands: [String] = []
    let fan = FanReading(id: 0, actual: 5000, target: 5000, minimum: 1000, maximum: 5000, automatic: false)
    let model = ZephyrModel(command: { commands.append($0); return .reply("OK") }, install: { nil }, sample: { ThermalSnapshot(groups: [TempRow(title: "CPU", celsius: 42)], fans: [fan], fanCount: 1, sensors: []) })
    model.fans = [fan]
    check(model.canControlManually, "Manual control is available without setup")
    model.userSetPercent(1)
    try await Task.sleep(nanoseconds: 500_000_000)
    check(commands.contains { $0.hasPrefix("SET ") }, "Manual speed is sent to the helper")
    model.useAutomatic()
    try await Task.sleep(nanoseconds: 50_000_000)
    check(commands.contains("AUTO"), "Automatic recovery is still requested")

    var blockedCommands: [String] = []
    var blocked = fan
    blocked.canSetManually = false
    let recovery = ZephyrModel(command: { blockedCommands.append($0); return .reply("OK") }, install: { nil }, sample: { ThermalSnapshot(groups: [], fans: [blocked], fanCount: 1, sensors: []) })
    recovery.fans = [blocked]
    recovery.userSetPercent(0.4)
    try await Task.sleep(nanoseconds: 500_000_000)
    check(blockedCommands.isEmpty && !recovery.canControlManually, "Unsupported hardware does not enqueue manual control")
    recovery.useAutomatic()
    try await Task.sleep(nanoseconds: 50_000_000)
    check(blockedCommands == ["AUTO"], "Automatic recovery remains available when manual control cannot")
}
