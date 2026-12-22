// Smooths BLE RSSI for a configured nearby device (e.g. iPhone/Watch) to infer desk proximity.
// Guards CoreBluetooth initialization so bare CLI runs without Info.plist never abort on TCC.

import CoreBluetooth
import ExteroCore
import Foundation

public struct BLEReading: Sendable {
    public let rssi: Int?
    public let health: ProbeHealth
}

public final class BLEProximityProbe: NSObject, SensorProbe, CBCentralManagerDelegate, @unchecked Sendable {
    private let targetNameSubstring: String?
    private let lock = NSLock()
    private var central: CBCentralManager?
    private var rssiWindow: [Int] = []
    private var lastSeen: Date?
    private var health = ProbeHealth(kind: .ble, status: .unavailable, detail: "Not started")

    public init(targetNameSubstring: String?) {
        self.targetNameSubstring = targetNameSubstring?.trimmingCharacters(in: .whitespacesAndNewlines)
        super.init()
    }

    public func start() {
        guard let target = targetNameSubstring, !target.isEmpty else {
            lock.lock()
            health = ProbeHealth(kind: .ble, status: .idle, detail: "Set trackedBluetoothName in config.json")
            lock.unlock()
            return
        }
        guard Bundle.main.object(forInfoDictionaryKey: "NSBluetoothAlwaysUsageDescription") != nil else {
            lock.lock()
            health = ProbeHealth(
                kind: .ble,
                status: .unavailable,
                detail: "Requires Extero.app bundle with NSBluetoothAlwaysUsageDescription"
            )
            lock.unlock()
            return
        }

        let auth = CBCentralManager.authorization
        guard auth != .denied && auth != .restricted else {
            lock.lock()
            health = ProbeHealth(kind: .ble, status: .permissionRequired, detail: "Bluetooth permission denied")
            lock.unlock()
            return
        }

        let queue = DispatchQueue(label: "com.extero.ble")
        let mgr = CBCentralManager(delegate: self, queue: queue)
        lock.lock()
        central = mgr
        health = ProbeHealth(kind: .ble, status: .idle, detail: "Scanning for \(target)")
        lock.unlock()
    }

    public func stop() {
        lock.lock()
        let mgr = central
        central = nil
        rssiWindow.removeAll()
        lastSeen = nil
        lock.unlock()

        mgr?.stopScan()
    }

    public func read() -> BLEReading {
        lock.lock()
        defer { lock.unlock() }
        if let seen = lastSeen, Date().timeIntervalSince(seen) > 15 {
            return BLEReading(rssi: nil, health: ProbeHealth(kind: .ble, status: .idle, detail: "Target out of range"))
        }
        guard !rssiWindow.isEmpty else {
            return BLEReading(rssi: nil, health: health)
        }
        let sorted = rssiWindow.sorted()
        let median = sorted[sorted.count / 2]
        return BLEReading(rssi: median, health: health)
    }

    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn {
            central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        } else {
            lock.lock()
            health = ProbeHealth(kind: .ble, status: .unavailable, detail: "Bluetooth state: \(central.state.rawValue)")
            lock.unlock()
        }
    }

    public func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        guard let target = targetNameSubstring, !target.isEmpty else { return }
        let name = peripheral.name ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? ""
        guard name.localizedCaseInsensitiveContains(target) else { return }
        let value = RSSI.intValue
        guard value < 0 && value > -120 else { return }

        lock.lock()
        rssiWindow.append(value)
        if rssiWindow.count > 5 { rssiWindow.removeFirst(rssiWindow.count - 5) }
        lastSeen = Date()
        health = ProbeHealth(kind: .ble, status: .active, detail: "\(name) (\(value) dBm)")
        lock.unlock()
    }
}
