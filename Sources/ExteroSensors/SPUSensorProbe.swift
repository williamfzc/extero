// Reads Apple Silicon SPU HID sensors (Lid Angle las, IMU accel/gyro, ALS) without sudo.
// Fails gracefully per sub-device when unsupported or restricted by Input Monitoring permissions.

import ExteroCore
import Foundation
import IOKit
import IOKit.hid

public struct SPUReading: Sendable {
    public let imuVibrationRMS: Double?
    public let imuPeakImpact: Double?
    public let imuCarrying: Bool?
    public let lidAngleDeg: Double?
    public let ambientLight: Double?
    public let healths: [ProbeHealth]
}

public final class SPUSensorProbe: SensorProbe, @unchecked Sendable {
    private let lock = NSLock()
    private let ioLock = NSLock()
    private var manager: IOHIDManager?
    private var lidDevice: IOHIDDevice?
    private var openedDevices: [(device: IOHIDDevice, buffer: UnsafeMutableBufferPointer<UInt8>?)] = []

    private var accelSamples: [(Date, Double, Double, Double)] = []
    private var gyroSamples: [(Date, Double)] = []
    private var latestALS: Double?
    private var latestALSAt: Date?

    private var imuHealth = ProbeHealth(kind: .imu, status: .unavailable, detail: "Not started")
    private var lidHealth = ProbeHealth(kind: .lid, status: .unavailable, detail: "Not started")
    private var alsHealth = ProbeHealth(kind: .als, status: .unavailable, detail: "Not started")

    public init() {}
    deinit { stop() }

    public func start() {
        ioLock.lock()
        defer { ioLock.unlock() }
        lock.lock()
        guard manager == nil else { lock.unlock(); return }
        lock.unlock()

        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let criteria: [[String: Any]] = [
            [kIOHIDPrimaryUsagePageKey as String: 0x0020, kIOHIDPrimaryUsageKey as String: 0x008A],
            [kIOHIDPrimaryUsagePageKey as String: 0xFF00, kIOHIDPrimaryUsageKey as String: 3],
            [kIOHIDPrimaryUsagePageKey as String: 0xFF00, kIOHIDPrimaryUsageKey as String: 9],
            [kIOHIDPrimaryUsagePageKey as String: 0xFF00, kIOHIDPrimaryUsageKey as String: 4]
        ]
        IOHIDManagerSetDeviceMatchingMultiple(mgr, criteria as CFArray)
        IOHIDManagerScheduleWithRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)

        let openResult = IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        var foundLid = false, foundIMU = false, foundALS = false
        var imuDenied = false, lidDenied = false, alsDenied = false

        if let deviceSet = IOHIDManagerCopyDevices(mgr) as? Set<IOHIDDevice> {
            for device in deviceSet {
                let usagePage = Self.intProperty(device, key: kIOHIDPrimaryUsagePageKey)
                let usage = Self.intProperty(device, key: kIOHIDPrimaryUsageKey)
                let devOpen = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))

