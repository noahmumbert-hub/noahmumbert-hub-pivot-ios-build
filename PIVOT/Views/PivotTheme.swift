import SwiftUI
import UIKit

enum PivotAccent: String, CaseIterable, Identifiable {
    static let storageKey = "pivot:accent-color"
    case mint, blue, purple, pink, orange, gold
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    static func resolve(_ value: String) -> Self { Self(rawValue: value) ?? .mint }
    var hex: UInt32 {
        switch self {
        case .mint: 0x78e3bf
        case .blue: 0x87c7ff
        case .purple: 0xc1a5ff
        case .pink: 0xff9fce
        case .orange: 0xffb477
        case .gold: 0xf2d369
        }
    }
    var color: Color {
        let light: UInt32
        switch self {
        case .mint: light = 0x08785C
        case .blue: light = 0x075BAA
        case .purple: light = 0x7037AF
        case .pink: light = 0xAA245C
        case .orange: light = 0x994400
        case .gold: light = 0x766000
        }
        return Color(uiColor: UIColor { traits in
            let value = traits.userInterfaceStyle == .dark ? hex : light
            return UIColor(red: CGFloat((value >> 16) & 255) / 255,
                           green: CGFloat((value >> 8) & 255) / 255,
                           blue: CGFloat(value & 255) / 255, alpha: 1)
        })
    }

}

private struct PivotAccentKey: EnvironmentKey {
    static let defaultValue = PivotAccent.mint.color
}

extension EnvironmentValues {
    var pivotAccent: Color {
        get { self[PivotAccentKey.self] }
        set { self[PivotAccentKey.self] = newValue }
    }
}

struct PivotSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pivotAccent) private var accent
    @AppStorage(PivotAccent.storageKey) private var selectedAccent = PivotAccent.mint.rawValue
    @AppStorage("pivot:appearance") private var appearance = "dark"

    var body: some View {
        NavigationStack {
            Form {
                Section("Appearance") {
                    Picker("Appearance", selection: $appearance) {
                        Text("Dark").tag("dark")
                        Text("Light").tag("light")
                        Text("System").tag("system")
                    }
                }
                .listRowBackground(Color.pivotSurface)
                Section {
                    ForEach(PivotAccent.allCases) { option in
                        let selected = PivotAccent.resolve(selectedAccent) == option
                        Button { selectedAccent = option.rawValue } label: {
                            HStack {
                                Circle().fill(option.color).frame(width: 22, height: 22).accessibilityHidden(true)
                                Text(option.label).foregroundStyle(.primary)
                                Spacer()
                                if selected { Image(systemName: "checkmark").foregroundStyle(accent) }
                            }.frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel(option.label)
                        .accessibilityValue(selected ? "Selected" : "Not selected")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("accent-\(option.rawValue)")
                    }
                } header: { Text("Accent color") } footer: {
                    Text("Applies to PIVOT and its Live Activities. Status colors retain their meanings. Choose Dark, Light, or System appearance above.")
                }
                .listRowBackground(Color.pivotSurface)
                Section("About") {
                    Text("PIVOT \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Unknown")")
                    Text("Build \(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "Unknown")")
                        .font(.footnote).foregroundStyle(.secondary)
                        .accessibilityIdentifier("PIVOT build number")
                    Text("App updates are available in SideStore through the PIVOT source.").foregroundStyle(.secondary)
                }
                .listRowBackground(Color.pivotSurface)
                Section {
                    NavigationLink("Artwork downloads") { ArtworkDownloadSettingsView() }
                        .accessibilityIdentifier("artwork-download-settings")
                }
                .listRowBackground(Color.pivotSurface)
            }
            .navigationTitle("Settings")
            .pivotFormStyle()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .tint(accent)
#if DEBUG
        .modifier(PivotUITestTypeSize(probeIdentifier: "Settings body size"))
#endif
    }
}

extension Color {
    private static func pivotAdaptive(dark: UInt32, light: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let value = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((value >> 16) & 255) / 255,
                           green: CGFloat((value >> 8) & 255) / 255,
                           blue: CGFloat(value & 255) / 255, alpha: 1)
        })
    }
    static let pivotBackground = pivotAdaptive(dark: 0x0B1117, light: 0xF2F5F7)
    static let pivotSurface = pivotAdaptive(dark: 0x131C24, light: 0xFFFFFF)
    static let pivotSurfaceRaised = pivotAdaptive(dark: 0x1B2630, light: 0xE5EDF1)
    static let pivotBorder = Color.primary.opacity(0.12)
    // Secondary text stays legible on the solid surface, raised fields and page.
    static let pivotMuted = pivotAdaptive(dark: 0xA9BAC8, light: 0x4F606D)
    static let pivotDestructive = pivotAdaptive(dark: 0xFF9289, light: 0xB1242E)
    static let pivotWarning = PivotAccent.orange.color
    static let pivotPurple = PivotAccent.mint.color
    static let pivotPink = Color.red
    static let pivotBlue = Color.blue
    static let pivotMint = PivotAccent.mint.color
    static let pivotWeather = Color.blue
}
enum PivotLayout {
    static let gutter: CGFloat = 14
    static let sectionSpacing: CGFloat = 12
    static let rowSpacing: CGFloat = 10
    static let cornerRadius: CGFloat = 16
    static let target: CGFloat = 44
}

