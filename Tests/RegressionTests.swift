import AppKit
import Foundation
import CryptoKit

private var passed = 0
private func expect(_ condition: @autoclosure () -> Bool, _ description: String) {
    guard condition() else { fatalError("FAIL: " + description) }
    passed += 1
    print("PASS: " + description)
}
private func expectThrow(_ description: String, _ operation: () throws -> Void) {
    do { try operation(); fatalError("FAIL: " + description) }
    catch { passed += 1; print("PASS: " + description) }
}

private final class FakeController: FanControlling, @unchecked Sendable {
    let entered = DispatchSemaphore(value: 0)
    let resume = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var paused = false
    private var manual = false
    private var calls = 0
    var rejectNextManual = false
    var rejectNextAutomatic = false
    func pauseNextManual() { lock.lock(); paused=true; lock.unlock() }
    func isManual() -> Bool { lock.lock(); defer { lock.unlock() }; return manual }
    func callCount() -> Int { lock.lock(); defer { lock.unlock() }; return calls }
    func setManual(percent: Double) -> String? {
        lock.lock(); let pause=paused; paused=false; calls+=1; lock.unlock()
        if pause { entered.signal(); resume.wait() }
        if rejectNextManual { rejectNextManual = false; return "Read failure" }
        lock.lock(); manual=true; lock.unlock()
        return nil
    }
    func setAutomatic() -> String? { if rejectNextAutomatic { rejectNextAutomatic = false; return "Read failure" }; lock.lock(); manual=false; lock.unlock(); return nil }
}

private func testSMC() {
    mock_reset(0)
    let fan = SMCController().fans()[0]
    expect(fan.actual == 0 && fan.speed == 0, "Stopped fan displays zero, not its minimum")
    mock_reset(6)
    expect(SMCController().fans()[0].speed == nil, "Unavailable RPM is not fabricated")
    mock_reset(1)
    expect(SMCController().setAutomatic() != nil, "Missing mode keys cannot report AUTO success")
    expect(SMCController().fans()[0].automatic == nil, "Unreadable mode remains unknown")
    let temporarilyUnavailable = SMCController()
    _ = temporarilyUnavailable.fans()
    mock_reset(0)
    expect(temporarilyUnavailable.setAutomatic() == nil, "Transient read failure does not cache a nonexistent mode key")
    mock_reset(2)
    expect(SMCController().setManual(percent: 0.5) != nil, "Rejected target reports an error")
    expect(mock_mode(0) == 0 && mock_mode(1) == 0, "Partial manual change restores all fans to automatic")
    mock_reset(3)
    expect(SMCController().setAutomatic() != nil, "Rejected automatic writes propagate")
    mock_reset(4)
    expect(SMCController().setAutomatic() != nil, "Failed Ftst reset propagates")
    expect(mock_mode(0) == 0 && mock_mode(1) == 0, "Other fans still recover after Ftst error")
    mock_reset(7)
    expect(SMCController().setManual(percent: 0.5) != nil, "Ignored target write fails readback verification")
    expect(mock_mode(0) == 0 && mock_mode(1) == 0, "Failed readback restores automatic")
    mock_reset(8)
    expect(SMCController().setManual(percent: 0.5) != nil, "Non-finite hardware count does not crash")
    mock_reset(9)
    let intel = SMCController()
    expect(intel.setManual(percent: 0.5) == nil, "Intel force-bit manual control")
    expect(intel.fans().allSatisfy { $0.automatic == false }, "Intel manual readback")
    expect(intel.setAutomatic() == nil, "Intel force-bit automatic control")
    expect(intel.fans().allSatisfy { $0.automatic == true }, "Intel automatic readback")
    mock_reset(10)
    expect(SMCController().setManual(percent: 0.5) != nil, "Intel without any mode control fails explicitly")
    mock_reset(11)
    expect(SMCController().setAutomatic() != nil, "Multi-fan partial AUTO failure propagates")
    expect(mock_mode(1) == 0, "AUTO attempts remaining fans after the first failure")
    mock_reset(0)
    let silicon=SMCController()
    expect(silicon.setManual(percent: 0.5) == nil, "Apple Silicon SET and target verification")
    mock_reset(12)
    expect(SMCController().setManual(percent: 0.5) == nil, "Target that appears after the write still confirms")
    expect(SMCController().fans().allSatisfy { $0.automatic == false }, "Delayed readback stays manual")
    expect(silicon.setAutomatic() == nil, "Apple Silicon AUTO and mode verification")
    expect(silicon.setManual(percent: .nan) != nil, "NaN speed rejected before mutation")
}

