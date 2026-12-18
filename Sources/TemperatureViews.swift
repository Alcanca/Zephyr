import AppKit
import SwiftUI

struct TemperatureSettingsView: View {
    @ObservedObject var model: ZephyrModel
    @State private var showingSensors = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Advanced mode")
                Spacer()
                Toggle("Advanced mode", isOn: Binding(get: { model.advancedMode }, set: model.setAdvancedMode))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            .font(.system(size: 13))
            HStack {
                Text("Temperature unit").font(.system(size: 13))
                Spacer()
                Menu {
                    ForEach(TemperatureUnit.allCases) { unit in
                        Button { model.setTemperatureUnit(unit) } label: {
                            if model.temperatureUnit == unit { Label(unit.title, systemImage: "checkmark") }
                            else { Text(unit.title) }
                        }
                    }
                } label: {
                    Text(model.temperatureUnit.symbol).font(.system(size: 12))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityLabel("Temperature unit: \(model.temperatureUnit.title)")
            }
            if model.advancedMode {
                HStack(spacing: 8) {
                    Text("Pinned temperature")
                        .font(.system(size: 13))
                        .lineLimit(1)
                        .layoutPriority(1)
                    Spacer(minLength: 0)
                    Menu {
                        selectionItem(.hottest)
                        Divider()
                        ForEach(model.visibleGroups) { group in selectionItem(.group(group.title)) }
                        if case .group(let name) = model.temperatureSelection,
                           !model.visibleGroups.contains(where: { $0.title == name }) {
                            selectionItem(model.temperatureSelection)
                        }
                        if case .sensor = model.temperatureSelection { selectionItem(model.temperatureSelection) }
                        if model.advancedMode {
                            Divider()
                            Button("Choose sensor…") { showingSensors = true }
                        }
                    } label: {
                        Text(model.primaryTemperatureTitle)
                            .font(.system(size: 12))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 140, alignment: .trailing)
                    .help(model.primaryTemperatureTitle)
                    .accessibilityLabel("Pinned temperature: \(model.primaryTemperatureTitle)")
                    .popover(isPresented: $showingSensors, arrowEdge: .trailing) {
                        SensorPickerView(model: model) { showingSensors = false }
                            .preferredColorScheme(model.panelAppearance == .dark ? .dark : .light)
                    }
                }
            }
        }
        .onChange(of: model.advancedMode) { advanced in
            if !advanced { showingSensors = false }
        }
    }

    private func selectionItem(_ selection: TemperatureSelection) -> some View {
        Button { model.pinTemperature(selection) } label: {
            if model.temperatureSelection == selection {
                Label(selection.title, systemImage: "checkmark")
            } else { Text(selection.title) }
        }
    }
}

struct TemperatureThresholdField: View {
    @Binding var celsius: Int
    var unit: TemperatureUnit
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("0", text: $draft)
            .focused($focused)
            .onAppear(perform: resetDraft)
            .onChange(of: celsius) { _ in if !focused { resetDraft() } }
            .onChange(of: unit) { _ in resetDraft() }
            .onChange(of: focused) { editing in if !editing { commit() } }
            .onSubmit(commit)
            .onDisappear(perform: commit)
            .accessibilityLabel("Temperature threshold in \(unit.title)")
    }

    private func resetDraft() {
        draft = formatted(celsius)
    }

    private func formatted(_ value: Int) -> String {
        unit.value(fromCelsius: Double(value)).formatted(.number.precision(.fractionLength(0...1)).grouping(.never))
    }

    private func commit() {
        if let value = Double(draft.replacingOccurrences(of: ",", with: ".")), value.isFinite {
            let converted = unit.celsius(from: value)
            if converted.isFinite {
                let saved = Int(min(200, max(0, converted.rounded())))
                celsius = saved
                // A computed Binding may still read the previous render's value.
                // Use the committed value so blur/disappearance cannot undo it.
                draft = formatted(saved)
                return
            }
        }
        resetDraft()
    }
}

struct AdvancedSensorsView: View {
    @ObservedObject var model: ZephyrModel