struct PivotSectionTitle: View {
    let title: LocalizedStringKey

    init(_ title: LocalizedStringKey) { self.title = title }

    var body: some View {
        Text(title)
            .font(.title3.bold())
            .foregroundStyle(.primary)
            .textCase(nil)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

struct PivotCardModifier: ViewModifier {
    var padding: CGFloat = 16
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: PivotLayout.cornerRadius, style: .continuous)
        content.padding(padding)
            .background(Color.pivotSurface, in: shape)
            .overlay { shape.strokeBorder(Color.pivotBorder, lineWidth: 0.5).allowsHitTesting(false) }
    }
}

private struct PivotFloatingControl<Shape: InsettableShape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let shape: Shape

    func body(content: Content) -> some View {
        content.background {
            Group {
                if reduceTransparency { shape.fill(Color.pivotSurface) }
                else { shape.fill(.regularMaterial) }
            }
            .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
        }
        .overlay {
            shape.strokeBorder(Color.pivotBorder, lineWidth: 0.5).allowsHitTesting(false)
        }
    }
}

extension View {
    func pivotCard(padding: CGFloat = 16) -> some View { modifier(PivotCardModifier(padding: padding)) }

    /// Apply inside a button or link so the entire reserved area receives taps.
    func pivotTouchTarget() -> some View {
        frame(minWidth: PivotLayout.target, minHeight: PivotLayout.target)
            .contentShape(Rectangle())
    }

    func pivotFloatingControl(in shape: some InsettableShape) -> some View {
        modifier(PivotFloatingControl(shape: shape))
    }

    func pivotFormStyle() -> some View {
        scrollContentBackground(.hidden)
            .background(Color.pivotBackground)
            .navigationBarTitleDisplayMode(.inline)
    }

    func parkDashboardHeaderRow() -> some View {
        // Keep the inset inside the cell so its corner mask clears the refresh rim.
        self.padding(.top, 8)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }

    func parkDashboardListStyle(topMargin: CGFloat = 0) -> some View {
        self.listStyle(.insetGrouped)
            .contentMargins(.horizontal, PivotLayout.gutter, for: .scrollContent)
            .contentMargins(.top, topMargin, for: .scrollContent)
            .listSectionSpacing(PivotLayout.sectionSpacing)
            .scrollContentBackground(.hidden)
            .background(Color.pivotBackground)
    }
}

struct PivotTextButtonStyle: ButtonStyle {
    @Environment(\.pivotAccent) private var accent
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(configuration.role == .destructive ? Color.pivotDestructive : accent)
            .fixedSize(horizontal: false, vertical: true)
            .pivotTouchTarget()
            .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.5)
    }
}

/// Keep the disclosure's toggle inside its header. The default List disclosure
/// hit region can also receive taps intended for controls in expanded content.
struct PivotDisclosureStyle: DisclosureGroupStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var identifier = ""
    var chevronSize: CGFloat = 13

    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { configuration.isExpanded.toggle() }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    configuration.label
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Image(systemName: configuration.isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: chevronSize, weight: .semibold)).foregroundStyle(.tint)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 44, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(identifier)
            .accessibilityValue(configuration.isExpanded ? "Expanded" : "Collapsed")
            if configuration.isExpanded { configuration.content }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct PivotStatusDot: View {
    let color: Color

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 9, height: 9)
            .accessibilityHidden(true)
    }
}

struct PivotIconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: 44, height: 44)
            .background {
                Circle().fill(Color.pivotSurfaceRaised.opacity(configuration.isPressed ? 0.65 : 1))
            }
            .overlay {
                Circle().strokeBorder(Color.pivotBorder, lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .contentShape(Circle())
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
    }
}

private struct PivotNativeGlassIconButtonModifier: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .circle)
        } else {
            content.buttonStyle(PivotIconButtonStyle())
        }
    }
}

extension View {
    func pivotNativeGlassIconButton() -> some View {
        modifier(PivotNativeGlassIconButtonModifier())
    }
}
