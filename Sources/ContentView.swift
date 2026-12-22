import AppKit
import SwiftUI

private struct MenuRow: View {
    let title: String
    let ink: Color
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(hovering ? 0.14 : 0))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 4)
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
    }
}

private struct AlcancaCredit: View {
    let ink: Color
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 0) {
            Text("An ").tracking(-0.3)
            Button {
                if let url = URL(string: "https://alcanca.com") { NSWorkspace.shared.open(url) }
            } label: {
                Text("Alcanca")
                    .foregroundStyle(hovering ? AnyShapeStyle(ink) : AnyShapeStyle(.secondary))
                    .underline(hovering)
                    .tracking(-0.3)
            }
            .buttonStyle(.plain)
            .onHover { inside in
                withAnimation(.easeOut(duration: 0.15)) { hovering = inside }
                if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
            }
            .accessibilityLabel("Alcanca website")
            Text(" Product").tracking(-0.3)
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
    }
}

private enum ScaleHover: Hashable {
    case heat
    case health
    case custom(UUID)
}

private struct ModeContent: Equatable {
    var offset: CGFloat
    var width: CGFloat
}

private struct ModeContentKey: PreferenceKey {
    static var defaultValue = ModeContent(offset: 0, width: 0)
    static func reduce(value: inout ModeContent, nextValue: () -> ModeContent) {
        value = nextValue()
    }
}

private struct ModeViewportKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

private struct ModalBodyKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct FadingHScroll<Content: View>: View {
    var scrollTo: ScaleHover
    var content: Content
    @State private var offset: CGFloat = 0
    @State private var contentWidth: CGFloat = 0
    @State private var viewport: CGFloat = 0

    init(scrollTo: ScaleHover, @ViewBuilder content: () -> Content) {
        self.scrollTo = scrollTo
        self.content = content()
    }