    var body: some View {
        let smc = model.sensors.filter { !$0.key.hasPrefix("HID:") }.count
        let hid = model.sensors.count - smc
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(smc) SMC · \(hid) HID")
                Spacer(minLength: 8)
                Text("Every 2 s")
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            SensorBrowserView(model: model, showRanges: true)
            HStack {
                Text("Session min / max")
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Button("Reset", action: model.resetTemperatureRanges)
                    .buttonStyle(.plain)
                    .accessibilityLabel("Reset temperature minimum and maximum")
            }
            .font(.system(size: 11))
            Text("Matching HID channels share a name and show the hottest reading. Sources can overlap.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct SensorBrowserView: View {
    @ObservedObject var model: ZephyrModel
    var showRanges: Bool
    @State private var search = ""
    @State private var hoveredSensor: String?
    @FocusState private var searchFocused: Bool

    private var filteredSensors: [SensorSummary] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return model.sensorSummaries }
        return model.sensorSummaries.filter {
            $0.name.localizedCaseInsensitiveContains(query) || $0.source.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("Find a sensor", text: $search)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .focused($searchFocused)
                    .accessibilityLabel("Search temperature sensors")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(searchFocused ? 0.28 : 0.1), lineWidth: 1)
            }
            FadingVerticalScroll {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if filteredSensors.isEmpty {
                        Text(model.sensorSummaries.isEmpty ? "No readings available" : "No matching sensors")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 8)
                    }
                    ForEach(filteredSensors) { sensor in
                        sensorRow(sensor)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: showRanges ? 196 : 150)
        }
    }

    private func sensorRow(_ sensor: SensorSummary) -> some View {
        let pinned = model.temperatureSelection == .sensor(sensor.id)
        return Button {
            model.pinTemperature(pinned ? .hottest : .sensor(sensor.id))
        } label: {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(sensor.name)
                        .font(.system(size: 13))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(sensor.name)
                    HStack(spacing: 6) {
                        Text(sensor.source)
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule(style: .continuous).fill(Color.primary.opacity(0.08)))
                        if sensor.channelCount > 1 {
                            Text("Hottest of \(sensor.channelCount)")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    if showRanges, let range = model.sensorRanges[sensor.id] {
                        Text("\(model.temperatureUnit.text(range.minimum, decimals: 1)) – \(model.temperatureUnit.text(range.maximum, decimals: 1))")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                Text(model.temperatureUnit.text(sensor.celsius, decimals: 1))
                    .font(.system(size: 13, weight: .medium))
                    .monospacedDigit()
                Image(systemName: pinned ? "pin.fill" : "pin")
                    .font(.system(size: 11))
                    .foregroundStyle(pinned ? Color.primary : Color.secondary)
                    .frame(width: 16, height: 16)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(pinned ? 0.1 : (hoveredSensor == sensor.id ? 0.06 : 0)))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering { hoveredSensor = sensor.id }
            else if hoveredSensor == sensor.id { hoveredSensor = nil }
        }
        .accessibilityLabel("\(pinned ? "Unpin" : "Pin") \(sensor.name), \(model.temperatureUnit.text(sensor.celsius, decimals: 1))")
    }
}

