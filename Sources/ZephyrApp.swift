import AppKit
import Combine
import ServiceManagement
import SwiftUI

enum ChipName {
    static var isAppleSilicon: Bool {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("sysctl.proc_translated", &value, &size, nil, 0) == 0 && value == 1 { return true }
        value = 0
        size = MemoryLayout<Int32>.size
        return sysctlbyname("hw.optional.arm64", &value, &size, nil, 0) == 0 && value == 1
    }

    static func current() -> String {
        var size = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0 else { return "" }
        guard size > 1 else { return "" }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("machdep.cpu.brand_string", &buffer, &size, nil, 0) == 0 else { return "" }
        var text = String(cString: buffer)
        if let range = text.range(of: " @") {
            text = String(text[..<range.lowerBound])
        }
        for token in ["(R)", "(TM)", " CPU"] {
            text = text.replacingOccurrences(of: token, with: "")
        }
        return text.replacingOccurrences(of: "  ", with: " ").trimmingCharacters(in: .whitespaces)
    }
}

struct TemperatureBand: Codable, Equatable, Identifiable {
    var id: UUID
    var upTo: Int
    var word: String

    static let starter: [TemperatureBand] = [
        TemperatureBand(id: UUID(), upTo: 40, word: "Calm"),
        TemperatureBand(id: UUID(), upTo: 60, word: "Healthy"),
        TemperatureBand(id: UUID(), upTo: 75, word: "Warm"),
        TemperatureBand(id: UUID(), upTo: 85, word: "Strained"),
        TemperatureBand(id: UUID(), upTo: 120, word: "Critical"),
    ]

    static func caption(for celsius: Double, bands: [TemperatureBand]) -> String {
        let usable = bands
            .sorted { $0.upTo < $1.upTo }
            .map { (upTo: $0.upTo, word: $0.word.trimmingCharacters(in: .whitespacesAndNewlines)) }
            .filter { !$0.word.isEmpty }
        guard let match = usable.first(where: { celsius <= Double($0.upTo) }) ?? usable.last else { return "" }
        return match.word
    }

    static func details(from bands: [TemperatureBand], unit: TemperatureUnit = .celsius) -> [ScaleDetail] {
        bands
            .sorted { $0.upTo < $1.upTo }
            .map { (upTo: $0.upTo, word: $0.word.trimmingCharacters(in: .whitespacesAndNewlines)) }
            .filter { !$0.word.isEmpty }
            .enumerated()
            .map { ScaleDetail(id: $0.offset, label: "≤ \(unit.threshold($0.element.upTo))", word: $0.element.word) }
    }
}

struct CustomMode: Codable, Equatable, Identifiable {
    var id: UUID
    var name: String
    var bands: [TemperatureBand]

    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Custom" : trimmed
    }

    func caption(for celsius: Double) -> String {
        TemperatureBand.caption(for: celsius, bands: bands)
    }

    func details(unit: TemperatureUnit = .celsius) -> [ScaleDetail] {
        TemperatureBand.details(from: bands, unit: unit)
    }
}

struct ScaleDetail: Identifiable, Equatable {
    var id: Int
    var label: String
    var word: String
}

enum TemperatureWords: String, CaseIterable, Identifiable {
    case heat
    case health
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .heat: return "Heat"
        case .health: return "Health"
        case .custom: return "Custom"
        }
    }

    func word(for celsius: Double) -> String {
        for rule in rules {
            if let below = rule.below {
                if celsius < Double(below) { return rule.word }
            } else {
                return rule.word
            }
        }
        return ""
    }

    func details(unit: TemperatureUnit = .celsius) -> [ScaleDetail] {
        var lines: [ScaleDetail] = []
        var previous: Int?
        for rule in rules {
            if let below = rule.below {
                lines.append(ScaleDetail(id: lines.count, label: "Under \(unit.threshold(below))", word: rule.word))
                previous = below
            } else if let previous {
                lines.append(ScaleDetail(id: lines.count, label: "\(unit.threshold(previous)) and above", word: rule.word))
            }
        }
        return lines
    }

    private var rules: [(below: Int?, word: String)] {
        switch self {
        case .heat:
            return [(below: 35, word: "Cool"), (below: 45, word: "Mild"), (below: 55, word: "Warm"), (below: 70, word: "Hot"), (below: 85, word: "Very hot"), (below: nil, word: "Critical")]
        case .health:
            return [(below: 40, word: "Calm"), (below: 60, word: "Healthy"), (below: 75, word: "Warm"), (below: 85, word: "Strained"), (below: nil, word: "Critical")]
        case .custom:
            return []
        }
    }
}

