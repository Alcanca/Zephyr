import AppKit
import SwiftUI

// Uses a real hosting window so ScrollView/LazyVStack are laid out before capture.
// ImageRenderer alone does not render the lazily hosted sensor list.
@main
enum VisualChecks {
    @MainActor static func main() throws {
        guard CommandLine.arguments.count == 3 else { fatalError("Expected diagnostics and output directory") }
        struct Diagnostics: Decodable {
            var chip: String
            var fanCount: Int?
            var fans: [FanReading]
            var sensors: [TemperatureReading]
        }
        let report = try JSONDecoder().decode(Diagnostics.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
        let output = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.applicationIconImage = NSImage(contentsOfFile: "build/Zephyr.app/Contents/Resources/AppIcon.icns")
        for scenario in ["standard", "fahrenheit-simple", "fahrenheit-advanced", "settings-fahrenheit", "fan-info", "sensors", "compact", "pin-cpu", "pin-unavailable", "settings", "settings-advanced", "settings-light", "sensor-picker", "fanless", "unavailable", "unsupported"] {
            let suite = "com.alcanca.zephyr.visual.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            let model = ZephyrModel(command: { _ in fatalError("Visual checks must never control real hardware") }, sample: { ThermalSnapshot(groups: [], fans: []) }, defaults: defaults)
            model.setAdvancedMode(["sensors", "compact", "settings-advanced", "sensor-picker", "unsupported", "pin-cpu", "pin-unavailable", "fahrenheit-advanced"].contains(scenario))
            if scenario.contains("fahrenheit") { model.setTemperatureUnit(.fahrenheit) }
            if scenario == "pin-cpu" { model.pinTemperature(.group("CPU")) }
            if scenario == "pin-unavailable" { model.pinTemperature(.sensor("TC-missing")) }
            if scenario.hasPrefix("settings") { model.showingSettings = true }
            model.chip = report.chip
            model.glass = false
            model.panelAppearance = scenario == "settings-light" ? .light : .dark
            model.sensors = report.sensors
            model.groups = ThermalMonitor.groups(from: Dictionary(uniqueKeysWithValues: report.sensors.map { ($0.key, $0.celsius) }))
            model.fans = report.fans
            model.fanCount = report.fanCount
            model.manual = report.fans.contains { $0.automatic != true }
            model.percent = report.fans.isEmpty ? 1 : report.fans.reduce(0) { $0 + $1.percent } / Double(report.fans.count)
            if scenario == "fanless" { model.fans = []; model.fanCount = 0 }
            if scenario == "unavailable" { model.fans = []; model.fanCount = nil; model.sensors = []; model.groups = [] }
            if scenario == "unsupported" { model.fans = report.fans.map { var fan = $0; fan.canSetManually = false; return fan } }
            let content: AnyView
            if scenario == "sensor-picker" {
                content = AnyView(SensorPickerView(model: model, onSelect: {}).background(Color(nsColor: .windowBackgroundColor)))
            } else {
                content = AnyView(ContentView(model: model, showingSensors: scenario == "sensors" || scenario == "compact" || scenario == "fahrenheit-advanced", maximumHeight: scenario == "compact" ? 420 : nil))
            }
            let host = NSHostingView(rootView: content.environment(\.colorScheme, scenario == "settings-light" ? .light : .dark))
            host.setFrameSize(NSSize(width: 300, height: 1))
            host.layoutSubtreeIfNeeded()
            let size = host.fittingSize
            if scenario == "compact" { precondition(size.height <= 420, "Panel exceeds available viewport") }
            let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: 100, y: 100), size: size), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: scenario == "settings-light" ? .aqua : .darkAqua)
            window.contentView = host
            window.orderFront(nil)
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            var hoverTarget: FanHoverTrackingView?
            func trackingView(in view: NSView) -> FanHoverTrackingView? {
                if let target = view as? FanHoverTrackingView, target.window != nil, !target.isHiddenOrHasHiddenAncestor, !target.visibleRect.isEmpty, host.bounds.intersects(target.convert(target.bounds, to: host)) { return target }
                return view.subviews.lazy.compactMap { trackingView(in: $0) }.first
            }
            if scenario == "fan-info" {
                guard let target = trackingView(in: host) else { fatalError("Missing fan hover target") }
                print("Hover target bounds: \(target.bounds), visible: \(target.visibleRect), position: \(target.convert(target.bounds, to: host))")
                target.updateTrackingAreas()
                precondition(target.trackingAreas.contains { $0.options.contains(.activeAlways) }, "Hover requires a key window")
                let entered = NSEvent.enterExitEvent(with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0,
                                                    windowNumber: window.windowNumber, context: nil, eventNumber: 1, trackingNumber: 0, userData: nil)!
                target.mouseEntered(with: entered)
                hoverTarget = target
                RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            }
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { fatalError("No view bitmap") }
            host.cacheDisplay(in: host.bounds, to: bitmap)
            guard let png = bitmap.representation(using: .png, properties: [:]) else { fatalError("No PNG") }
            try png.write(to: output.appendingPathComponent("native-\(scenario).png"))
            if let hoverTarget {
                let exited = NSEvent.enterExitEvent(with: .mouseExited, location: .zero, modifierFlags: [], timestamp: 0,
                                                   windowNumber: window.windowNumber, context: nil, eventNumber: 2, trackingNumber: 0, userData: nil)!
                hoverTarget.mouseExited(with: exited)
                RunLoop.main.run(until: Date().addingTimeInterval(0.2))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent("native-fan-info-dismissed.png"))
                print("Verified native hover enter/exit event path")
            }
            window.close()
            print("Rendered \(scenario): \(Int(size.width))×\(Int(size.height))")
        }
    }
}
