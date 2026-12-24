import CNativeBattery
import Foundation

struct NativeChargeLimit: Equatable, Sendable {
    let choices: [Int]
    let target: Int
}

enum ChargeLimitReading: Equatable, Sendable {
    case unsupported, failed, value(NativeChargeLimit)
}

actor NativeChargeLimitService {
    static let shared = NativeChargeLimitService(
        read: { NativeChargeLimitService.readPowerUI() },
        write: { wb_native_charge_limit_set(Int32($0)) }
    )

    private let readSystem: @Sendable () -> ChargeLimitReading
    private let writeSystem: @Sendable (Int) -> Bool

    init(read: @escaping @Sendable () -> ChargeLimitReading, write: @escaping @Sendable (Int) -> Bool) {
        readSystem = read
        writeSystem = write
    }

    func read() -> ChargeLimitReading { readSystem() }

    struct ApplyResult: Equatable, Sendable {
        let reading: ChargeLimitReading
        let confirmed: Bool
    }

    func apply(_ target: Int, basedOn previous: NativeChargeLimit) -> ApplyResult {
        let before = readSystem()
        guard (80...100).contains(target), before == .value(previous), previous.choices.contains(target) else {
            return ApplyResult(reading: before, confirmed: false)
        }
        if target == previous.target { return ApplyResult(reading: before, confirmed: true) }
        let accepted = writeSystem(target)
        let after = readSystem()
        if accepted, case .value(let current) = after, current.target == target {
            return ApplyResult(reading: after, confirmed: true)
        }
        return ApplyResult(reading: after, confirmed: false)
    }

    private static func readPowerUI() -> ChargeLimitReading {
        #if arch(arm64)
        guard #available(macOS 26.4, *), ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] == nil else {
            return .unsupported
        }
        var result = WBNativeChargeLimit()
        switch wb_native_charge_limit_read(&result) {
        case 1:
            let choices = (80...100).filter { (result.choices & (1 << ($0 - 80))) != 0 }
            return .value(NativeChargeLimit(choices: choices, target: Int(result.target)))
        case 0: return .unsupported
        default: return .failed
        }
        #else
        return .unsupported
        #endif
    }
}