private func mockValue(_ key: String, _ type: String, _ bytes: [UInt8]) {
    mock_value(key, type, bytes, Int32(bytes.count))
}

private func mockFloat(_ key: String, _ value: Float) {
    let bits = value.bitPattern
    mockValue(key, "flt ", (0..<4).map { UInt8(truncatingIfNeeded: bits >> ($0 * 8)) })
}

private func testSensorCompatibility() {
    func decoded(_ type: String, _ bytes: [UInt8]) -> Double? {
        SMCController.decode(SMCRaw(key: "TEST", dataSize: UInt32(bytes.count), dataType: type, bytes: bytes))
    }
    expect(decoded("si8 ", [255]) == -1, "Signed 8-bit readings preserve their sign")
    expect(decoded("si16", [255, 254]) == -2, "Signed 16-bit readings preserve their sign")
    expect(decoded("si32", [255, 255, 255, 253]) == -3, "Signed 32-bit readings preserve their sign")
    expect(decoded("sp78", [255, 128]) == -0.5, "Negative fixed-point readings decode correctly")
    expect(decoded("sp1e", [192, 0]) == -1, "All signed fixed-point formats preserve their sign")
    expect(decoded("fpe2", [0, 7]) == 1.75, "RPM fixed-point preserves fractional precision")
    expect(decoded("fp88", [42, 128]) == 42.5, "Unsigned temperature fixed-point supported")
    expect(decoded("sp78", [1]) == nil && decoded("str ", [42]) == nil, "Truncated and unknown payloads rejected")
    expect(decoded("spff", [0, 1]) == nil, "Invalid fixed-point layout rejected")
    mock_reset(0)
    mockFloat("TC0P", 45)
    mockFloat("TG0P", 0)
    mockFloat("TB0T", 4)
    mockFloat("TX0P", 125)
    mockFloat("TZ0P", .nan)
    mockValue("TCTL", "ui8 ", [42])
    var now: TimeInterval = 0
    let smc = SMCController(uptime: { now })
    let initial = smc.temperatureMap()
    expect(initial["TB0T"] == 4 && initial["TX0P"] == 125, "Cool and critical temperatures are retained")
    expect(initial["TZ0P"] == nil && initial["TCTL"] == nil, "NaN and temperature-like control keys excluded")
    mockFloat("TG0P", 52)
    expect(smc.temperatureMap()["TG0P"] == 52, "Sensor inactive at startup recovers without losing other readings")
    mockFloat("TM0P", 35)
    now = 61
    expect(smc.temperatureMap()["TM0P"] == 35, "Periodic discovery finds newly available sensors")
    mockFloat("TG0P", .infinity)
    expect(smc.temperatureMap()["TG0P"] == nil, "Failed sensor does not reuse stale temperature")
    mockFloat("TW0P", 30)
    smc.resetAfterWake()
    expect(smc.temperatureMap()["TW0P"] == 30, "Wake resets discovery and connection")
    expect(ThermalMonitor.sensorGroup("Tf0A", appleSilicon: true) == "CPU", "M3 performance CPU mapped")
    expect(ThermalMonitor.sensorGroup("Tf1A", appleSilicon: true) == "GPU", "M3 GPU mapped separately from CPU")
    expect(ThermalMonitor.sensorGroup("TCGC", appleSilicon: false) == "GPU", "Intel integrated GPU is not labelled CPU")
    expect(ThermalMonitor.sensorGroup("TN0D", appleSilicon: false) == "System", "Intel northbridge is not labelled storage")
    expect(ThermalMonitor.sensorGroup("Tp0P", appleSilicon: false) == "System", "Intel powerboard is not labelled CPU")
    expect(ThermalMonitor.sensorGroup("Tm0P", appleSilicon: false) == "System", "Intel mainboard is not labelled memory")
    let groups = ThermalMonitor.groups(from: ["TC0P": 45, "TCAD": 82, "TX0P": 125, "TG0P": .nan], appleSilicon: false)
    expect(groups.first { $0.title == "CPU" }?.celsius == 63.5, "CPU summary averages package and proximity readings")
    expect(groups.first { $0.title == "Other sensors" }?.celsius == 125, "Unclassified sensor remains visible in Advanced")
    let silicon = ThermalMonitor.groups(from: ["Tp00": 80, "Tp04": 76, "TCMb": 94, "TVD0": 95, "Tg05": 70], appleSilicon: true)
    expect(silicon.first { $0.title == "CPU" }?.celsius == 78, "Apple Silicon CPU is the mean of its core sensors")
    expect(ThermalMonitor.sensorGroup("TCMb", appleSilicon: true) == "Other sensors", "Apple Silicon aggregate TC keys do not inflate CPU")
    // Measured on an M5 Pro: Tm keys follow CPU load, TN and HID NAND follow disk writes.
    let m5Pro = ThermalMonitor.groups(from: ["Tp00": 80, "Tm00": 90, "TMVR": 67, "HID:NAND CH0 temp:41": 47, "TN00": 45, "HID:gas gauge battery:5": 31], appleSilicon: true, chip: "Apple M5 Pro")
    expect(m5Pro == [TempRow(title: "CPU", celsius: 85), TempRow(title: "Storage", celsius: 46), TempRow(title: "Battery", celsius: 31), TempRow(title: "Other sensors", celsius: 67)], "M5 Pro performance cores are CPU, not memory")
    expect(ThermalMonitor.sensorGroup("Tm00", appleSilicon: true, chip: "Apple M5 Max") == "CPU", "M5 Max performance cores mapped")
    expect(ThermalMonitor.sensorGroup("Tm0B", appleSilicon: true, chip: "Apple M5") == "Memory", "Base M5 memory sensor stays memory")
    expect(ThermalMonitor.sensorGroup("Tm02", appleSilicon: true, chip: "Apple M1 Pro") == "Memory", "M1 memory sensors stay memory")
    expect(ThermalMonitor.sensorGroup("Tm00", appleSilicon: true, chip: "Apple M9") == "Other sensors", "Unknown chips do not guess what Tm keys measure")
    expect(ThermalMonitor.sensorGroup("TG0B", appleSilicon: true, chip: "Apple M4") == "Battery", "Apple Silicon battery gauge is not labelled GPU")
    expect(ThermalMonitor.sensorGroup("TG0P", appleSilicon: false) == "GPU", "Intel GPU proximity stays GPU")
    mock_reset(0)
    mockValue("FNum", "ui8 ", [0])
    expect(SMCController().reportedFanCount() == 0 && SMCController().fans().isEmpty, "Fanless Mac identified from a successful count")
    mock_reset(8)
    expect(SMCController(modelIdentifier: { "Unknown-test-Mac" }).reportedFanCount() == nil, "Unavailable fan count stays distinct from a fanless Mac")
    expect(SMCController(modelIdentifier: { "Mac16,12" }).reportedFanCount() == 0, "M4 Air is identified as fanless when firmware omits FNum")
    expect(SMCController(modelIdentifier: { "MacBookAir9,1" }).reportedFanCount() == nil, "Intel Air is not mistaken for a fanless Apple Silicon Air")
    expect(!MacHardware.isKnownFanless("Mac99,1"), "Unknown future hardware does not guess fanlessness")
    expect(MacHardware.isKnownFanless("MacBook10,1"), "Fanless 12-inch 2017 MacBook identified")
    mock_reset(0)
    mockValue("F0Mn", "flt ", [])
    let limited = SMCController().fans()
    expect(limited.count == 2 && limited[0].actual == 0 && !limited[0].canSetManually, "RPM stays readable when manual speed range is unavailable")
    expect(SMCController().setManual(percent: 0.5) != nil && mock_write_count() == 0, "Missing range rejected before hardware mutation")
    expect(SMCController().setAutomatic() == nil, "Automatic recovery works without a manual speed range")
    mock_reset(0)
    mockValue("F0Tg", "flt ", [])
    expect(SMCController().setAutomatic() == nil, "Automatic recovery works with unreadable target")
    mock_reset(0)
    mockValue("F0md", "ui8 ", [7])
    expect(SMCController().fans()[0].automatic == nil, "Unexpected firmware mode is unknown rather than manual")
    mock_reset(0)
    mockValue("F1Tg", "fpe2", [39, 16])
    expect(SMCController().setManual(percent: 0.5) != nil && mock_write_count() == 0, "Mixed fan target protocols rejected before hardware mutation")
    mock_reset(0)
    mockFloat("FNum", 1.5)
    expect(SMCController(modelIdentifier: { "Unknown-test-Mac" }).reportedFanCount() == nil, "Fractional fan count rejected")
    mock_reset(0)
    mockValue("FNum", "ui8 ", [10])
    for id in 0..<10 {
        mockFloat("F\(id)Mn", 1200)
        mockFloat("F\(id)Mx", 6000)
        mockFloat("F\(id)Tg", 2500)
        mockValue("F\(id)md", "ui8 ", [0])
    }
    let many = SMCController()
    expect(many.fans().count == 10, "Monitoring retains all fans through the supported count limit")
    expect(many.setManual(percent: 0.5) == nil && many.fans().allSatisfy { $0.automatic == false }, "Manual control and readback cover every fan, not only the first two")
    expect(many.setAutomatic() == nil && many.fans().allSatisfy { $0.automatic == true }, "Automatic recovery covers all ten simulated fans")
    mock_reset(0)
}