struct FanInfoAnchors: PreferenceKey {
    static var defaultValue: [Int: Anchor<CGRect>] = [:]
    static func reduce(value: inout [Int: Anchor<CGRect>], nextValue: () -> [Int: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

struct FanHoverArea: NSViewRepresentable {
    var onHoverChange: (Bool) -> Void

    func makeNSView(context: Context) -> FanHoverTrackingView {
        FanHoverTrackingView()
    }

    func updateNSView(_ view: FanHoverTrackingView, context: Context) {
        view.onHoverChange = onHoverChange
    }

    static func dismantleNSView(_ view: FanHoverTrackingView, coordinator: ()) {
        view.onHoverChange = { _ in }
    }
}

final class FanHoverTrackingView: NSView {
    var onHoverChange: (Bool) -> Void = { _ in }
    private var area: NSTrackingArea?

    override func updateTrackingAreas() {
        if let area { removeTrackingArea(area) }
        // SwiftUI's backing view can report a visibleRect larger than its bounds.
        // Track just the icon, not the surrounding menu-bar panel.
        let visibleBounds = bounds.intersection(visibleRect)
        let area = NSTrackingArea(rect: visibleBounds.isNull ? .zero : visibleBounds,
                                  options: [.mouseEnteredAndExited, .activeAlways],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        self.area = area
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) { onHoverChange(true) }
    override func mouseExited(with event: NSEvent) { onHoverChange(false) }
    // Only track the pointer; leave clicks and keyboard activation to the button.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

struct FanInfoView: View {
    var fan: FanReading
    var onHoverChange: (Bool) -> Void

    var body: some View {
        Button { onHoverChange(true) } label: {
            Image(systemName: "info.circle")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(FanHoverArea(onHoverChange: onHoverChange))
        .anchorPreference(key: FanInfoAnchors.self, value: .bounds) { [fan.id: $0] }
        .accessibilityLabel("Fan \(fan.id + 1) information")
        .accessibilityValue(details)
    }

    private var details: String {
        let mode = fan.automatic.map { $0 ? "Automatic" : "Manual" } ?? "Unknown mode"
        guard fan.canSetManually else {
            return "Fan \(fan.id + 1) · \(mode)\nManual range or control unavailable"
        }
        return String(format: "Fan %d · %@\nTarget: %.0f rpm\nMinimum: %.0f rpm\nMaximum: %.0f rpm",
                      fan.id + 1, mode, fan.target, fan.minimum, fan.maximum)
    }
}

struct FanInfoTooltip: View {
    var fan: FanReading

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Fan \(fan.id + 1)").font(.system(size: 12, weight: .semibold))
            row("Mode", fan.automatic.map { $0 ? "Automatic" : "Manual" } ?? "Unknown")
            if fan.canSetManually {
                row("Target", String(format: "%.0f rpm", fan.target))
                row("Minimum", String(format: "%.0f rpm", fan.minimum))
                row("Maximum", String(format: "%.0f rpm", fan.maximum))
            } else {
                Text("Manual range or control unavailable")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(width: 220)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.12)))
        .shadow(color: .black.opacity(0.2), radius: 10, y: 3)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit()
        }
        .font(.system(size: 11))
    }
}

struct SensorPickerView: View {
    @ObservedObject var model: ZephyrModel
    var onSelect: () -> Void
    @State private var search = ""
    @State private var hoveredSensor: String?
    @FocusState private var searchFocused: Bool

    private var matches: [SensorSummary] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.sensorSummaries.filter {
            query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.source.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Choose sensor").font(.system(size: 13, weight: .semibold))
                Spacer()
                Button(action: onSelect) { Image(systemName: "xmark") }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close sensor selection")
            }
            TextField("Search sensors", text: $search)
                .textFieldStyle(.roundedBorder)
                .focused($searchFocused)
            FadingVerticalScroll {
                LazyVStack(spacing: 4) {
                    if matches.isEmpty {
                        Text("No matching sensors").font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    ForEach(matches) { sensor in
                        Button {
                            model.pinTemperature(.sensor(sensor.id))
                            onSelect()
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark")
                                    .opacity(model.temperatureSelection == .sensor(sensor.id) ? 1 : 0)
                                    .frame(width: 12)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(sensor.name).font(.system(size: 12)).lineLimit(2)
                                    Text(sensor.source + (sensor.channelCount > 1 ? " · highest of \(sensor.channelCount)" : ""))
                                        .font(.system(size: 10)).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 4)
                                Text(model.temperatureUnit.text(sensor.celsius, decimals: 1)).monospacedDigit()
                                    .font(.system(size: 12))
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 7)
                            .padding(.horizontal, 4)
                            .background {
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(Color.primary.opacity(hoveredSensor == sensor.id ? 0.1 : (model.temperatureSelection == .sensor(sensor.id) ? 0.06 : 0)))
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .onHover { hovering in
                            if hovering { hoveredSensor = sensor.id }
                            else if hoveredSensor == sensor.id { hoveredSensor = nil }
                        }
                        .accessibilityLabel("Pin \(sensor.name), \(model.temperatureUnit.text(sensor.celsius, decimals: 1))")
                    }
                }
            }
            .frame(height: 230)
        }
        .padding(14)
        .frame(width: 310)
        .onAppear { searchFocused = true }
    }
}