                if usagePage == 0x0020 && usage == 0x008A {
                    if devOpen == kIOReturnSuccess {
                        foundLid = true
                        lock.lock(); lidDevice = device; openedDevices.append((device, nil)); lock.unlock()
                    } else if devOpen == kIOReturnNotPermitted {
                        lidDenied = true
                    }
                } else if usagePage == 0xFF00 && usage == 3 {
                    if devOpen == kIOReturnSuccess { foundIMU = true; registerCallback(device: device, kind: .accel) }
                    else if devOpen == kIOReturnNotPermitted { imuDenied = true }
                } else if usagePage == 0xFF00 && usage == 9 {
                    if devOpen == kIOReturnSuccess { foundIMU = true; registerCallback(device: device, kind: .gyro) }
                    else if devOpen == kIOReturnNotPermitted { imuDenied = true }
                } else if usagePage == 0xFF00 && usage == 4 {
                    if devOpen == kIOReturnSuccess { foundALS = true; registerCallback(device: device, kind: .als) }
                    else if devOpen == kIOReturnNotPermitted { alsDenied = true }
                }
            }
        }

        let mgrDenied = openResult == kIOReturnNotPermitted
        let openHint = mgrDenied ? "Input Monitoring denied" : "Device unavailable"
        lock.lock()
        manager = mgr
        lidHealth = foundLid ? ProbeHealth(kind: .lid, status: .active)
            : ProbeHealth(kind: .lid, status: (lidDenied || mgrDenied) ? .permissionRequired : .unavailable, detail: (lidDenied || mgrDenied) ? "Permission required" : openHint)
        imuHealth = foundIMU ? ProbeHealth(kind: .imu, status: .active)
            : ProbeHealth(kind: .imu, status: (imuDenied || mgrDenied) ? .permissionRequired : .unavailable, detail: (imuDenied || mgrDenied) ? "Permission required" : openHint)
        alsHealth = foundALS ? ProbeHealth(kind: .als, status: .active)
            : ProbeHealth(kind: .als, status: (alsDenied || mgrDenied) ? .permissionRequired : .unavailable, detail: (alsDenied || mgrDenied) ? "Permission required" : openHint)
        lock.unlock()
    }

    public func stop() {
        ioLock.lock()
        lock.lock()
        let mgr = manager
        let devs = openedDevices
        manager = nil
        lidDevice = nil
        openedDevices.removeAll()
        accelSamples.removeAll()
        gyroSamples.removeAll()
        latestALS = nil
        latestALSAt = nil
        lock.unlock()
        ioLock.unlock()

        guard mgr != nil || !devs.isEmpty else { return }
        if Thread.isMainThread {
            Self.closeHID(manager: mgr, devices: devs)
        } else {
            DispatchQueue.main.sync {
                Self.closeHID(manager: mgr, devices: devs)
            }
        }
    }

    private static func closeHID(
        manager: IOHIDManager?,
        devices: [(device: IOHIDDevice, buffer: UnsafeMutableBufferPointer<UInt8>?)]
    ) {
        for entry in devices {
            if let buf = entry.buffer, let base = buf.baseAddress {
                IOHIDDeviceRegisterInputReportCallback(entry.device, base, buf.count, nil, nil)
            }
            IOHIDDeviceClose(entry.device, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        if let manager {
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        for entry in devices {
            entry.buffer?.deallocate()
        }
    }

    public func read() -> SPUReading {
        ioLock.lock()
        let lid: IOHIDDevice?
        lock.lock()
        lid = lidDevice
        let now = Date()
        let cutoff = now.addingTimeInterval(-1.5)
        accelSamples.removeAll { $0.0 < cutoff }
        gyroSamples.removeAll { $0.0 < cutoff }
        let accels = accelSamples
        let gyros = gyroSamples
        let hadALS = latestALSAt != nil
        let als: Double? = (latestALSAt.map { now.timeIntervalSince($0) <= 30 } ?? false) ? latestALS : nil
        var hIMU = imuHealth
        var hLid = lidHealth
        var hALS = alsHealth
        lock.unlock()

        let lidAngle = lid.flatMap { Self.readLidAngle($0) }
        ioLock.unlock()

        if lid != nil && lidAngle != nil {
            hLid = ProbeHealth(kind: .lid, status: .active, detail: String(format: "%.1f deg", lidAngle!))
        }
        if let als {
            hALS = ProbeHealth(kind: .als, status: .active, detail: String(format: "%.1f lux", als))
        } else if hadALS && hALS.status == .active {
            hALS = ProbeHealth(kind: .als, status: .idle, detail: "Stale reading")
        }

        var rms: Double?
        var peakImpact: Double?
        var carrying: Bool?
        if !accels.isEmpty {
            let mags = accels.map { sqrt($0.1 * $0.1 + $0.2 * $0.2 + $0.3 * $0.3) }
            let meanMag = mags.reduce(0.0, +) / Double(mags.count)
            let deviations = mags.map { abs($0 - meanMag) }
            let sumSq = deviations.reduce(0.0) { $0 + $1 * $1 }
            let computedRMS = sqrt(sumSq / Double(deviations.count))
            let peak = deviations.max() ?? 0
            let maxGyro = gyros.map(\.1).max() ?? 0
            rms = computedRMS
            peakImpact = peak
            carrying = computedRMS > 0.08 && maxGyro > 12.0
            hIMU = ProbeHealth(kind: .imu, status: .active, detail: "\(accels.count) samples/1.5s")
        }

        return SPUReading(
            imuVibrationRMS: rms, imuPeakImpact: peakImpact, imuCarrying: carrying,
            lidAngleDeg: lidAngle, ambientLight: als, healths: [hIMU, hLid, hALS]
        )
    }

    private enum SubKind { case accel, gyro, als }

    private func registerCallback(device: IOHIDDevice, kind: SubKind) {
        let context = Unmanaged.passUnretained(self).toOpaque()
        let maxIn = Self.intProperty(device, key: kIOHIDMaxInputReportSizeKey)
        let size = max(64, maxIn > 0 ? maxIn : 64)
        let buffer = UnsafeMutableBufferPointer<UInt8>.allocate(capacity: size)
        buffer.initialize(repeating: 0)
        let callback: IOHIDReportCallback
        switch kind {
        case .accel:
            callback = { context, _, _, _, _, report, length in
                guard let context, length >= 18 else { return }
                let probe = Unmanaged<SPUSensorProbe>.fromOpaque(context).takeUnretainedValue()
                probe.appendAccel(SPUSensorProbe.parseVector(report: report, length: length))
            }
        case .gyro:
            callback = { context, _, _, _, _, report, length in
                guard let context, length >= 18 else { return }
                let probe = Unmanaged<SPUSensorProbe>.fromOpaque(context).takeUnretainedValue()
                let xyz = SPUSensorProbe.parseVector(report: report, length: length)
                probe.appendGyro(sqrt(xyz.0 * xyz.0 + xyz.1 * xyz.1 + xyz.2 * xyz.2))
            }
        case .als:
            callback = { context, _, _, _, _, report, length in
                guard let context, length >= 44 else { return }
                let probe = Unmanaged<SPUSensorProbe>.fromOpaque(context).takeUnretainedValue()
                let raw = SPUSensorProbe.parseUInt32LE(report, offset: 40)
                let lux = Double(Float(bitPattern: raw))
                guard lux.isFinite && lux >= 0 && lux < 1_000_000 else { return }
                probe.setALS(lux)
            }
        }
        if let base = buffer.baseAddress {
            IOHIDDeviceRegisterInputReportCallback(device, base, buffer.count, callback, context)
        }
        lock.lock()
        openedDevices.append((device, buffer))
        lock.unlock()
    }

    private func appendAccel(_ xyz: (Double, Double, Double)) {
        lock.lock()
        accelSamples.append((Date(), xyz.0, xyz.1, xyz.2))
        if accelSamples.count > 2000 { accelSamples.removeFirst(accelSamples.count - 2000) }
        lock.unlock()
    }

    private func appendGyro(_ mag: Double) {
        lock.lock()
        gyroSamples.append((Date(), mag))
        if gyroSamples.count > 2000 { gyroSamples.removeFirst(gyroSamples.count - 2000) }
        lock.unlock()
    }

    private func setALS(_ value: Double) {
        lock.lock()
        latestALS = value
        latestALSAt = Date()
        lock.unlock()
    }

    private static func readLidAngle(_ device: IOHIDDevice) -> Double? {
        var report = [UInt8](repeating: 0, count: 8)
        var length = report.count
        let result = IOHIDDeviceGetReport(device, kIOHIDReportTypeFeature, 1, &report, &length)
        guard result == kIOReturnSuccess, length >= 3 else { return nil }
        let raw = UInt16(report[1]) | (UInt16(report[2]) << 8)
        let angle = raw > 360 ? Double(raw) / 100.0 : Double(raw)
        return (0...190).contains(angle) ? angle : nil
    }

    private static func intProperty(_ device: IOHIDDevice, key: String) -> Int {
        guard let value = IOHIDDeviceGetProperty(device, key as CFString) as? NSNumber else { return -1 }
        return value.intValue
    }

    private static func parseVector(report: UnsafeMutablePointer<UInt8>, length: Int) -> (Double, Double, Double) {
        guard length >= 18 else { return (0, 0, 0) }
        let scale = 65536.0
        return (
            Double(Int32(bitPattern: parseUInt32LE(report, offset: 6))) / scale,
            Double(Int32(bitPattern: parseUInt32LE(report, offset: 10))) / scale,
            Double(Int32(bitPattern: parseUInt32LE(report, offset: 14))) / scale
        )
    }

    private static func parseUInt32LE(_ ptr: UnsafeMutablePointer<UInt8>, offset: Int) -> UInt32 {
        UInt32(ptr[offset]) | (UInt32(ptr[offset + 1]) << 8)
            | (UInt32(ptr[offset + 2]) << 16) | (UInt32(ptr[offset + 3]) << 24)
    }
}
