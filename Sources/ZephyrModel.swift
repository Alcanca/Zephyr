import AppKit
import Combine
import ServiceManagement

@MainActor
final class ZephyrModel: ObservableObject {
    @Published var chip = ""
    @Published var groups: [TempRow] = []
    @Published var fans: [FanReading] = []
    @Published var fanCount: Int?
    @Published var sensors: [TemperatureReading] = [] {
        didSet { updateSensorStatistics() }
    }
    @Published private(set) var sensorSummaries: [SensorSummary] = []
    @Published private(set) var sensorRanges: [String: TemperatureRange] = [:]
    @Published private(set) var advancedMode: Bool
    @Published private(set) var temperatureUnit: TemperatureUnit
    @Published private(set) var temperatureSelection: TemperatureSelection
    @Published var manual = false
    @Published var percent: Double = 1
    @Published var message: String?
    @Published var openAtLogin = false
    @Published var menuBarIcon: MenuBarIcon
    @Published var showTemperature: Bool
    @Published var showMode: Bool
    @Published var showStatus: Bool
    @Published var panelAppearance: PanelAppearance
    @Published var glass: Bool
    @Published var temperatureWords: TemperatureWords
    @Published var customModes: [CustomMode]
    @Published var activeCustomMode: UUID?
    @Published var showingSettings = false
    @Published var showAppMenu = false
    @Published var settingsNote: String?
    @Published var updateVersion: String?
    @Published var updateProgress: Double?
    private var updateManifest: UpdateManifest?
    @Published private(set) var controlPending = false
    private let command: (String) async -> FanCommandResult
    private let install: () -> String?
    private let sample: () async -> ThermalSnapshot
    private let defaults: UserDefaults
    private var lastManualHeartbeat = Date.distantPast
    private var ownsManualControl = false

    init(
        command: @escaping (String) async -> FanCommandResult = FanCommandClient.send,
        install: @escaping () -> String? = HelperInstaller.install,
        sample: @escaping () async -> ThermalSnapshot = ThermalMonitor.shared.sampleAsync,
        defaults: UserDefaults = ZephyrEnvironment.defaults
    ) {
        self.command = command
        self.install = install
        self.sample = sample
        self.defaults = defaults
        advancedMode = defaults.bool(forKey: "advancedMode")
        temperatureUnit = TemperatureUnit(rawValue: defaults.string(forKey: "temperatureUnit") ?? "") ?? .celsius
        temperatureSelection = defaults.data(forKey: "temperatureSelection")
            .flatMap { try? JSONDecoder().decode(TemperatureSelection.self, from: $0) } ?? .hottest
        menuBarIcon = MenuBarIcon(rawValue: defaults.string(forKey: "menuBarIcon") ?? "") ?? .fan
        showTemperature = defaults.object(forKey: "showTemperature") as? Bool ?? true
        showMode = defaults.object(forKey: "showMode") as? Bool ?? true
        showStatus = defaults.object(forKey: "showStatus") as? Bool ?? true
        panelAppearance = PanelAppearance(rawValue: defaults.string(forKey: "panelAppearance") ?? "") ?? .dark
        glass = defaults.object(forKey: "glass") as? Bool ?? false
        temperatureWords = TemperatureWords(rawValue: defaults.string(forKey: "temperatureWords") ?? "") ?? .health
        let storedModes = defaults.data(forKey: "customModes") != nil
        customModes = Self.loadModes(from: defaults)
        if let raw = defaults.string(forKey: "activeCustomMode"),
           let id = UUID(uuidString: raw),
           customModes.contains(where: { $0.id == id }) {
            activeCustomMode = id
        } else {
            activeCustomMode = customModes.first?.id
        }
        if temperatureWords == .custom && activeCustomMode == nil {
            temperatureWords = .health
            defaults.set(TemperatureWords.health.rawValue, forKey: "temperatureWords")
        }
        if !storedModes {
            saveModes()
        }
    }

