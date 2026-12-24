import SwiftUI

@MainActor
final class BatteryManagementModel: ObservableObject {
    @Published private(set) var battery: InternalBattery?
    @Published private(set) var reading: ChargeLimitReading?
    @Published private(set) var busy = false
    @Published private(set) var applyFailed = false
    @Published var selectedIndex = 0

    private let service: NativeChargeLimitService
    private let readBattery: () -> InternalBattery?

    init(service: NativeChargeLimitService = .shared, readBattery: @escaping () -> InternalBattery? = InternalBattery.read) {
        self.service = service
        self.readBattery = readBattery
    }

    var current: NativeChargeLimit? {
        if case .value(let value) = reading { return value }
        return nil
    }

    var selectedTarget: Int? {
        guard let choices = current?.choices, choices.indices.contains(selectedIndex) else { return nil }
        return choices[selectedIndex]
    }

    func refresh() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        battery = readBattery()
        let updated: ChargeLimitReading = if battery != nil { await service.read() } else { .unsupported }
        if reading != updated { update(updated) }
    }

    func apply() async {
        guard !busy, let current, let target = selectedTarget, target != current.target else { return }
        busy = true
        applyFailed = false
        defer { busy = false }
        let result = await service.apply(target, basedOn: current)
        battery = readBattery()
        update(result.reading)
        applyFailed = !result.confirmed
    }

    private func update(_ reading: ChargeLimitReading) {
        self.reading = reading
        if let current, let index = current.choices.firstIndex(of: current.target) { selectedIndex = index }
    }
}

struct BatteryManagementCard: View {
    @ObservedObject var model: BatteryManagementModel

    var body: some View {
        if let battery = model.battery {
            VStack(alignment: .leading, spacing: 12) {
                Label("Battery Management", systemImage: "battery.75percent")
                    .font(.headline)
                LabeledContent(battery.state.title, value: AppFormatters.percent(battery.level))
                    .monospacedDigit()
                if let current = model.current, let selected = model.selectedTarget {
                    Divider()
                    LabeledContent {
                        Text(AppFormatters.percent(Double(current.target) / 100)).monospacedDigit()
                    } label: {
                        Text("Current macOS charge limit")
                    }
                    Slider(value: Binding(get: { Double(model.selectedIndex) }, set: { model.selectedIndex = Int($0.rounded()) }),
                           in: 0...Double(current.choices.count - 1), step: 1) {
                        Text("New charge limit")
                    }
                    .accessibilityValue(AppFormatters.percent(Double(selected) / 100))
                    .disabled(model.busy)
                    HStack {
                        Text(AppFormatters.percent(Double(selected) / 100)).monospacedDigit()
                        Spacer()
                        Button("Apply Charge Limit") { Task { await model.apply() } }
                            .disabled(model.busy || selected == current.target)
                    }
                    Text("macOS manages charging. Choose 100% to remove the fixed limit. macOS may occasionally charge to 100% for calibration.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if model.reading == .failed {
                    Text("Could not read the macOS charge limit. Try refreshing.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if model.reading == .unsupported {
                    Text("Native charge limit control is unavailable on this Mac or in this build.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if model.applyFailed {
                    Label("Could not confirm the new charge limit in macOS. Refresh and try again.", systemImage: "exclamationmark.circle")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .appPanel()
            .accessibilityIdentifier("power.batteryManagement")
        }
    }
}