    var body: some View {
        let fadeLeft = offset < -2
        let fadeRight = contentWidth + offset > viewport + 2 && contentWidth > viewport
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                content
                    .background(
                        GeometryReader { geo in
                            Color.clear.preference(
                                key: ModeContentKey.self,
                                value: ModeContent(
                                    offset: geo.frame(in: .named("modeScroll")).minX,
                                    width: geo.size.width
                                )
                            )
                        }
                    )
            }
            .coordinateSpace(name: "modeScroll")
            .onAppear {
                DispatchQueue.main.async {
                    proxy.scrollTo(scrollTo, anchor: .leading)
                }
            }
            .onChange(of: scrollTo) { id in
                withAnimation(.easeOut(duration: 0.28)) {
                    proxy.scrollTo(id, anchor: .leading)
                }
            }
        }
        .background(
            GeometryReader { geo in
                Color.clear.preference(key: ModeViewportKey.self, value: geo.size.width)
            }
        )
        .onPreferenceChange(ModeContentKey.self) { value in
            offset = value.offset
            contentWidth = value.width
        }
        .onPreferenceChange(ModeViewportKey.self) { viewport = $0 }
        .mask(edgeFade(left: fadeLeft, right: fadeRight))
        .animation(.easeOut(duration: 0.2), value: fadeLeft)
        .animation(.easeOut(duration: 0.2), value: fadeRight)
    }

    private func edgeFade(left: Bool, right: Bool) -> some View {
        HStack(spacing: 0) {
            LinearGradient(
                colors: [left ? .clear : .black, .black],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: 28)
            Rectangle().fill(.black)
            LinearGradient(
                colors: [.black, right ? .clear : .black],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: 28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ContentView: View {
    @ObservedObject var model: ZephyrModel
    @State private var expandedSections: Set<String> = ["Monitoring"]
    @State private var showingSensors = false
    @State private var hoveredFan: Int?
    private var maximumHeight: CGFloat?

    init(model: ZephyrModel, showingSensors: Bool = false, maximumHeight: CGFloat? = nil,
         expandedSettings: Set<String> = ["Monitoring"]) {
        self.model = model
        _showingSensors = State(initialValue: showingSensors)
        _expandedSections = State(initialValue: expandedSettings)
        self.maximumHeight = maximumHeight
    }

    private var dark: Bool { model.panelAppearance == .dark }

    private var ink: Color {
        dark
            ? Color(red: 0.93, green: 0.94, blue: 0.95)
            : Color(red: 0.12, green: 0.12, blue: 0.13)
    }

    private var solidBackground: Color {
        dark
            ? Color(red: 0.067, green: 0.067, blue: 0.075)
            : Color(red: 0.965, green: 0.965, blue: 0.97)
    }

    private var sliderTint: Color {
        dark
            ? Color(red: 0.82, green: 0.88, blue: 0.94)
            : Color(red: 0.27, green: 0.42, blue: 0.58)
    }

    var body: some View {
        ViewThatFits(in: .vertical) {
            panelContent.fixedSize(horizontal: false, vertical: true)
            FadingVerticalScroll {
                panelContent.fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxHeight: max(120, (maximumHeight ?? availableHeight) - 30))
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 14)
        .frame(width: 300)
        .foregroundStyle(ink)
        .background { panelSurface }
        .overlayPreferenceValue(FanInfoAnchors.self) { anchors in
            GeometryReader { geometry in
                if let id = hoveredFan, let anchor = anchors[id],
                   let fan = model.fans.first(where: { $0.id == id }) {
                    let rect = geometry[anchor]
                    let above = rect.minY >= 155
                    FanInfoTooltip(fan: fan)
                        .fixedSize()
                        .frame(width: geometry.size.width, height: geometry.size.height,
                               alignment: above ? .bottomTrailing : .topTrailing)
                        .offset(x: rect.maxX - geometry.size.width,
                                y: above ? rect.minY - 8 - geometry.size.height : rect.maxY + 8)
                }
            }
            // Keep mouse tracking on the icon; the tooltip must not intercept it.
            .allowsHitTesting(false)
        }
        .preferredColorScheme(dark ? .dark : .light)
        .onExitCommand { hoveredFan = nil }
        .onDisappear { hoveredFan = nil }
        .onChange(of: model.showingSettings) { showing in
            hoveredFan = nil
            if !showing { ScalePopupController.shared.dismiss() }
        }
    }

    private var availableHeight: CGFloat {
        // Fit every attached screen, including a smaller secondary display.
        max(200, (NSScreen.screens.map { $0.visibleFrame.height }.min() ?? 800) - 48)
    }

    @ViewBuilder
    private var panelContent: some View {
        if model.showingSettings { settings } else { dashboard }
    }

    private func presentScale(_ hover: ScaleHover) {
        ScalePopupController.shared.show(model: model, hover: hover)
    }

    @ViewBuilder
    private var panelSurface: some View {
        if model.glass {
            if #available(macOS 26.0, *) {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(.clear)
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                Rectangle().fill(.ultraThinMaterial)
            }
        } else {
            solidBackground
        }
    }

    private var dashboard: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            hero
                .frame(maxWidth: .infinity)
                .padding(.top, 18)
            temperatures
                .padding(.top, 16)
            divider.padding(.top, 16)
            fans
                .padding(.top, 14)
            footer
                .padding(.top, 16)
        }
        .overlay {
            if model.showAppMenu {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { model.showAppMenu = false }
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if model.showAppMenu {
                appMenu
                    .padding(.bottom, 28)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 34, height: 34)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text("Zephyr")
                    .font(.system(size: 15, weight: .semibold))
                if !model.chip.isEmpty {
                    Text(model.chip)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if !model.fans.isEmpty {
                modeBadge
            }
        }
    }

    private var modeBadge: some View {
        Text(model.modeLabel ?? "Unknown")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(ink)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.primary.opacity(model.manual ? 0.16 : 0.08))
            )
            .accessibilityLabel("Fan control: \(model.modeLabel ?? "Unknown")")
    }

    private var hero: some View {
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                if model.isTemperaturePinned { Image(systemName: "pin.fill") }
                Text(model.primaryTemperatureTitle).lineLimit(1).truncationMode(.middle)
            }
            .font(.system(size: 10))
            .foregroundStyle(.secondary)
            .help(model.primaryTemperatureTitle)
            if let celsius = model.primaryTemperatureCelsius {
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text(model.temperatureUnit.number(celsius))
                        .font(.system(size: 48, weight: .medium))
                        .monospacedDigit()
                    Text(model.temperatureUnit.symbol)
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(.secondary)
                }
                let caption = model.caption(for: celsius)
                if !caption.isEmpty {
                    Text(caption)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } else {
                Text("N/A")
                    .font(.system(size: 48, weight: .medium))
                    .foregroundStyle(.secondary)
                if model.isTemperaturePinned {
                    Text("Pinned reading unavailable").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var temperatures: some View {
        VStack(spacing: 7) {
            if model.visibleGroups.isEmpty {
                Text(model.groups.isEmpty ? "Temperature readings are unavailable" : "Additional readings are available in Advanced.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(model.visibleGroups) { row in
                    HStack {
                        Text(row.title)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(model.temperatureUnit.text(row.celsius))
                            .monospacedDigit()
                    }
                    .font(.system(size: 13))
                }
                if model.advancedMode {
                    sensorDetails
                        .padding(.top, 6)
                }
            }
        }
    }

    private var sensorDetails: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeOut(duration: 0.18)) { showingSensors.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Text("Sensor details")
                        .font(.system(size: 13, weight: .medium))
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(showingSensors ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(showingSensors ? "Sensor details, expanded" : "Sensor details, collapsed")
            if showingSensors {
                AdvancedSensorsView(model: model)
                    .padding(.top, 10)
            }
        }
    }

    private var fans: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Fan speed")
                .font(.system(size: 13, weight: .medium))
            if model.fans.isEmpty {
                Text(model.fanAvailabilityText)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else {
                Slider(value: Binding(
                    get: { model.percent },
                    set: { model.userSetPercent($0) }
                ), in: 0...1)
                .tint(sliderTint)
                .controlSize(.small)
                .disabled(!model.canControlManually)
                HStack {
                    Text(model.rangeLabel.low)
                    Spacer()
                    Text(model.percent >= 0.995 ? "Max" : model.rangeLabel.high)
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                VStack(spacing: 4) {
                    ForEach(model.fans, id: \.id) { fan in
                        HStack {
                            Text("Fan \(fan.id + 1)")
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(fan.speed.map(rpm) ?? "Unavailable")
                                .monospacedDigit()
                            FanInfoView(fan: fan) { hovering in
                                if hovering { hoveredFan = fan.id }
                                else if hoveredFan == fan.id { hoveredFan = nil }
                            }
                        }
                        .font(.system(size: 12))
                    }
                }
                .padding(.top, 2)
                if !model.canControlManually {
                    Text("Manual fan control is unavailable on this Mac.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                if model.manual || model.controlPending {
                    Button {
                        model.useAutomatic()
                    } label: {
                        Text("Automatic")
                            .font(.system(size: 13, weight: .medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color.primary.opacity(0.08))
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            if let message = model.message {
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var footer: some View {
        HStack(alignment: .center, spacing: 8) {
            credit
            Spacer(minLength: 8)
            HStack(spacing: 2) {
                Button {
                    model.showAppMenu.toggle()
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Menu")
            }
        }
    }

    private var appMenu: some View {
        menuContent
            .background { menuSurface }
    }

    private var menuContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.updateVersion != nil {
                menuItem(model.updateProgress == nil ? "Update Available" : "Updating…") {
                    model.showAppMenu = false
                    model.installUpdate()
                }
                .disabled(model.updateProgress != nil)
            }
            menuItem("Appearance") {
                model.showAppMenu = false
                expandedSections = ["Appearance"]
                model.showingSettings = true
            }
            menuItem("Settings") {
                model.showAppMenu = false
                expandedSections = ["Monitoring"]
                model.showingSettings = true
            }
            menuItem("Quit") {
                NSApp.terminate(nil)
            }
        }
        .frame(width: 168)
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var menuSurface: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        if model.glass {
            if #available(macOS 26.0, *) {
                shape.fill(.clear)
                    .glassEffect(.regular, in: shape)
            } else {
                shape.fill(.ultraThinMaterial)
            }
        } else {
            shape.fill(solidBackground)
                .overlay(shape.strokeBorder(Color.primary.opacity(0.16), lineWidth: 1))
        }
    }

    private func menuItem(_ title: String, action: @escaping () -> Void) -> some View {
        MenuRow(title: title, ink: ink, action: action)
    }

    private var credit: some View {
        AlcancaCredit(ink: ink)
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    model.showingSettings = false
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 16, height: 16)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")
                Text("Settings")
                    .font(.system(size: 15, weight: .semibold))
                Spacer(minLength: 0)
                Text(versionLabel)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            VStack(spacing: 0) {
                settingSection("Monitoring") {
                    TemperatureSettingsView(model: model)
                }
                divider.padding(.vertical, 12)
                settingSection("Appearance") {
                    VStack(spacing: 8) {
                        HStack(spacing: 8) {
                            appearanceChoice("Light", selected: model.panelAppearance == .light) {
                                model.setPanelAppearance(.light)
                            }
                            appearanceChoice("Dark", selected: model.panelAppearance == .dark) {
                                model.setPanelAppearance(.dark)
                            }
                        }
                        HStack(spacing: 8) {
                            appearanceChoice("Solid", selected: !model.glass) {
                                model.setGlass(false)
                            }
                            appearanceChoice("Glass", selected: model.glass) {
                                model.setGlass(true)
                            }
                        }
                        HStack(spacing: 8) {
                            FadingHScroll(scrollTo: selectedScale) {
                                HStack(spacing: 8) {
                                    scaleChip("Heat", selected: model.temperatureWords == .heat, hover: .heat) {
                                        model.setTemperatureWords(.heat)
                                        presentScale(.heat)
                                    }
                                    scaleChip("Health", selected: model.temperatureWords == .health, hover: .health) {
                                        model.setTemperatureWords(.health)
                                        presentScale(.health)
                                    }
                                    ForEach(model.customModes) { mode in
                                        scaleChip(
                                            mode.displayName,
                                            selected: model.temperatureWords == .custom && model.activeCustomMode == mode.id,
                                            hover: .custom(mode.id)
                                        ) {
                                            model.selectCustomMode(mode.id)
                                            presentScale(.custom(mode.id))
                                        }
                                    }
                                }
                            }
                            .frame(minWidth: 0, maxWidth: .infinity)
                            .frame(height: 36)
                            addModeChip
                        }
                    }
                }
                divider.padding(.vertical, 12)
                settingSection("Menu Bar") {
                    VStack(alignment: .leading, spacing: 12) {
                        iconChoices
                        settingToggle("Temperature", isOn: model.showTemperature, action: model.setShowTemperature)
                        settingToggle("Status", isOn: model.showStatus, action: model.setShowStatus)
                        settingToggle("Manual / automatic", isOn: model.showMode, action: model.setShowMode)

                    }
                }
                divider.padding(.vertical, 12)
                settingSection("General") {
                    VStack(alignment: .leading, spacing: 8) {
                        settingToggle("Open at login", isOn: model.openAtLogin, action: model.setOpenAtLogin)
                        if let note = model.settingsNote {
                            Text(note)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .padding(.top, 18)
        }
    }

    private var selectedScale: ScaleHover {
        if model.temperatureWords == .custom, let id = model.activeCustomMode {
            return .custom(id)
        }
        return model.temperatureWords == .heat ? .heat : .health
    }

    private var versionLabel: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        return "Zephyr \(version)"
    }

    private func settingSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        let open = expandedSections.contains(title)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                if open {
                    expandedSections.remove(title)
                } else {
                    expandedSections.insert(title)
                }
            } label: {
                HStack(spacing: 8) {
                    Text(title)
                        .font(.system(size: 13, weight: .medium))
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(open ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(open ? "\(title), expanded" : "\(title), collapsed")
            if open {
                content()
                    .padding(.top, 10)
            }
        }
    }

    private var iconChoices: some View {
        let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
        return LazyVGrid(columns: columns, spacing: 8) {
            ForEach(MenuBarIcon.allCases) { icon in
                let selected = model.menuBarIcon == icon
                Button {
                    model.setMenuBarIcon(icon)
                } label: {
                    VStack(spacing: 7) {
                        iconPreview(icon)
                            .frame(width: 22, height: 22)
                        Text(icon.title)
                            .font(.system(size: 11, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? ink : Color.secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(selected ? 0.14 : 0.06))
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Menu bar icon \(icon.title)")
            }
        }
    }

    @ViewBuilder
    private func iconPreview(_ icon: MenuBarIcon) -> some View {
        if let image = MenuBarArtwork.image(for: icon, side: 36) {
            Image(nsImage: image)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .foregroundStyle(ink)
        } else {
            RoundedRectangle(cornerRadius: 1)
                .fill(ink.opacity(0.9))
                .frame(width: 14, height: 1.6)
        }
    }

    private var addModeChip: some View {
        Button {
            model.addCustomMode()
            if let id = model.activeCustomMode {
                presentScale(.custom(id))
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 16, height: 16)
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add custom mode")
    }

    private func scaleChip(_ title: String, selected: Bool, hover: ScaleHover, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: selected ? .semibold : .medium))
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(selected ? 0.14 : 0.06))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.primary.opacity(selected ? 0.4 : 0), lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .id(hover)
        .accessibilityLabel(title)
        .accessibilityHint(scaleSummary(hover))
    }

    private func scaleSummary(_ hover: ScaleHover) -> String {
        let lines = scaleDetails(hover)
        if lines.isEmpty { return "No words yet." }
        return lines.map { "\($0.label) \($0.word)" }.joined(separator: ", ")
    }

    private func scaleDetails(_ hover: ScaleHover) -> [ScaleDetail] {
        switch hover {
        case .heat: return TemperatureWords.heat.details(unit: model.temperatureUnit)
        case .health: return TemperatureWords.health.details(unit: model.temperatureUnit)
        case .custom(let id):
            return model.customModes.first { $0.id == id }?.details(unit: model.temperatureUnit) ?? []
        }
    }

    private func appearanceChoice(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: selected ? .semibold : .medium))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(selected ? 0.14 : 0.06))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.primary.opacity(selected ? 0.4 : 0), lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private func settingToggle(_ title: String, isOn: Bool, action: @escaping (Bool) -> Void) -> some View {
        Toggle(title, isOn: Binding(get: { isOn }, set: action))
            .toggleStyle(.switch)
            .controlSize(.small)
            .font(.system(size: 13))
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.1))
            .frame(height: 1)
    }

    private func rpm(_ value: Double) -> String {
        let number = Int(value.rounded())
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "en_US")
        let text = formatter.string(from: NSNumber(value: number)) ?? "\(number)"
        return "\(text) rpm"
    }
}

final class ScalePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class ScalePopupController {
    static let shared = ScalePopupController()
    private var panel: ScalePanel?
    private var host: NSHostingController<ScalePopup>?
    private var escapeMonitor: Any?

    fileprivate func show(model: ZephyrModel, hover: ScaleHover) {
        guard let screen = currentScreen() else { return }
        let root = ScalePopup(model: model, hover: hover)
        let appearance = NSAppearance(named: model.panelAppearance == .dark ? .darkAqua : .aqua)
        if let host, let panel {
            host.rootView = root
            panel.appearance = appearance
            host.view.appearance = appearance
        } else {
            let host = NSHostingController(rootView: root)
            let panel = ScalePanel(
                contentRect: screen.frame,
                styleMask: [.borderless, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue + 2)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.hidesOnDeactivate = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.isMovableByWindowBackground = false
            panel.becomesKeyOnlyIfNeeded = false
            panel.appearance = appearance
            panel.contentViewController = host
            host.view.appearance = appearance
            host.view.wantsLayer = true
            host.view.layer?.backgroundColor = NSColor.clear.cgColor
            self.host = host
            self.panel = panel
        }
        panel?.setFrame(screen.frame, display: true)
        if escapeMonitor == nil {
            escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                guard event.keyCode == 53 else { return event }
                MainActor.assumeIsolated {
                    ScalePopupController.shared.dismiss()
                }
                return nil
            }
        }
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        panel?.makeKeyAndOrderFront(nil)
    }

    func dismiss() {
        guard panel?.isVisible == true else { return }
        panel?.orderOut(nil)
        if let escapeMonitor {
            NSEvent.removeMonitor(escapeMonitor)
            self.escapeMonitor = nil
        }
    }

    private func currentScreen() -> NSScreen? {
        if let key = NSApp.keyWindow, !(key is ScalePanel), let screen = key.screen {
            return screen
        }
        let mouse = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) {
            return screen
        }
        return NSApp.windows.first(where: { $0.isVisible && !($0 is ScalePanel) })?.screen ?? NSScreen.main
    }
}

private struct ScalePopup: View {
    @ObservedObject var model: ZephyrModel
    var hover: ScaleHover
    @State private var bodyHeight: CGFloat = 0
    @State private var confirmingRemoval = false

    private var dark: Bool { model.panelAppearance == .dark }

    private var ink: Color {
        dark
            ? Color(red: 0.93, green: 0.94, blue: 0.95)
            : Color(red: 0.12, green: 0.12, blue: 0.13)
    }

    private var solidBackground: Color {
        dark
            ? Color(red: 0.09, green: 0.09, blue: 0.1)
            : Color(red: 0.975, green: 0.975, blue: 0.98)
    }

    var body: some View {
        GeometryReader { geo in
            let cardWidth = min(420, geo.size.width - 48)
            let maxBody = max(160, geo.size.height - 160)
            ZStack {
                Color.black.opacity(dark ? 0.46 : 0.24)
                    .contentShape(Rectangle())
                    .onTapGesture { ScalePopupController.shared.dismiss() }
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(title)
                            .font(.system(size: 16, weight: .semibold))
                        Spacer(minLength: 8)
                        Button {
                            ScalePopupController.shared.dismiss()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 11, weight: .bold))
                                .frame(width: 24, height: 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Close")
                    }
                    FadingVerticalScroll {
                        VStack(alignment: .center, spacing: 14) {
                            summary
                            if case .custom(let id) = hover,
                               let mode = model.customModes.first(where: { $0.id == id }) {
                                editor(mode)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .background {
                            GeometryReader { content in
                                Color.clear.preference(key: ModalBodyKey.self, value: content.size.height)
                            }
                        }
                    }
                    .frame(height: min(bodyHeight > 0 ? bodyHeight : 160, maxBody))
                }
                .padding(20)
                .frame(width: cardWidth, alignment: .leading)
                .background { surface }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .shadow(color: .black.opacity(dark ? 0.5 : 0.22), radius: 28, y: 14)
                if confirmingRemoval, let mode = removalMode {
                    removalConfirmation(mode)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .onPreferenceChange(ModalBodyKey.self) { bodyHeight = $0 }
        .foregroundStyle(ink)
        .preferredColorScheme(dark ? .dark : .light)
    }

    private var summary: some View {
        VStack(alignment: .center, spacing: 6) {
            Text(subtitle)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
            let lines = details
            if lines.isEmpty {
                Text("No words yet.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            } else {
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(lines) { line in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text(line.label)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 118, alignment: .leading)
                                Text(line.word)
                            }
                            .font(.system(size: 13))
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private func editor(_ mode: CustomMode) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Name", text: nameBinding(mode))
                .textFieldStyle(.plain)
                .font(.system(size: 13, weight: .medium))
                .padding(.vertical, 7)
                .padding(.horizontal, 8)
                .background(field)
            ForEach(mode.bands) { band in
                HStack(spacing: 6) {
                    Text("≤")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    TemperatureThresholdField(celsius: Binding(get: { band.upTo }, set: { model.updateBand(band.id, mode: mode.id, upTo: $0) }), unit: model.temperatureUnit)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, design: .monospaced))
                        .multilineTextAlignment(.trailing)
                        .frame(width: 52)
                        .padding(.vertical, 7)
                        .padding(.horizontal, 4)
                        .background(field)
                    Text(model.temperatureUnit.symbol)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    TextField("Word", text: wordBinding(band, mode: mode.id))
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .padding(.vertical, 7)
                        .padding(.horizontal, 8)
                        .background(field)
                    if mode.bands.count > 1 {
                        Button {
                            model.removeBand(band.id, from: mode.id)
                        } label: {
                            Image(systemName: "minus.circle")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove range")
                    }
                }
            }
            HStack(spacing: 8) {
                editorAction("Add range") {
                    model.addBand(to: mode.id)
                }
                editorAction("Remove mode", destructive: true) {
                    confirmingRemoval = true
                }
            }
        }
    }

    private var removalMode: CustomMode? {
        guard case .custom(let id) = hover else { return nil }
        return model.customModes.first { $0.id == id }
    }

    private func removalConfirmation(_ mode: CustomMode) -> some View {
        ZStack {
            Color.black.opacity(dark ? 0.45 : 0.28)
                .contentShape(Rectangle())
                .onTapGesture { confirmingRemoval = false }
            VStack(spacing: 16) {
                Text("Remove \(mode.displayName)?")
                    .font(.system(size: 15, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                HStack(spacing: 8) {
                    editorAction("Cancel") { confirmingRemoval = false }
                    editorAction("Remove") {
                        model.removeCustomMode(mode.id)
                        ScalePopupController.shared.dismiss()
                    }
                }
            }
            .padding(20)
            .frame(width: min(320, 420))
            .background { surface }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: .black.opacity(dark ? 0.5 : 0.22), radius: 28, y: 14)
        }
    }

    private func editorAction(_ title: String, destructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(destructive ? Color.white : Color.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(destructive
                            ? Color(red: 0.86, green: 0.22, blue: 0.24)
                            : Color.primary.opacity(0.06))
                )
        }
        .buttonStyle(.plain)
    }

    private var field: some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(Color.primary.opacity(0.06))
    }

    @ViewBuilder
    private var surface: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        if model.glass {
            if #available(macOS 26.0, *) {
                shape.fill(solidBackground.opacity(0.96))
                    .glassEffect(.regular, in: shape)
            } else {
                shape.fill(.regularMaterial)
            }
        } else {
            shape.fill(solidBackground)
                .overlay(shape.strokeBorder(Color.primary.opacity(0.16), lineWidth: 1))
        }
    }

    private var title: String {
        switch hover {
        case .heat: return "Heat"
        case .health: return "Health"
        case .custom(let id):
            return model.customModes.first { $0.id == id }?.displayName ?? "Custom"
        }
    }

    private var subtitle: String {
        switch hover {
        case .heat: return "How hot it feels."
        case .health: return "How hard the Mac is working."
        case .custom: return "Your words, up to each temperature."
        }
    }

    private var details: [ScaleDetail] {
        switch hover {
        case .heat: return TemperatureWords.heat.details(unit: model.temperatureUnit)
        case .health: return TemperatureWords.health.details(unit: model.temperatureUnit)
        case .custom(let id):
            return model.customModes.first { $0.id == id }?.details(unit: model.temperatureUnit) ?? []
        }
    }

    private func wordBinding(_ band: TemperatureBand, mode: UUID) -> Binding<String> {
        Binding(
            get: { band.word },
            set: { model.updateBand(band.id, mode: mode, word: $0) }
        )
    }

    private func nameBinding(_ mode: CustomMode) -> Binding<String> {
        Binding(
            get: { mode.name },
            set: { model.renameCustomMode(mode.id, name: $0) }
        )
    }
}
