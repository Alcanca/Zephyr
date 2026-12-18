import Foundation

enum MacHardware {
    static func modelIdentifier() -> String {
        var size = 0
        guard sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 1 else { return "" }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname("hw.model", &bytes, &size, nil, 0) == 0 else { return "" }
        return String(cString: bytes)
    }

    static func isKnownFanless(_ identifier: String) -> Bool {
        // Exact hardware IDs, never a broad "MacBookAir" prefix (Intel Airs have fans).
        // Apple model catalog: https://support.apple.com/en-gb/102869
        ["MacBookAir10,1", "Mac14,2", "Mac14,15", "Mac15,12", "Mac15,13",
         "Mac16,12", "Mac16,13", "Mac17,3", "Mac17,4", "MacBook10,1"].contains(identifier)
    }
}

struct FanReading: Equatable, Codable {
    var id: Int
    var actual: Double?
    var target: Double
    var minimum: Double
    var maximum: Double
    var automatic: Bool?
    var canSetManually = true

    var speed: Double? {
        actual.map { max(0, $0) }
    }

    var percent: Double {
        let span = maximum - minimum
        guard span > 1 else { return 1 }
        let reported = target >= minimum ? target : (speed ?? minimum)
        let basis = automatic == true ? (speed ?? minimum) : reported
        return min(1, max(0, (basis - minimum) / span))
    }
}

struct SMCRaw {
    var key: String
    var dataSize: UInt32
    var dataType: String
    var bytes: [UInt8]
}

final class SMCController: FanControlling {
    private let lock = NSLock()
    private var cachedTemperatureKeys: [String]?
    private var lastDiscovery: TimeInterval = -.infinity
    private let uptime: () -> TimeInterval
    private let knownFanless: Bool

    init(uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         modelIdentifier: () -> String = MacHardware.modelIdentifier) {
        self.uptime = uptime
        knownFanless = MacHardware.isKnownFanless(modelIdentifier())
    }

    func resetAfterWake() {
        lock.lock()
        defer { lock.unlock() }
        zephyr_smc_close()
        cachedTemperatureKeys = nil
    }

    func reportedFanCount() -> Int? {
        lock.lock()
        defer { lock.unlock() }
        guard open() == 0 else { return knownFanless ? 0 : nil }
        return fanCount()
    }

    func fans() -> [FanReading] {
        lock.lock()
        defer { lock.unlock() }
        guard open() == 0, let count = fanCount(), count > 0 else { return [] }
        let force = readNumber("FS! ")
        var result: [FanReading] = []
        for id in 0..<Int(count) {
            let range = speedRange(id)
            let minimum = range?.minimum ?? 0
            let maximum = range?.maximum ?? 0
            let actual = readNumber("F\(id)Ac").flatMap { (0..<100_000).contains($0) ? $0 : nil }
            let target = readNumber("F\(id)Tg") ?? actual ?? minimum
            let rawTarget = readRaw("F\(id)Tg")
            let targetType = rawTarget?.dataType ?? ""
            let automatic = isAutomatic(id: id, targetType: targetType, forceBits: force)
            let supportedTarget = (targetType == "flt " && (rawTarget?.bytes.count ?? 0) >= 4) ||
                (targetType == "fpe2" && (rawTarget?.bytes.count ?? 0) >= 2)
            result.append(FanReading(id: id, actual: actual, target: target, minimum: minimum, maximum: maximum, automatic: automatic, canSetManually: range != nil && supportedTarget && automatic != nil))
        }
        return result
    }

    func temperatureMap() -> [String: Double] {
        lock.lock()
        defer { lock.unlock() }
        guard open() == 0 else { return [:] }
        let now = uptime()
        let discoveryInterval: TimeInterval = cachedTemperatureKeys?.isEmpty == true ? 5 : 60
        if cachedTemperatureKeys == nil || now - lastDiscovery >= discoveryInterval {
            let discovered = discoverTemperatureKeys()
            // A temporary enumeration failure must not discard working sensors.
            if !discovered.isEmpty || cachedTemperatureKeys == nil { cachedTemperatureKeys = discovered }
            lastDiscovery = now
        }
        var values: [String: Double] = [:]
        for key in cachedTemperatureKeys ?? [] {
            if let raw = readRaw(key), Self.isTemperatureType(raw.dataType),
               let value = Self.decode(raw), Self.isValidTemperature(value) {
                values[key] = value
            }
        }
        return values
    }

    private func speedRange(_ id: Int) -> (minimum: Double, maximum: Double)? {
        guard let minimum = readNumber("F\(id)Mn"), let maximum = readNumber("F\(id)Mx"),
              minimum >= 0, maximum > minimum, maximum < 16_384 else { return nil }
        return (minimum, maximum)
    }