private func testEnforcement() {
    let hardware=FakeController()
    let service=FanControlService(controller: hardware)
    expect(service.handle("SET 0.3") == "OK", "Manual command accepted")
    hardware.pauseNextManual()
    let enforcementDone=DispatchSemaphore(value: 0)
    DispatchQueue.global().async { _ = service.enforce(); enforcementDone.signal() }
    expect(hardware.entered.wait(timeout: .now()+2) == .success, "Enforcement reached hardware")
    expect(service.handle("PING") == "PONG \(FanControlService.helperCompatibilityVersion)", "PING remains responsive during hardware operation")
    let automaticDone=DispatchSemaphore(value: 0)
    DispatchQueue.global().async { _ = service.handle("AUTO"); automaticDone.signal() }
    expect(automaticDone.wait(timeout: .now()+0.05) == .timedOut, "AUTO waits for in-flight enforcement")
    hardware.resume.signal()
    expect(enforcementDone.wait(timeout: .now()+2) == .success, "Enforcement finishes")
    expect(automaticDone.wait(timeout: .now()+2) == .success, "AUTO completes after old enforcement")
    _ = service.enforce()
    expect(!hardware.isManual(), "No stale enforcement reactivates manual after AUTO")
    let count=hardware.callCount()
    var time = Date()
    let leasedController = FakeController()
    let leasedService = FanControlService(controller: leasedController, clock: { time })
    expect(leasedService.handle("SET 0.3") == "OK", "Authenticated manual control starts a bounded lease")
    time = time.addingTimeInterval(46)
    _ = leasedService.enforce()
    expect(!leasedController.isManual(), "Missing app heartbeat returns fan control to Automatic")
    expect(leasedService.handle("SET 0.4") == "OK", "New authenticated command renews control")
    leasedController.rejectNextAutomatic = true
    time = time.addingTimeInterval(46)
    expect(leasedService.enforce() != nil, "Failed lease recovery is reported honestly")
    _ = leasedService.enforce()
    expect(!leasedController.isManual(), "Automatic recovery retries after a transient hardware failure")
    expect(service.handle("SET nan").hasPrefix("ERR"), "Protocol rejects NaN")
    expect(service.handle("SET inf").hasPrefix("ERR"), "Protocol rejects infinity")
    expect(hardware.callCount() == count, "Invalid commands never reach hardware")
    expect(service.handle("SET 0.3") == "OK", "Manual enforcement can be enabled again")
    hardware.rejectNextManual = true
    expect(service.enforce()?.contains("Restored automatic control") == true && !hardware.isManual(), "Enforcement read failure returns existing manual control to macOS")
    let recoveredCount = hardware.callCount()
    _ = service.enforce()
    expect(hardware.callCount() == recoveredCount, "Failed enforcement remains disabled after recovery")
}

