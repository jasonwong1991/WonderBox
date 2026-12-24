import Foundation
import IOKit.ps
import XCTest
@testable import WonderBox

final class NativeBatteryTests: XCTestCase {
    private let initial = NativeChargeLimit(choices: [80, 85, 90, 95, 100], target: 100)

    func testInternalBatteryDistinguishesPowerSourceFromCharging() {
        var data: [String: Any] = [kIOPSTypeKey: kIOPSInternalBatteryType,
                                    kIOPSCurrentCapacityKey: 80,
                                    kIOPSMaxCapacityKey: 100,
                                    kIOPSPowerSourceStateKey: kIOPSACPowerValue,
                                    kIOPSIsChargingKey: false]
        XCTAssertEqual(InternalBattery(data)?.level, 0.8)
        XCTAssertEqual(InternalBattery(data)?.state, .connected)
        data[kIOPSIsChargingKey] = true
        XCTAssertEqual(InternalBattery(data)?.state, .charging)
        data[kIOPSPowerSourceStateKey] = kIOPSBatteryPowerValue
        XCTAssertEqual(InternalBattery(data)?.state, .onBattery)
        data[kIOPSPowerSourceStateKey] = kIOPSACPowerValue
        data[kIOPSCurrentCapacityKey] = 100
        data[kIOPSIsChargingKey] = false
        XCTAssertEqual(InternalBattery(data)?.state, .full)
        data[kIOPSIsChargingKey] = nil
        XCTAssertEqual(InternalBattery(data)?.state, .unknown)
        data[kIOPSTypeKey] = kIOPSUPSType
        XCTAssertNil(InternalBattery(data))
    }

    func testApplyRequiresSystemReadbackAndCanReleaseLimit() async {
        let store = Store(initial)
        let service = store.service
        let set = await service.apply(85, basedOn: initial)
        let limited = NativeChargeLimit(choices: initial.choices, target: 85)
        XCTAssertEqual(set, .init(reading: .value(limited), confirmed: true))
        let release = await service.apply(100, basedOn: limited)
        XCTAssertEqual(release, .init(reading: .value(initial), confirmed: true))
        XCTAssertEqual(store.writes, [85, 100])
    }

    func testUnadvertisedOrStaleChoiceDoesNotWrite() async {
        let store = Store(initial)
        let service = store.service
        let invalid = await service.apply(82, basedOn: initial)
        XCTAssertEqual(invalid, .init(reading: .value(initial), confirmed: false))
        let stale = NativeChargeLimit(choices: initial.choices, target: 90)
        let conflict = await service.apply(80, basedOn: stale)
        XCTAssertEqual(conflict, .init(reading: .value(initial), confirmed: false))
        XCTAssertEqual(store.writes, [])
    }

    func testRejectedOrUnconfirmedWriteDoesNotReportSuccess() async {
        let expected = NativeChargeLimitService.ApplyResult(reading: .value(initial), confirmed: false)
        for accepted in [false, true] {
            let initial = self.initial
            let service = NativeChargeLimitService(read: { .value(initial) }, write: { _ in accepted })
            let result = await service.apply(80, basedOn: initial)
            XCTAssertEqual(result, expected)
        }
    }

    @MainActor
    func testCardUsesRealSystemValueAndResetsDraftOnExternalChange() async throws {
        let store = Store(initial)
        let battery = try XCTUnwrap(InternalBattery([kIOPSTypeKey: kIOPSInternalBatteryType,
                                                     kIOPSCurrentCapacityKey: 80, kIOPSMaxCapacityKey: 100]))
        let model = BatteryManagementModel(service: store.service, readBattery: { battery })
        await model.refresh()
        XCTAssertEqual(model.selectedTarget, 100)
        model.selectedIndex = 0
        XCTAssertEqual(model.selectedTarget, 80)
        XCTAssertEqual(model.current, initial)
        XCTAssertEqual(store.writes, [])
        _ = store.write(95)
        await model.refresh()
        XCTAssertEqual(model.selectedTarget, 95)
        model.selectedIndex = 1
        await model.apply()
        XCTAssertEqual(model.current?.target, 85)
        XCTAssertFalse(model.applyFailed)
        XCTAssertEqual(store.writes, [95, 85])
    }

    private final class Store: @unchecked Sendable {
        private let lock = NSLock()
        private var current: NativeChargeLimit
        private var history: [Int] = []
        init(_ current: NativeChargeLimit) { self.current = current }
        var writes: [Int] { lock.withLock { history } }
        var service: NativeChargeLimitService {
            NativeChargeLimitService(read: { self.lock.withLock { .value(self.current) } }, write: { self.write($0) })
        }
        func write(_ target: Int) -> Bool {
            lock.withLock {
                history.append(target)
                current = NativeChargeLimit(choices: current.choices, target: target)
                return true
            }
        }
    }
}