    var visibleGroups: [TempRow] {
        advancedMode ? groups : groups.filter { $0.title != "Other sensors" }
    }

    /// Unclassified channels (voltage regulators, aggregates) are not a component
    /// temperature, so they never drive the headline reading.
    var componentGroups: [TempRow] {
        let named = groups.filter { $0.title != "Other sensors" }
        return named.isEmpty ? groups : named
    }

    var hottest: Int? { componentGroups.map(\.celsius).max().map { Int($0.rounded()) } }

    var effectiveTemperatureSelection: TemperatureSelection {
        if advancedMode { return temperatureSelection }
        return groups.contains { $0.title == "CPU" } ? .group("CPU") : .hottest
    }

    var isTemperaturePinned: Bool { advancedMode && temperatureSelection != .hottest }

    var primaryTemperatureCelsius: Double? {
        switch effectiveTemperatureSelection {
        case .hottest: return componentGroups.map(\.celsius).max()
        case .group(let name): return groups.first { $0.title == name }?.celsius
        case .sensor(let key): return sensorSummaries.first { $0.id == key }?.celsius
        }
    }

    var primaryTemperature: Int? { primaryTemperatureCelsius.map { Int($0.rounded()) } }
    var primaryTemperatureTitle: String { effectiveTemperatureSelection.title }

    func setTemperatureUnit(_ unit: TemperatureUnit) {
        temperatureUnit = unit
        defaults.set(unit.rawValue, forKey: "temperatureUnit")
    }

    func setAdvancedMode(_ enabled: Bool) {
        advancedMode = enabled
        defaults.set(enabled, forKey: "advancedMode")
    }

    func pinTemperature(_ selection: TemperatureSelection) {
        guard advancedMode else { return }
        temperatureSelection = selection
        if let data = try? JSONEncoder().encode(selection) { defaults.set(data, forKey: "temperatureSelection") }
    }

    func resetTemperatureRanges() {
        sensorRanges = Dictionary(uniqueKeysWithValues: sensorSummaries.map {
            ($0.id, TemperatureRange(minimum: $0.celsius, maximum: $0.celsius))
        })
    }

    private func updateSensorStatistics() {
        sensorSummaries = SensorSummary.collect(sensors)
        var ranges = sensorRanges
        for sensor in sensorSummaries {
            var range = ranges[sensor.id] ?? TemperatureRange(minimum: sensor.celsius, maximum: sensor.celsius)
            range.include(sensor.celsius)
            ranges[sensor.id] = range
        }
        if ranges.count > 4096 {
            let active = Set(sensorSummaries.map(\.id))
            ranges = ranges.filter { active.contains($0.key) }
        }
        sensorRanges = ranges
    }

    var modeLabel: String? {
        guard !fans.isEmpty else { return nil }
        if controlPending { return "Applying…" }
        guard fans.allSatisfy({ $0.automatic != nil }) else { return "Unknown" }
        if fans.allSatisfy({ $0.automatic == true }) { return "Automatic" }
        if fans.allSatisfy({ $0.automatic == false }) { return "Manual" }
        return "Mixed"
    }

    var canControlManually: Bool {
        !fans.isEmpty && fans.allSatisfy(\.canSetManually)
    }

    var fanAvailabilityText: String {
        fanCount == 0 ? "This Mac has no fans." : "Fan readings are unavailable on this Mac."
    }

    var rangeLabel: (low: String, high: String) {
        guard let first = fans.first else { return ("Min", "Max") }
        let same = fans.allSatisfy { Int($0.minimum) == Int(first.minimum) && Int($0.maximum) == Int(first.maximum) }
        guard same else { return ("Min", "Max") }
        return (digits(first.minimum), digits(first.maximum))
    }

    private var timer: Timer?
    private var sendItem: DispatchWorkItem?
    private var pendingCommand: String?
    private var commandTask: Task<Void, Never>?
    private var refreshing = false
    private var generation: UInt64 = 0
    private var sampleGeneration: UInt64 = 0
    private var lastUpdateCheck = Date.distantPast
    private var automaticUpdateVersion: String?