enum PanelAppearance: String, CaseIterable, Identifiable {
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
}

enum MenuBarIcon: String, CaseIterable, Identifiable {
    case fan
    case thermometer
    case wind
    case none

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fan: return "Fan"
        case .thermometer: return "Thermometer"
        case .wind: return "Wind"
        case .none: return "None"
        }
    }
}

enum MenuBarArtwork {
    static func image(for icon: MenuBarIcon, side: CGFloat = 18) -> NSImage? {
        let draw: ((NSRect) -> Bool)?
        switch icon {
        case .fan: draw = fan
        case .thermometer: draw = thermometer
        case .wind: draw = wind
        case .none: draw = nil
        }
        guard let draw else { return nil }
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false, drawingHandler: draw)
        image.isTemplate = true
        return image
    }

    private static func fan(_ rect: NSRect) -> Bool {
        NSColor.black.setFill()
        let center = NSPoint(x: rect.midX, y: rect.midY)
        let length = rect.width * 0.34
        let width = rect.width * 0.15
        for index in 0..<3 {
            let path = NSBezierPath(
                roundedRect: NSRect(x: -width / 2, y: rect.width * 0.08, width: width, height: length),
                xRadius: width / 2,
                yRadius: width / 2
            )
            var transform = AffineTransform.identity
            transform.translate(x: center.x, y: center.y)
            transform.rotate(byRadians: CGFloat(index) * 2 * .pi / 3 - .pi / 2)
            path.transform(using: transform)
            path.fill()
        }
        let hub = rect.width * 0.19
        NSBezierPath(ovalIn: NSRect(x: center.x - hub / 2, y: center.y - hub / 2, width: hub, height: hub)).fill()
        return true
    }

    private static func thermometer(_ rect: NSRect) -> Bool {
        NSColor.black.setFill()
        let bulbDiameter = rect.width * 0.46
        let bulb = NSRect(
            x: rect.midX - bulbDiameter / 2,
            y: rect.minY + rect.height * 0.04,
            width: bulbDiameter,
            height: bulbDiameter
        )
        let stemWidth = rect.width * 0.18
        let stem = NSRect(
            x: rect.midX - stemWidth / 2,
            y: bulb.midY,
            width: stemWidth,
            height: rect.maxY - bulb.midY - rect.height * 0.06
        )
        NSBezierPath(roundedRect: stem, xRadius: stemWidth / 2, yRadius: stemWidth / 2).fill()
        NSBezierPath(ovalIn: bulb).fill()
        return true
    }

    private static func wind(_ rect: NSRect) -> Bool {
        NSColor.black.setStroke()
        func line(yFactor: CGFloat, start: CGFloat, end: CGFloat, lift: CGFloat) {
            let path = NSBezierPath()
            path.lineWidth = max(1.5, rect.width * 0.09)
            path.lineCapStyle = .round
            let y = rect.minY + rect.height * yFactor
            let x0 = rect.minX + rect.width * start
            let x1 = rect.minX + rect.width * end
            path.move(to: NSPoint(x: x0, y: y))
            path.curve(
                to: NSPoint(x: x1, y: y),
                controlPoint1: NSPoint(x: x0 + (x1 - x0) * 0.35, y: y + rect.height * lift),
                controlPoint2: NSPoint(x: x0 + (x1 - x0) * 0.7, y: y - rect.height * lift * 0.25)
            )
            path.stroke()
        }
        line(yFactor: 0.74, start: 0.06, end: 0.94, lift: 0.18)
        line(yFactor: 0.48, start: 0.06, end: 0.72, lift: -0.16)
        line(yFactor: 0.24, start: 0.2, end: 0.94, lift: 0.14)
        return true
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var model: ZephyrModel!
    private var monitor: Any?
    private var modelObserver: AnyCancellable?
    private var wakeObserver: NSObjectProtocol?
    #if ZEPHYR_SANDBOX
    private var qaWindow: NSWindow?
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        model = ZephyrModel()
        model.start()
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            ThermalMonitor.shared.resetAfterWake()
            Task { @MainActor in self?.model.refreshAfterWake() }
        }
        popover = NSPopover()
        popover.behavior = .applicationDefined
        let host = NSHostingController(rootView: ContentView(model: model))
        if #available(macOS 13, *) {
            host.sizingOptions = .preferredContentSize
        }
        popover.contentViewController = host

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.imagePosition = .imageLeading
            button.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium)
            button.target = self
            button.action = #selector(togglePopover)
        }
        modelObserver = model.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.updateTitle()
                }
            }
        }
        updateTitle()
        applyLaunchFanCommand()
        #if ZEPHYR_SANDBOX
        // The same live model/view in a normal window lets native QA tools inspect
        // persistence and updates. This code is absent from production.
        NSApp.setActivationPolicy(.regular)
        let qaHost = NSHostingController(rootView: ContentView(model: model))
        let height = min(800, (NSScreen.main?.visibleFrame.height ?? 900) - 80)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: height),
                              styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "Zephyr QA · sandbox"
        window.isReleasedWhenClosed = false
        window.contentViewController = qaHost
        window.center()
        window.makeKeyAndOrderFront(nil)
        qaWindow = window
        NSApp.activate(ignoringOtherApps: true)
        #else
        if CommandLine.arguments.contains("--show") { togglePopover() }
        #endif
    }

    private func applyLaunchFanCommand() {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--set-percent"), index + 1 < arguments.count,
              let value = Double(arguments[index + 1]), value.isFinite else { return }
        let percent = min(1, max(0, value))
        Task {
            let result = await FanCommandClient.send(String(format: "SET %.4f", percent))
            let text: String
            switch result {
            case .reply(let reply):
                text = reply ?? "no-reply"
                if reply == "OK" {
                    await MainActor.run { self.model.adoptManualControl(percent: percent) }
                }
            case .needsInstallation: text = "needs-installation"
            }
            try? text.write(to: URL(fileURLWithPath: "/tmp/zephyr-fan-command-result.txt"), atomically: true, encoding: .utf8)
            fputs("zephyr-fan-command \(text)\n", stderr)
        }
    }

    @objc private func togglePopover() {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            closePopover()
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            MainActor.assumeIsolated {
                self.applyChrome()
            }
            monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                guard let self else { return }
                let point = NSEvent.mouseLocation
                let hitThisApp = NSApp.windows.contains { window in
                    window.isVisible && window.frame.contains(point)
                }
                if hitThisApp { return }
                self.closePopover()
            }
        }
    }

    private func closePopover() {
        popover.performClose(nil)
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.model.showingSettings = false
                self?.model.showAppMenu = false
                ScalePopupController.shared.dismiss()
            }
        }
    }

    @MainActor
    private func updateTitle() {
        guard let button = statusItem.button else { return }
        var parts: [String] = []
        if model.showTemperature, let celsius = model.primaryTemperatureCelsius {
            parts.append(model.temperatureUnit.text(celsius))
        } else if model.showTemperature, model.isTemperaturePinned {
            parts.append("N/A")
        }
        if model.showStatus, let celsius = model.primaryTemperatureCelsius {
            let status = model.caption(for: celsius)
            if !status.isEmpty {
                parts.append(status)
            }
        }
        if model.showMode, let mode = model.modeLabel {
            parts.append(mode)
        }
        if parts.isEmpty, model.menuBarIcon == .none {
            parts.append("Zephyr")
        }
        button.image = MenuBarArtwork.image(for: model.menuBarIcon)
        button.title = parts.isEmpty ? "" : " " + parts.joined(separator: "  ")
        switch model.modeLabel {
        case "Manual":
            button.toolTip = "Zephyr. Manual fan control."
        case "Automatic":
            button.toolTip = "Zephyr. Automatic fan control."
        default:
            button.toolTip = "Zephyr"
        }
        let reading = model.primaryTemperatureCelsius.map { model.temperatureUnit.text($0) } ?? "Unavailable"
        button.toolTip = (button.toolTip ?? "Zephyr") + "\n\(model.primaryTemperatureTitle): \(reading)"
        applyChrome()
    }

    @MainActor
    private func applyChrome() {
        let dark = model.panelAppearance == .dark
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        popover.appearance = appearance
        guard let view = popover.contentViewController?.view else { return }
        view.appearance = appearance
        var node: NSView? = view
        while let current = node {
            current.appearance = appearance
            if model.glass {
                current.wantsLayer = true
                current.layer?.backgroundColor = NSColor.clear.cgColor
                if let effect = current as? NSVisualEffectView {
                    effect.appearance = appearance
                    effect.state = .active
                    effect.blendingMode = .behindWindow
                    effect.material = dark ? .hudWindow : .popover
                }
            }
            node = current.superview
        }
        guard let window = view.window else { return }
        window.appearance = appearance
        if model.glass {
            window.isOpaque = false
            window.backgroundColor = .clear
        } else if !window.isOpaque {
            window.isOpaque = true
            window.backgroundColor = dark
                ? NSColor(srgbRed: 0.067, green: 0.067, blue: 0.075, alpha: 1)
                : NSColor(srgbRed: 0.965, green: 0.965, blue: 0.97, alpha: 1)
        }
    }
}

