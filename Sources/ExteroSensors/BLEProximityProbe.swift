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
    private var started = false
    private var central: CBCentralManager?
    private var rssiWindow: [Int] = []
    private var lastSeen: Date?
    private var health = ProbeHealth(kind: .ble, status: .unavailable, detail: "Not started")

    public init(targetNameSubstring: String?) {
        self.targetNameSubstring = targetNameSubstring?.trimmingCharacters(in: .whitespacesAndNewlines)
        super.init()
    }
    deinit { stop() }

    public func start() {
        lock.lock()
        guard !started else { lock.unlock(); return }
        started = true
        lock.unlock()

        guard let target = targetNameSubstring, !target.isEmpty else {
            lock.lock()
            started = false
            health = ProbeHealth(kind: .ble, status: .idle, detail: "Set trackedBluetoothName in config.json")
            lock.unlock()
            return
        }
        guard Bundle.main.object(forInfoDictionaryKey: "NSBluetoothAlwaysUsageDescription") != nil else {
            lock.lock()
            started = false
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
            started = false
            health = ProbeHealth(kind: .ble, status: .permissionRequired, detail: "Bluetooth permission denied")
            lock.unlock()
            return
        }

        let queue = DispatchQueue(label: "com.extero.ble")
        let mgr = CBCentralManager(delegate: nil, queue: queue)
        lock.lock()
        guard started else { lock.unlock(); return }
        central = mgr
        health = ProbeHealth(kind: .ble, status: .idle, detail: "Scanning for \(target)")
        lock.unlock()

        mgr.delegate = self
        queue.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let current = self.central
            self.lock.unlock()
            guard let current, current.state != .unknown else { return }
            self.centralManagerDidUpdateState(current)
        }
    }

    public func stop() {
        lock.lock()
        started = false
        let mgr = central
        central = nil
        rssiWindow.removeAll()
        lastSeen = nil
        health = ProbeHealth(kind: .ble, status: .unavailable, detail: "Not started")
        lock.unlock()

        mgr?.stopScan()
        mgr?.delegate = nil
    }

    public func read() -> BLEReading {
        lock.lock()
        defer { lock.unlock() }
        if health.status != .permissionRequired && health.status != .unavailable,
           let seen = lastSeen, Date().timeIntervalSince(seen) > 15 {
            rssiWindow.removeAll()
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
        lock.lock()
        guard self.central === central else { lock.unlock(); return }
        if central.state == .poweredOn {
            lock.unlock()
            central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        } else if central.state == .unauthorized {
            rssiWindow.removeAll()
            lastSeen = nil
            health = ProbeHealth(kind: .ble, status: .permissionRequired, detail: "Bluetooth permission denied")
            lock.unlock()
        } else {
            rssiWindow.removeAll()
            lastSeen = nil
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
        guard self.central === central else { lock.unlock(); return }
        rssiWindow.append(value)
        if rssiWindow.count > 5 { rssiWindow.removeFirst(rssiWindow.count - 5) }
        lastSeen = Date()
        health = ProbeHealth(kind: .ble, status: .active, detail: "\(name) (\(value) dBm)")
        lock.unlock()
    }
}