    static func isValidTemperature(_ value: Double) -> Bool {
        // Zero is commonly an inactive SMC channel; retain cool and critical readings.
        value.isFinite && value > 0 && value <= 150
    }

    private static func isTemperatureType(_ type: String) -> Bool {
        type == "flt " || type.hasPrefix("sp") || type.hasPrefix("fp")
    }

    func setManual(percent: Double) -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard percent.isFinite else { return "Invalid fan speed." }
        guard open() == 0 else { return "The SMC is not available." }
        guard let count = fanCount() else { return "Could not read the fan count." }
        guard count > 0 else { return "This Mac has no fans." }
        let clamped = min(1, max(0, percent))
        // Validate every target before changing any mode.
        for id in 0..<count {
            guard let minimum = readNumber("F\(id)Mn"), let maximum = readNumber("F\(id)Mx"),
                  minimum >= 0, maximum > minimum, maximum < 16_384,
                  let target = readRaw("F\(id)Tg"),
                  (target.dataType == "flt " && target.bytes.count >= 4) ||
                  (target.dataType == "fpe2" && target.bytes.count >= 2) else {
                return "Fan \(id + 1) has no supported speed range or target."
            }
        }
        func recover(_ error: String) -> String {
            if let recovery = setAutomaticUnlocked(count: count) {
                return "\(error) Automatic recovery also failed: \(recovery)"
            }
            return "\(error) Restored automatic control."
        }
        let silicon = readRaw("F0Tg")?.dataType == "flt "
        for id in 0..<count {
            guard readRaw("F\(id)Tg")?.dataType == (silicon ? "flt " : "fpe2") else {
                return "This Mac has an unsupported combination of fan controls."
            }
        }
        if silicon {
            for id in 0..<count {
                if let error = forceSilicon(id) { return recover(error) }
            }
        } else if let error = forceIntel(count: count) {
            return recover(error)
        }
        for id in 0..<count {
            if let error = writeTarget(id: id, percent: clamped) { return recover(error) }
        }
        let targetType = silicon ? "flt " : "fpe2"
        guard untilSettled({
            let force = self.readNumber("FS! ")
            for id in 0..<count {
                guard self.isAutomatic(id: id, targetType: targetType, forceBits: force) == false,
                      let low = self.readNumber("F\(id)Mn"), let high = self.readNumber("F\(id)Mx"),
                      let target = self.readNumber("F\(id)Tg"),
                      abs(target - (low + (high - low) * clamped).rounded()) <= 1 else { return false }
            }
            return true
        }) else {
            let force = readNumber("FS! ")
            for id in 0..<count {
                guard isAutomatic(id: id, targetType: targetType, forceBits: force) == false else {
                    return recover("Fan \(id + 1) did not confirm manual control.")
                }
                return recover("Fan \(id + 1) did not confirm the requested speed.")
            }
            return recover("The fans did not confirm the requested speed.")
        }
        return nil
    }

    func setAutomatic() -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard open() == 0 else { return "The SMC is not available." }
        guard let count = fanCount() else { return "Could not read the fan count." }
        guard count > 0 else { return "This Mac has no fans." }
        return setAutomaticUnlocked(count: count)
    }

    private func fanCount() -> Int? {
        guard let count = readNumber("FNum"), count >= 0, count <= 10, count.rounded() == count else { return knownFanless ? 0 : nil }
        return Int(count)
    }

    private func setAutomaticUnlocked(count: Int) -> String? {
        var errors: [String] = []
        // Recovery does not require a readable target or speed range.
        let silicon = readRaw("F0Tg")?.dataType == "flt "
        if var test = readRaw("Ftst"), test.bytes[0] != 0 {
            test.bytes[0] = 0
            if let error = writeRaw(test) { errors.append(error) }
        }
        let hasForce = readRaw("FS! ") != nil
        if var force = readRaw("FS! ") {
            force.bytes = Array(repeating: 0, count: force.bytes.count)
            if let error = writeRaw(force) { errors.append(error) }
        }
        for id in 0..<count {
            if var mode = readRaw(fanModeKey(id)) {
                mode.bytes[0] = 0
                if let error = writeRaw(mode) { errors.append(error) }
            } else if silicon || !hasForce {
                errors.append("Could not read fan \(id + 1) mode.")
            }
        }
        if errors.isEmpty {
            let targetType = silicon ? "flt " : "fpe2"
            let confirmed = untilSettled {
                let force = self.readNumber("FS! ")
                for id in 0..<count {
                    if self.isAutomatic(id: id, targetType: targetType, forceBits: force) != true { return false }
                }
                return true
            }
            if !confirmed {
                let force = readNumber("FS! ")
                for id in 0..<count where isAutomatic(id: id, targetType: targetType, forceBits: force) != true {
                    errors.append("Fan \(id + 1) did not confirm automatic control.")
                }
            }
        }
        return errors.isEmpty ? nil : errors.joined(separator: " ")
    }

    /// The SMC accepts a fan write before the new mode or target is visible.
    private func untilSettled(_ ready: () -> Bool) -> Bool {
        for attempt in 0..<11 {
            if ready() { return true }
            if attempt < 10 { usleep(200_000) }
        }
        return false
    }

    private func open() -> Int32 {
        zephyr_smc_open()
    }

    private func discoverTemperatureKeys() -> [String] {
        guard let total = readNumber("#KEY"), total > 0, total < 65_536, total.rounded() == total else { return [] }
        var keys = Set<String>()
        var buffer = [CChar](repeating: 0, count: 5)
        for index in 0..<Int(total) {
            if zephyr_smc_key_at(Int32(index), &buffer) != 0 { continue }
            let bytes = buffer.prefix(4).map { UInt8(bitPattern: $0) }
            guard bytes.allSatisfy({ $0 >= 32 && $0 < 127 }) else { continue }
            let key = String(bytes: bytes, encoding: .utf8) ?? ""
            guard key.count == 4, key.hasPrefix("T") else { continue }
            // Keep inactive/unreadable keys so later samples can recover them.
            keys.insert(key)
        }
        return keys.sorted()
    }

    private func isAutomatic(id: Int, targetType: String, forceBits: Double?) -> Bool? {
        if targetType == "flt " || targetType.isEmpty {
            if let mode = readNumber(fanModeKey(id)) { return Self.automaticMode(mode) }
            if targetType == "flt " { return nil }
        }
        if let forceBits, forceBits >= 0, forceBits <= Double(UInt16.max), forceBits.rounded() == forceBits {
            return (Int(forceBits) & (1 << id)) == 0
        }
        if let mode = readNumber(fanModeKey(id)) {
            return Self.automaticMode(mode)
        }
        return nil
    }

    private func fanModeKey(_ id: Int) -> String {
        if readRaw("F\(id)md") != nil { return "F\(id)md" }
        return "F\(id)Md"
    }

    private static func automaticMode(_ value: Double) -> Bool? {
        if value == 0 || value == 3 { return true }
        if value == 1 { return false }
        return nil
    }

    private func forceSilicon(_ id: Int) -> String? {
        let key = fanModeKey(id)
        guard var mode = readRaw(key) else { return "Fan \(id + 1) has no manual control." }
        if mode.bytes[0] == 1 { return nil }
        mode.bytes[0] = 1
        if writeRaw(mode) == nil { return nil }
        guard var test = readRaw("Ftst"), test.dataSize > 0 else {
            return "Could not take control of fan \(id + 1)."
        }
        if test.bytes[0] != 1 {
            test.bytes[0] = 1
            if let error = writeRaw(test, attempts: 40) { return error }
            usleep(3_000_000)
        }
        guard var again = readRaw(key) else { return "Could not read fan \(id + 1)." }
        again.bytes[0] = 1
        return writeRaw(again, attempts: 40)
    }

    private func forceIntel(count: Int) -> String? {
        let forceValue = readRaw("FS! ")
        let hasForce = (forceValue?.bytes.count ?? 0) >= (count > 8 ? 2 : 1)
        // Some Intel models expose both per-fan modes and the force mask.
        for id in 0..<count {
            if var mode = readRaw(fanModeKey(id)) {
                mode.bytes[0] = 1
                if let error = writeRaw(mode) { return error }
            } else if !hasForce {
                return "Fan \(id + 1) has no manual control."
            }
        }
        if var force = forceValue, hasForce {
            let mask = UInt16((1 << count) - 1)
            if force.bytes.count >= 2 {
                force.bytes[0] = UInt8(mask >> 8)
                force.bytes[1] = UInt8(mask & 0xff)
            } else {
                force.bytes[0] = UInt8(mask)
            }
            return writeRaw(force)
        }
        return nil
    }

    private func writeTarget(id: Int, percent: Double) -> String? {
        guard let minimum = readNumber("F\(id)Mn"), let maximum = readNumber("F\(id)Mx"),
              minimum >= 0, maximum > minimum, maximum < 16_384 else {
            return "Fan \(id + 1) has no speed range."
        }
        let rpm = Int((minimum + (maximum - minimum) * percent).rounded())
        let clamped = Int(min(maximum, max(minimum, Double(rpm))))
        guard var value = readRaw("F\(id)Tg") else { return "Fan \(id + 1) has no target." }
        if value.dataType == "flt ", value.bytes.count >= 4 {
            var bits = Float(clamped).bitPattern.littleEndian
            for index in 0..<4 {
                value.bytes[index] = UInt8(bits & 0xff)
                bits >>= 8
            }
        } else if value.dataType == "fpe2", value.bytes.count >= 2 {
            let encoded = UInt16(clamped << 2)
            value.bytes[0] = UInt8(encoded >> 8)
            value.bytes[1] = UInt8(encoded & 0xff)
        } else {
            return "Unsupported fan data on this Mac."
        }
        return writeRaw(value)
    }

    private func readNumber(_ key: String) -> Double? {
        guard let raw = readRaw(key), let value = Self.decode(raw), value.isFinite else { return nil }
        return value
    }

    private func readRaw(_ key: String) -> SMCRaw? {
        let utf = Array(key.utf8)
        guard utf.count == 4 else { return nil }
        var cKey = [CChar](repeating: 0, count: 5)
        for index in 0..<4 {
            cKey[index] = CChar(bitPattern: utf[index])
        }
        var raw = ZephyrSMCVal()
        guard zephyr_smc_read(cKey, &raw) == 0, raw.ok != 0, raw.dataSize > 0, raw.dataSize <= 32 else { return nil }
        let typeBytes = withUnsafeBytes(of: raw.dataType) { Array($0.prefix(4)) }
        let type = String(bytes: typeBytes, encoding: .utf8) ?? ""
        let size = Int(raw.dataSize)
        let bytes = withUnsafeBytes(of: raw.bytes) { Array($0.prefix(size)) }
        return SMCRaw(key: key, dataSize: raw.dataSize, dataType: type, bytes: bytes)
    }

    private func writeRaw(_ raw: SMCRaw, attempts: Int = 8) -> String? {
        var value = ZephyrSMCVal()
        let utf = Array(raw.key.utf8)
        guard utf.count == 4 else { return "Bad SMC key." }
        withUnsafeMutableBytes(of: &value.key) { buffer in
            for index in 0..<4 { buffer[index] = utf[index] }
        }
        value.dataSize = raw.dataSize
        value.ok = 1
        let type = Array(raw.dataType.utf8)
        withUnsafeMutableBytes(of: &value.dataType) { buffer in
            for index in 0..<min(4, type.count) { buffer[index] = type[index] }
        }
        let payload = raw.bytes
        withUnsafeMutableBytes(of: &value.bytes) { buffer in
            for index in 0..<min(buffer.count, payload.count) {
                buffer[index] = payload[index]
            }
        }
        var last = 0
        for attempt in 0..<attempts {
            last = Int(zephyr_smc_write(&value))
            if last == 0 { return nil }
            if attempt + 1 < attempts { usleep(30_000) }
        }
        return "The SMC rejected the fan change (\(last))."
    }

    static func decode(_ raw: SMCRaw) -> Double? {
        let b = raw.bytes
        guard !b.isEmpty else { return nil }
        switch raw.dataType {
        case "ui8 ", "flag":
            return Double(b[0])
        case "si8 ": return Double(Int8(bitPattern: b[0]))
        case "ui16":
            guard b.count >= 2 else { return nil }
            return Double(UInt16(b[0]) << 8 | UInt16(b[1]))
        case "si16":
            guard b.count >= 2 else { return nil }
            return Double(Int16(bitPattern: UInt16(b[0]) << 8 | UInt16(b[1])))
        case "ui32", "si32":
            guard b.count >= 4 else { return nil }
            let value = UInt32(b[0]) << 24 | UInt32(b[1]) << 16 | UInt32(b[2]) << 8 | UInt32(b[3])
            return raw.dataType == "si32" ? Double(Int32(bitPattern: value)) : Double(value)
        case "flt ":
            guard b.count >= 4 else { return nil }
            let bits = UInt32(b[0]) | UInt32(b[1]) << 8 | UInt32(b[2]) << 16 | UInt32(b[3]) << 24
            return Double(Float(bitPattern: bits))
        default:
            let type = Array(raw.dataType.utf8)
            guard type.count == 4, b.count >= 2,
                  type[1] == 112,
                  type[0] == 115 || type[0] == 102,
                  let integer = Int(String(UnicodeScalar(type[2])), radix: 16),
                  let fraction = Int(String(UnicodeScalar(type[3])), radix: 16),
                  integer + fraction == (type[0] == 115 ? 15 : 16) else { return nil }
            let bits = UInt16(b[0]) << 8 | UInt16(b[1])
            let value = type[0] == 115 ? Double(Int16(bitPattern: bits)) : Double(bits)
            return value / Double(1 << fraction)
        }
    }
}