@MainActor
private func testModel() async {
    let manualFan=FanReading(id: 0, actual: 2500, target: 2500, minimum: 1200, maximum: 6000, automatic: false)
    let snapshot=ThermalSnapshot(groups: [], fans: [manualFan])
    let failed=ZephyrModel(command: { _ in .reply("ERR Simulated failure") }, install: { "Denied" }, sample: { snapshot })
    failed.fans=[manualFan]; failed.manual=true
    failed.useAutomatic()
    expect(failed.modeLabel == "Applying…", "UI does not claim AUTO before confirmation")
    for _ in 0..<200 where failed.controlPending { try? await Task.sleep(nanoseconds: 5_000_000) }
    expect(!failed.controlPending && failed.modeLabel == "Manual", "Rejected AUTO reconciles with actual manual mode")
    expect(failed.message == "Simulated failure", "UI preserves command failure")
    let denied=ZephyrModel(command: { _ in .needsInstallation }, install: { "Denied" }, sample: { snapshot })
    denied.fans=[manualFan]; denied.useAutomatic()
    for _ in 0..<200 where denied.controlPending { try? await Task.sleep(nanoseconds: 5_000_000) }
    expect(denied.modeLabel == "Manual" && denied.message == "Denied", "Cancelled approval restores observed mode")
    var commands: [String]=[]
    var hardware=manualFan
    let ordered=ZephyrModel(command: { value in
        commands.append(value)
        try? await Task.sleep(nanoseconds: 80_000_000)
        hardware.automatic = value == "AUTO"
        return .reply("OK")
    }, install: { "Unexpected" }, sample: { ThermalSnapshot(groups: [], fans: [hardware]) })
    ordered.fans=[manualFan]
    ordered.userSetPercent(0.2)
    try? await Task.sleep(nanoseconds: 150_000_000)
    ordered.userSetPercent(0.8)
    ordered.useAutomatic()
    for _ in 0..<200 where ordered.controlPending { try? await Task.sleep(nanoseconds: 5_000_000) }
    expect(commands == ["SET 0.2000", "AUTO"], "Latest AUTO follows in-flight SET and cancels queued slider")
    expect(ordered.modeLabel == "Automatic", "Latest command determines final observed mode")
    let unsupported = ZephyrModel(command: { _ in fatalError("Unsupported command reached helper") }, sample: { snapshot })
    var limited = manualFan
    limited.canSetManually = false
    unsupported.fans = [limited]
    unsupported.userSetPercent(0.5)
    expect(!unsupported.controlPending, "Unsupported manual control never queues a command")
    unsupported.fanCount = nil
    expect(unsupported.fanAvailabilityText.contains("unavailable"), "Missing readings are described as unavailable")
    unsupported.fanCount = 0
    expect(unsupported.fanAvailabilityText.contains("no fans"), "Confirmed fanless Mac has the correct explanation")
    var wakingFan = manualFan
    let waking = ZephyrModel(command: { _ in
        try? await Task.sleep(nanoseconds: 50_000_000)
        wakingFan.automatic = true
        return .reply("OK")
    }, sample: { ThermalSnapshot(groups: [], fans: [wakingFan]) })
    waking.fans = [manualFan]
    waking.useAutomatic()
    try? await Task.sleep(nanoseconds: 10_000_000)
    waking.refreshAfterWake()
    for _ in 0..<200 where waking.controlPending { try? await Task.sleep(nanoseconds: 5_000_000) }
    expect(!waking.controlPending && waking.modeLabel == "Automatic", "Wake does not abandon a pending command or leave Applying stuck")
}