@MainActor
private func writeSnapshot(to path: String) {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    NSApp.appearance = NSAppearance(named: .darkAqua)
    let model = ZephyrModel()
    let snapshot = ThermalMonitor.shared.sample()
    model.chip = ChipName.current()
    model.groups = snapshot.groups
    model.fans = snapshot.fans
    model.fanCount = snapshot.fanCount
    model.sensors = snapshot.sensors
    model.manual = snapshot.fans.contains { $0.automatic != true }
    if !snapshot.fans.isEmpty {
        model.percent = snapshot.fans.reduce(0) { $0 + $1.percent } / Double(snapshot.fans.count)
    }
    model.openAtLogin = false
    if CommandLine.arguments.contains("--settings") {
        model.showingSettings = true
    }
    if CommandLine.arguments.contains("--solid") { model.glass = false }
    let view = ContentView(model: model, showingSensors: CommandLine.arguments.contains("--all-sensors"))
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
    let renderer = ImageRenderer(content: view)
    renderer.scale = 2
    renderer.proposedSize = ProposedViewSize(width: 300, height: nil)
    guard let image = renderer.nsImage,
          let tiff = image.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else {
        fputs("snapshot failed\n", stderr)
        exit(1)
    }
    do {
        try png.write(to: URL(fileURLWithPath: path))
    } catch {
        fputs("snapshot write failed\n", stderr)
        exit(1)
    }
}

