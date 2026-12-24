import Foundation
import IOKit.ps

struct InternalBattery: Equatable, Sendable {
    enum State: Equatable, Sendable {
        case onBattery, charging, connected, full, unknown

        var title: String {
            switch self {
            case .onBattery: String(localized: "On battery")
            case .charging: String(localized: "Charging")
            case .connected: String(localized: "Plugged in, not charging")
            case .full: String(localized: "Fully charged")
            case .unknown: String(localized: "Battery status unavailable")
            }
        }
    }

    let level: Double
    let state: State

    init?(_ description: [String: Any]) {
        guard description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
              description[kIOPSIsPresentKey] as? Bool != false,
              let current = (description[kIOPSCurrentCapacityKey] as? NSNumber)?.doubleValue,
              let maximum = (description[kIOPSMaxCapacityKey] as? NSNumber)?.doubleValue,
              current.isFinite, maximum.isFinite, maximum > 0, current >= 0, current <= maximum
        else { return nil }
        level = current / maximum
        switch description[kIOPSPowerSourceStateKey] as? String {
        case kIOPSBatteryPowerValue: state = .onBattery
        case kIOPSACPowerValue:
            switch description[kIOPSIsChargingKey] as? Bool {
            case true?: state = .charging
            case false?: state = current == maximum ? .full : .connected
            default: state = .unknown
            }
        default: state = .unknown
        }
    }

    static func read() -> Self? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }
        for source in sources {
            if let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
               let battery = Self(description) { return battery }
        }
        return nil
    }
}