@MainActor
private func testTemperaturePreferences() throws {
    let name = "com.alcanca.zephyr.tests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defer { defaults.removePersistentDomain(forName: name) }
    let model = ZephyrModel(defaults: defaults)
    model.groups = [TempRow(title: "CPU", celsius: 70), TempRow(title: "GPU", celsius: 60), TempRow(title: "Other sensors", celsius: 85)]
    expect(!model.advancedMode && model.visibleGroups.map(\.title) == ["CPU", "GPU"], "Standard hides Other sensors by default")
    expect(model.primaryTemperature == 70 && model.primaryTemperatureTitle == "CPU", "Simple mode defaults to CPU")
    model.pinTemperature(.group("GPU"))
    expect(model.temperatureSelection == .hottest, "Simple mode cannot change the advanced pin")
    model.setAdvancedMode(true)
    expect(model.visibleGroups.count == 3, "Advanced includes the additional sensor group")
    model.pinTemperature(.group("GPU"))
    expect(model.primaryTemperature == 60 && model.primaryTemperatureTitle == "GPU", "Pinned group replaces hottest as the primary reading")
    model.setAdvancedMode(false)
    expect(model.primaryTemperature == 70 && model.temperatureSelection == .group("GPU"), "Simple mode uses CPU while retaining the advanced pin")
    let restored = ZephyrModel(defaults: defaults)
    expect(restored.temperatureSelection == .group("GPU") && !restored.advancedMode, "Mode and pin survive a new model instance")
    model.setAdvancedMode(true)
    expect(model.primaryTemperature == 60, "Returning to Advanced restores the saved selection")
    model.groups = [TempRow(title: "CPU", celsius: 90)]
    expect(model.primaryTemperature == nil, "Missing pinned group never silently switches to another temperature")
    model.sensors = [TemperatureReading(key: "HID:PMU tdie:4", celsius: 42), TemperatureReading(key: "HID:PMU tdie:9", celsius: 50), TemperatureReading(key: "TC0P", celsius: 70)]
    model.pinTemperature(.sensor("HID:PMU tdie"))
    expect(model.primaryTemperature == 50 && model.sensorSummaries.count == 2, "Duplicate HID names explicitly use the hottest matching channel")
    model.sensors = [TemperatureReading(key: "HID:PMU tdie:99", celsius: 48), TemperatureReading(key: "HID:PMU tdie:0", celsius: 52)]
    expect(model.primaryTemperature == 52, "HID pin survives changed enumeration indices")
    expect(model.sensorRanges["HID:PMU tdie"] == TemperatureRange(minimum: 50, maximum: 52), "Session range tracks the displayed named reading")
    model.sensors = []
    expect(model.primaryTemperature == nil && model.temperatureSelection == .sensor("HID:PMU tdie"), "Disconnected pinned sensor stays selected and reports unavailable")
    model.sensors = [TemperatureReading(key: "HID:PMU tdie:17", celsius: 40)]
    expect(model.primaryTemperature == 40 && model.sensorRanges["HID:PMU tdie"]?.maximum == 52, "Sensor recovery preserves selection and session history")
    model.resetTemperatureRanges()
    expect(model.sensorRanges["HID:PMU tdie"] == TemperatureRange(minimum: 40, maximum: 40), "Reset starts ranges from current readings")
    model.sensors = [TemperatureReading(key: "TC0P", celsius: .nan)]
    model.pinTemperature(.sensor("TC0P"))
    expect(model.primaryTemperature == nil, "Invalid pinned reading cannot crash integer display conversion")
    expect(TemperatureUnit.fahrenheit.value(fromCelsius: 0) == 32, "Celsius freezing point converts to Fahrenheit")
    expect(TemperatureUnit.fahrenheit.value(fromCelsius: 100) == 212, "Celsius boiling point converts to Fahrenheit")
    expect(abs(TemperatureUnit.fahrenheit.celsius(from: 104) - 40) < 0.0001, "Fahrenheit threshold converts back to Celsius")
    model.setTemperatureUnit(.fahrenheit)
    model.groups = [TempRow(title: "CPU", celsius: 39.6), TempRow(title: "GPU", celsius: 50)]
    model.setAdvancedMode(false)
    expect(model.primaryTemperatureCelsius == 39.6 && model.temperatureUnit.number(39.6) == "103", "Display converts before rounding")
    expect(model.caption(for: 39.6) == "Calm", "Status thresholds use raw Celsius irrespective of display unit")
    expect(ZephyrModel(defaults: defaults).temperatureUnit == .fahrenheit, "Temperature unit persists")
    expect(TemperatureWords.health.details(unit: .fahrenheit).first?.label == "Under 104°F", "Health scale thresholds use the chosen unit")
    expect(TemperatureBand.details(from: [TemperatureBand(id: UUID(), upTo: 40, word: "Warm")], unit: .fahrenheit).first?.label == "≤ 104°F", "Custom scale labels use the chosen unit")
    model.groups = [TempRow(title: "GPU", celsius: 55)]
    expect(model.primaryTemperature == 55 && model.primaryTemperatureTitle == "Hottest component", "Simple mode falls back when CPU is unavailable")
    model.groups = ThermalMonitor.groups(from: ["Tp00": 80, "Tp04": 76, "TCMb": 94, "TVD0": 95, "Tg05": 70], appleSilicon: true)
    model.setAdvancedMode(true)
    model.pinTemperature(.hottest)
    expect(model.primaryTemperature == 78, "Hottest component ignores voltage regulator and aggregate channels")
    model.setAdvancedMode(false)
    model.groups = []
    expect(model.primaryTemperature == nil, "Simple mode does not fabricate a temperature when all readings are missing")
    defaults.set("invalid", forKey: "temperatureUnit")
    expect(ZephyrModel(defaults: defaults).temperatureUnit == .celsius, "Invalid saved unit safely defaults to Celsius")
    defaults.set(Data("invalid".utf8), forKey: "temperatureSelection")
    expect(ZephyrModel(defaults: defaults).temperatureSelection == .hottest, "Corrupt selection preference safely defaults to hottest")
    let duplicateID = UUID()
    let mode = CustomMode(id: duplicateID, name: "Bad", bands: [TemperatureBand(id: duplicateID, upTo: Int.max, word: "Hot"), TemperatureBand(id: duplicateID, upTo: -1, word: "Cold")])
    defaults.set(try JSONEncoder().encode([mode, mode]), forKey: "customModes")
    let repaired = ZephyrModel(defaults: defaults)
    expect(Set(repaired.customModes.map(\.id)).count == 2 && Set(repaired.customModes[0].bands.map(\.id)).count == 2, "Duplicate persisted IDs do not collide in SwiftUI")
    repaired.addBand(to: repaired.customModes[0].id)
    expect(repaired.customModes[0].bands.allSatisfy { (0...200).contains($0.upTo) }, "Corrupt temperature thresholds cannot overflow when adding a band")
}