    func start() {
        guard timer == nil else { return }
        chip = ChipName.current()
        openAtLogin = SMAppService.mainApp.status == .enabled
        refresh()
        checkForUpdate()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.refresh()
                #if !ZEPHYR_TESTING
                if Date().timeIntervalSince(self.lastUpdateCheck) >= 3600 {
                    self.checkForUpdate()
                }
                if self.ownsManualControl, self.manual, !self.controlPending,
                   Date().timeIntervalSince(self.lastManualHeartbeat) >= 15 {
                    self.lastManualHeartbeat = Date()
                    self.enqueue(String(format: "SET %.4f", self.percent))
                }
                #endif
            }
        }
    }

    func refreshAfterWake() {
        // Invalidate pre-wake samples without abandoning an in-flight fan command.
        sampleGeneration &+= 1
        refresh()
    }

    func checkForUpdate() {
        lastUpdateCheck = Date()
        let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        Task { [weak self] in
            guard let manifest = try? await UpdateService.check(currentVersion: current) else { return }
            guard let self else { return }
            self.updateVersion = manifest.version
            self.updateManifest = manifest
            #if !ZEPHYR_TESTING
            guard self.automaticUpdateVersion != manifest.version else { return }
            self.automaticUpdateVersion = manifest.version
            self.installUpdate()
            #endif
        }
    }

    func installUpdate() {
        guard updateProgress == nil, let manifest = updateManifest else { return }
        updateProgress = 0
        let destination = Bundle.main.bundleURL
        Task { [weak self] in
            do {
                let prepared = try await UpdateService.prepare(manifest: manifest, destination: destination)
                // Release manual fan control before the updater quits the process.
                if self?.ownsManualControl == true {
                    guard let self, case .reply("OK") = await self.command("AUTO") else { throw UpdateError.replacement }
                }
                try await Task.detached(priority: .utility) { try prepared.launchReplacement() }.value
                NSApp.terminate(nil)
            } catch {
                self?.updateProgress = nil
                self?.message = "The update could not be installed: \(error.localizedDescription)"
            }
        }
    }

    func userSetPercent(_ value: Double) {
        guard value.isFinite, canControlManually else { return }
        percent = min(1, max(0, value))
        controlPending = true
        generation &+= 1
        message = nil
        sendItem?.cancel()
        // Discard an older queued slider value while the new value is debouncing.
        pendingCommand = nil
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.sendItem = nil
            self.enqueue(String(format: "SET %.4f", self.percent))
        }
        sendItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: item)
    }

    func adoptManualControl(percent value: Double) {
        guard value.isFinite else { return }
        percent = min(1, max(0, value))
        manual = true
        ownsManualControl = true
        lastManualHeartbeat = Date()
    }

    func useAutomatic() {
        ownsManualControl = false
        guard !fans.isEmpty else { return }
        sendItem?.cancel()
        sendItem = nil
        generation &+= 1
        message = nil
        enqueue("AUTO")
    }

    func setOpenAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            openAtLogin = SMAppService.mainApp.status == .enabled
            settingsNote = nil
        } catch {
            openAtLogin = SMAppService.mainApp.status == .enabled
            settingsNote = "Open at login could not be changed."
        }
    }

    func setMenuBarIcon(_ icon: MenuBarIcon) {
        menuBarIcon = icon
        defaults.set(icon.rawValue, forKey: "menuBarIcon")
    }

    func setShowTemperature(_ enabled: Bool) {
        showTemperature = enabled
        defaults.set(enabled, forKey: "showTemperature")
    }

    func setShowMode(_ enabled: Bool) {
        showMode = enabled
        defaults.set(enabled, forKey: "showMode")
    }

    func setShowStatus(_ enabled: Bool) {
        showStatus = enabled
        defaults.set(enabled, forKey: "showStatus")
    }

    func setPanelAppearance(_ appearance: PanelAppearance) {
        panelAppearance = appearance
        defaults.set(appearance.rawValue, forKey: "panelAppearance")
    }

    func setGlass(_ enabled: Bool) {
        glass = enabled
        defaults.set(enabled, forKey: "glass")
    }

    func setTemperatureWords(_ words: TemperatureWords) {
        temperatureWords = words
        defaults.set(words.rawValue, forKey: "temperatureWords")
    }

    func selectCustomMode(_ id: UUID) {
        guard customModes.contains(where: { $0.id == id }) else { return }
        activeCustomMode = id
        temperatureWords = .custom
        defaults.set(TemperatureWords.custom.rawValue, forKey: "temperatureWords")
        saveModes()
    }

    func addCustomMode() {
        var name = "Custom"
        let taken = Set(customModes.map(\.displayName))
        var number = 2
        while taken.contains(name) {
            name = "Custom \(number)"
            number += 1
        }
        let mode = CustomMode(id: UUID(), name: name, bands: TemperatureBand.starter)
        customModes.append(mode)
        activeCustomMode = mode.id
        temperatureWords = .custom
        defaults.set(TemperatureWords.custom.rawValue, forKey: "temperatureWords")
        saveModes()
    }

    func removeCustomMode(_ id: UUID) {
        customModes.removeAll { $0.id == id }
        if activeCustomMode == id {
            activeCustomMode = customModes.first?.id
            if activeCustomMode == nil && temperatureWords == .custom {
                temperatureWords = .health
                defaults.set(TemperatureWords.health.rawValue, forKey: "temperatureWords")
            }
        }
        saveModes()
    }

    func renameCustomMode(_ id: UUID, name: String) {
        guard let index = customModes.firstIndex(where: { $0.id == id }) else { return }
        customModes[index].name = String(name.prefix(24))
        saveModes()
    }

    func updateBand(_ id: UUID, mode: UUID, upTo: Int? = nil, word: String? = nil) {
        guard let modeIndex = customModes.firstIndex(where: { $0.id == mode }),
              let index = customModes[modeIndex].bands.firstIndex(where: { $0.id == id }) else { return }
        if let upTo {
            customModes[modeIndex].bands[index].upTo = min(200, max(0, upTo))
        }
        if let word {
            customModes[modeIndex].bands[index].word = String(word.prefix(24))
        }
        saveModes()
    }

    func addBand(to mode: UUID) {
        guard let modeIndex = customModes.firstIndex(where: { $0.id == mode }) else { return }
        let last = min(200, max(0, customModes[modeIndex].bands.map(\.upTo).max() ?? 30))
        let next = min(200, last + 10)
        customModes[modeIndex].bands.append(TemperatureBand(id: UUID(), upTo: next, word: ""))
        saveModes()
    }

    func removeBand(_ id: UUID, from mode: UUID) {
        guard let modeIndex = customModes.firstIndex(where: { $0.id == mode }),
              customModes[modeIndex].bands.count > 1 else { return }
        customModes[modeIndex].bands.removeAll { $0.id == id }
        saveModes()
    }

    func caption(for celsius: Double) -> String {
        if temperatureWords == .custom, let activeCustomMode,
           let mode = customModes.first(where: { $0.id == activeCustomMode }) {
            return mode.caption(for: celsius)
        }
        return temperatureWords.word(for: celsius)
    }

    private func saveModes() {
        if let data = try? JSONEncoder().encode(customModes) {
            defaults.set(data, forKey: "customModes")
        }
        if let activeCustomMode {
            defaults.set(activeCustomMode.uuidString, forKey: "activeCustomMode")
        } else {
            defaults.removeObject(forKey: "activeCustomMode")
        }
    }

    private static func loadModes(from defaults: UserDefaults) -> [CustomMode] {
        if let data = defaults.data(forKey: "customModes"),
           let modes = try? JSONDecoder().decode([CustomMode].self, from: data) {
            var modeIDs = Set<UUID>()
            return modes.map { mode in
                var mode = mode
                if !modeIDs.insert(mode.id).inserted { mode.id = UUID() }
                mode.name = String(mode.name.prefix(24))
                var bandIDs = Set<UUID>()
                mode.bands = mode.bands.map { band in
                    var band = band
                    if !bandIDs.insert(band.id).inserted { band.id = UUID() }
                    band.upTo = min(200, max(0, band.upTo))
                    band.word = String(band.word.prefix(24))
                    return band
                }
                if mode.bands.isEmpty {
                    mode.bands = [TemperatureBand(id: UUID(), upTo: 40, word: "")]
                }
                return mode
            }
        }
        return [CustomMode(id: UUID(), name: "Custom", bands: loadBands(from: defaults))]
    }

    private static func loadBands(from defaults: UserDefaults) -> [TemperatureBand] {
        if let data = defaults.data(forKey: "customBands"),
           let bands = try? JSONDecoder().decode([TemperatureBand].self, from: data),
           !bands.isEmpty {
            return bands
        }
        let legacy = defaults.string(forKey: "customTemperatureWord")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !legacy.isEmpty {
            return [TemperatureBand(id: UUID(), upTo: 200, word: legacy)]
        }
        return TemperatureBand.starter
    }

    private func refresh() {
        guard !refreshing else { return }
        refreshing = true
        let requestedGeneration = generation
        let requestedSampleGeneration = sampleGeneration
        Task { [weak self] in
            guard let self else { return }
            let snapshot = await sample()
            refreshing = false
            guard requestedGeneration == generation, requestedSampleGeneration == sampleGeneration else { return }
            apply(snapshot)
        }
    }

    private func apply(_ snapshot: ThermalSnapshot) {
        groups = snapshot.groups
        fans = snapshot.fans
        fanCount = snapshot.fanCount
        sensors = snapshot.sensors
        guard !controlPending else { return }
        manual = fans.contains { $0.automatic != true }
        if !manual { ownsManualControl = false }
        percent = averagePercent(fans)
    }

    private func averagePercent(_ fans: [FanReading]) -> Double {
        guard !fans.isEmpty else { return 1 }
        return fans.reduce(0) { $0 + $1.percent } / Double(fans.count)
    }

    private func enqueue(_ value: String) {
        controlPending = true
        pendingCommand = value
        guard commandTask == nil else { return }
        commandTask = Task { [weak self] in
            guard let self else { return }
            while let value = pendingCommand {
                pendingCommand = nil
                let requestedGeneration = generation
                var result = await command(value)
                if case .needsInstallation = result {
                    message = "Waiting for approval…"
                    if let failure = install() {
                        result = .reply("ERR " + failure)
                    } else {
                        // Installation can run a nested event loop; honour the newest choice.
                        if pendingCommand != nil || requestedGeneration != generation { continue }
                        result = await command(value)
                    }
                }
                guard pendingCommand == nil, sendItem == nil, requestedGeneration == generation else { continue }
                switch result {
                case .reply(let reply):
                    ownsManualControl = reply == "OK" && value.hasPrefix("SET ")
                    if reply == "OK" { message = nil }
                    else if let reply, reply.hasPrefix("ERR ") { message = String(reply.dropFirst(4)) }
                    else { message = "Fan control did not respond." }
                case .needsInstallation:
                    message = "Fan control did not start."
                }
                let snapshot = await sample()
                guard pendingCommand == nil, sendItem == nil, requestedGeneration == generation else { continue }
                // Invalidate reads that began before the command completed.
                generation &+= 1
                controlPending = false
                apply(snapshot)
            }
            commandTask = nil
        }
    }

    private func digits(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "en_US")
        return formatter.string(from: NSNumber(value: Int(value.rounded()))) ?? "\(Int(value.rounded()))"
    }
}