#if !ZEPHYR_TESTING
@main
enum ZephyrMain {
    static func main() {
        if CommandLine.arguments.contains("--diagnostics") {
            let snapshot = ThermalMonitor.shared.sample()
            struct Diagnostics: Encodable {
                var chip: String
                var modelIdentifier: String
                var operatingSystem: String
                var fanCount: Int?
                var fans: [FanReading]
                var sensors: [TemperatureReading]
            }
            let report = Diagnostics(chip: ChipName.current(), modelIdentifier: MacHardware.modelIdentifier(), operatingSystem: ProcessInfo.processInfo.operatingSystemVersionString,
                                     fanCount: snapshot.fanCount, fans: snapshot.fans, sensors: snapshot.sensors)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            do {
                let data = try encoder.encode(report)
                FileHandle.standardOutput.write(data)
                FileHandle.standardOutput.write(Data("\n".utf8))
            } catch {
                fputs("diagnostics failed\n", stderr)
                exit(1)
            }
            return
        }
        if let index = CommandLine.arguments.firstIndex(of: "--snapshot"),
           CommandLine.arguments.indices.contains(index + 1) {
            let path = CommandLine.arguments[index + 1]
            MainActor.assumeIsolated {
                writeSnapshot(to: path)
            }
            exit(0)
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
#endif
