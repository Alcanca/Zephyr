import Foundation

struct TempRow: Identifiable, Equatable {
    var id: String { title }
    var title: String
    var celsius: Double
}

struct ThermalSnapshot {
    var groups: [TempRow]
    var fans: [FanReading]
    var fanCount: Int? = nil
    var sensors: [TemperatureReading] = []
}

struct TemperatureReading: Identifiable, Equatable, Codable {
    var id: String { key }
    var key: String
    var celsius: Double
}

// All access to the controller is confined to queue, including synchronous snapshots.
final class ThermalMonitor: @unchecked Sendable {
    static let shared = ThermalMonitor()
    private let queue = DispatchQueue(label: "com.alcanca.zephyr.smc")
    private let smc = SMCController()

    func resetAfterWake() {
        queue.async { self.smc.resetAfterWake() }
    }

    private func snapshot() -> ThermalSnapshot {
        var values = smc.temperatureMap()
        var readings = [ZephyrHIDReading](repeating: ZephyrHIDReading(), count: 512)
        let count = zephyr_hid_temperatures(&readings, Int32(readings.count))
        for reading in readings.prefix(Int(count)) {
            let key = withUnsafeBytes(of: reading.name) { buffer in
                String(bytes: buffer.prefix { $0 != 0 }, encoding: .utf8) ?? ""
            }
            if !key.isEmpty && SMCController.isValidTemperature(reading.celsius) { values[key] = reading.celsius }
        }
        return ThermalSnapshot(groups: Self.groups(from: values), fans: smc.fans(),
                               fanCount: smc.reportedFanCount(),
                               sensors: values.map { TemperatureReading(key: $0.key, celsius: $0.value) }.sorted { $0.key < $1.key })
    }

    func sample() -> ThermalSnapshot {
        queue.sync {
            snapshot()
        }
    }

    func sampleAsync() async -> ThermalSnapshot {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: self.snapshot())
            }
        }
    }

    static func groups(from temps: [String: Double], appleSilicon: Bool = ChipName.isAppleSilicon,
                       chip: String = ChipName.current()) -> [TempRow] {
        // Each component shows the mean of its own sensors, as Activity Monitor style
        // tools do. The single hottest channel of a group overstates what the part
        // is running at, and one stray probe would otherwise set the whole reading.
        var readings: [String: [Double]] = [:]
        for (key, value) in temps where SMCController.isValidTemperature(value) {
            readings[sensorGroup(key, appleSilicon: appleSilicon, chip: chip), default: []].append(value)
        }
        return ["CPU", "GPU", "Memory", "Storage", "Battery", "System", "Other sensors"].compactMap { title in
            guard let values = readings[title], !values.isEmpty else { return nil }
            return TempRow(title: title, celsius: values.reduce(0, +) / Double(values.count))
        }
    }

    static func sensorGroup(_ key: String, appleSilicon: Bool, chip: String = ChipName.current()) -> String {
        if key.hasPrefix("HID:") {
            if ["HID:pACC", "HID:eACC", "HID:CPU"].contains(where: key.hasPrefix) { return "CPU" }
            if key.hasPrefix("HID:GPU") { return "GPU" }
            if key.hasPrefix("HID:NAND") { return "Storage" }
            if key.hasPrefix("HID:gas gauge battery") { return "Battery" }
            if key.hasPrefix("HID:PMU tdie") || key.hasPrefix("HID:SOC") { return "System" }
            return "Other sensors"
        }
        // M3 uses Tf for both CPU and GPU; broad prefix matching mislabels it.
        let m3GPU: Set<String> = ["Tf14", "Tf18", "Tf19", "Tf1A", "Tf24", "Tf28", "Tf29", "Tf2A"]
        let m3CPU: Set<String> = ["Tf04", "Tf09", "Tf0A", "Tf0B", "Tf0D", "Tf0E", "Tf44", "Tf49", "Tf4A", "Tf4B", "Tf4D", "Tf4E"]
        // TG is the GPU on Intel but the battery gas gauge on Apple Silicon.
        if appleSilicon && key.hasPrefix("TG") { return "Battery" }
        if key == "TCGC" || key.hasPrefix("TG") || (appleSilicon && (key.hasPrefix("Tg") || m3GPU.contains(key))) { return "GPU" }
        // Apple Silicon reports its cores under Tp/Te/Tf. TC keys there are charger and
        // aggregate channels (TCHP, TCMb) that read far from the cores themselves.
        if appleSilicon && key.hasPrefix("TC") { return "Other sensors" }
        if key.hasPrefix("TC") || (appleSilicon && (key.hasPrefix("Tp") || key.hasPrefix("Te") || m3CPU.contains(key))) { return "CPU" }
        if key == "TMVR" { return "Other sensors" } // Memory voltage regulator, not the memory.
        if appleSilicon && key.hasPrefix("Tm") {
            // M5 Pro and Max report their performance cores under Tm and have no memory sensor.
            if ["M5 Pro", "M5 Max", "M5 Ultra"].contains(where: chip.contains) { return "CPU" }
            return ["M1", "M2", "M3", "M4", "M5"].contains(where: chip.contains) ? "Memory" : "Other sensors"
        }
        if key.hasPrefix("TM") { return "Memory" }
        if key.hasPrefix("TH") || (appleSilicon && key.hasPrefix("TN")) { return "Storage" }
        if key.hasPrefix("TB") && key.hasSuffix("T") { return "Battery" }
        if ["TA", "TW", "TL", "TI", "TT", "TZ", "Th"].contains(where: key.hasPrefix) || (!appleSilicon && (key.hasPrefix("TN") || key == "Tm0P" || key == "Tp0P")) { return "System" }
        return "Other sensors"
    }
}