private func testUpdates(root: URL, app: URL) throws {
    let manager=FileManager.default
    let current=app
    let infoData = try Data(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
    let info = try PropertyListSerialization.propertyList(from: infoData, format: nil) as! [String: Any]
    let version = info["CFBundleShortVersionString"] as! String
    let binary = app.appendingPathComponent("Contents/MacOS/Zephyr")
    let universalSupported = try UpdateService.hasRequiredArchitectures(binary)
    expect(universalSupported, "Update accepts both CPU architectures in the real universal executable")
    let thin = root.appendingPathComponent("Thin-Zephyr")
    try UpdateService.run("/usr/bin/lipo", [binary.path, "-thin", "arm64", "-output", thin.path])
    let thinSupported = try UpdateService.hasRequiredArchitectures(thin)
    expect(!thinSupported, "Update rejects a valid executable lacking Intel support")
    let malformed = root.appendingPathComponent("Malformed-binary")
    try Data([0xca, 0xfe, 0xba, 0xbe, 0xff, 0xff, 0xff, 0xff]).write(to: malformed)
    let malformedSupported = try UpdateService.hasRequiredArchitectures(malformed)
    expect(!malformedSupported, "Malformed fat header rejected without reading beyond the buffer")
    let release=ZephyrEnvironment.origin + "/zephyr/releases/1.0.7-8/Zephyr.zip"
    expect(UpdateService.isNewer("1.10", than: "1.9"), "Numeric version ordering")
    expect(!UpdateService.isNewer("1.0beta99", than: "1.0"), "Malformed release version rejected")
    expectThrow("Manifest missing checksum rejected") {
        _ = try JSONDecoder().decode(UpdateManifest.self, from: Data("{\"version\":\"1.1\",\"url\":\"\(release)\"}".utf8))
    }
    expectThrow("Untrusted download origin rejected") {
        try UpdateManifest(version: "1.1", url: "https://example.com/Zephyr.zip", sha256: String(repeating: "a", count: 64)).validate()
    }
    let archive=root.appendingPathComponent("release.zip")
    try UpdateService.run("/usr/bin/ditto", ["-c", "-k", "--keepParent", current.path, archive.path])
    let manifest=UpdateManifest(version: version, url: release, sha256: try UpdateService.checksum(of: archive))
    expectThrow("Unsigned manifest cannot stage even a Developer ID signed archive") {
        _ = try UpdateService.stage(archive: archive, manifest: manifest, destination: current)
    }
    do {
        try UpdateService.validateBundle(current, version: version, currentApp: current)
        expect(true, "Real universal app and helper have the pinned Developer ID team")
    } catch UpdateError.signature where ProcessInfo.processInfo.environment["ZEPHYR_REQUIRE_DEVELOPER_ID"] == nil {
        // Local and fork builds are ad-hoc signed; releases set ZEPHYR_REQUIRE_DEVELOPER_ID=1.
        print("SKIP: ad-hoc build, the Developer ID team check needs a signed app")
    }
    let updateKey = P256.Signing.PrivateKey()
    var signed = manifest
    signed.build = "6"; signed.updatesMajor = 1
    signed.signature = Base64URL.encode(try updateKey.signature(for: signed.signingMessage).rawRepresentation)
    try signed.authenticate(publicKey: Base64URL.encode(updateKey.publicKey.x963Representation))
    expect(true, "Independent update signature verifies")
    var tamperedManifest = signed; tamperedManifest.sha256 = String(repeating: "0", count: 64)
    expectThrow("Independent signature rejects a replaced archive hash") {
        try tamperedManifest.authenticate(publicKey: Base64URL.encode(updateKey.publicKey.x963Representation))
    }
    expectThrow("Untrusted signing key rejects update") { try signed.authenticate() }
    var corrupt=manifest; corrupt.sha256=String(repeating: "0", count: 64)
    expectThrow("Tampered archive rejected before extraction") { _ = try UpdateService.stage(archive: archive, manifest: corrupt, destination: current) }
    expectThrow("Mismatched bundle version rejected") { try UpdateService.validateBundle(current, version: "99.0", currentApp: current) }
    let futureSystem = root.appendingPathComponent("Future-system.app")
    try manager.copyItem(at: current, to: futureSystem)
    var futureInfo = info
    futureInfo["LSMinimumSystemVersion"] = "99.0"
    try PropertyListSerialization.data(fromPropertyList: futureInfo, format: .xml, options: 0).write(to: futureSystem.appendingPathComponent("Contents/Info.plist"))
    do {
        try UpdateService.validateBundle(futureSystem, version: version, currentApp: current)
        fatalError("Accepted unsupported macOS requirement")
    } catch UpdateError.invalidBundle {
        expect(true, "Update requiring newer macOS rejected before signature checks or replacement")
    }
    let invalid=root.appendingPathComponent("invalid/Zephyr.app")
    try manager.createDirectory(at: invalid, withIntermediateDirectories: true)
    expectThrow("Empty directory named Zephyr.app rejected") { try UpdateService.validateBundle(invalid, version: version, currentApp: current) }
    let tampered=root.appendingPathComponent("Tampered.app")
    try manager.copyItem(at: current, to: tampered)
    try Data("altered".utf8).write(to: tampered.appendingPathComponent("Contents/Resources/AppIcon.icns"))
    expectThrow("Tampered sealed resources fail code signature verification") { try UpdateService.validateBundle(tampered, version: version, currentApp: current) }
    for scenario in ["success", "missing-candidate", "launch-failure"] {
        let dir=root.appendingPathComponent(scenario)
        try manager.createDirectory(at: dir, withIntermediateDirectories: false)
        let destination=dir.appendingPathComponent("Zephyr's App.app")
        let candidate=dir.appendingPathComponent("Candidate.app")
        try manager.createDirectory(at: destination, withIntermediateDirectories: false)
        try Data("old".utf8).write(to: destination.appendingPathComponent("marker"))
        if scenario != "missing-candidate" {
            try manager.createDirectory(at: candidate, withIntermediateDirectories: false)
            try Data("new".utf8).write(to: candidate.appendingPathComponent("marker"))
        }
        let update=PreparedUpdate(destination: destination, candidate: candidate, directory: dir)
        let launcher=scenario == "launch-failure" ? "/usr/bin/false" : "/usr/bin/true"
        let script=update.replacementScript(parentPID: 2_000_000_000, launcher: launcher)
        try script.write(to: update.script, atomically: true, encoding: .utf8)
        let process=Process(); process.executableURL=URL(fileURLWithPath: "/bin/sh"); process.arguments=[update.script.path]
        try process.run(); process.waitUntilExit()
        let marker=try String(contentsOf: destination.appendingPathComponent("marker"), encoding: .utf8)
        if scenario == "success" {
            expect(process.terminationStatus == 0 && marker == "new", "Replacement installs new app with quoted paths")
            expect(manager.fileExists(atPath: update.backup.path), "Successful replacement keeps previous version")
        } else {
            expect(process.terminationStatus != 0 && marker == "old", "Rollback restores original after \(scenario)")
        }
    }
}

@main enum RegressionTests {
    @MainActor static func main() async throws {
        setbuf(stdout, nil)
        if CommandLine.arguments.count == 2 && CommandLine.arguments[1] == "--temperatures" {
            try testTemperaturePreferences()
            print("\(passed) temperature preference checks passed")
            return
        }
        if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--server" {
            exit(HelperServer(path: CommandLine.arguments[2], control: FanControlService(controller: FakeController())).run())
        }
        guard CommandLine.arguments.count == 3 else { fatalError("Expected scratch directory and built app") }
        try await testManualControl()
        testSMC()
        testSensorCompatibility()
        testEnforcement()
        await testModel()
        try testTemperaturePreferences()
        try testUpdates(root: URL(fileURLWithPath: CommandLine.arguments[1]), app: URL(fileURLWithPath: CommandLine.arguments[2]))
        print("\(passed) regression checks passed")
    }
}
