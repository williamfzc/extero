// Protocol and coordinator uniting all Extero hardware and OS probes into SignalSample snapshots.
// Lives in ExteroSensors and shields callers from framework-specific callbacks and TCC hazards.

import ExteroCore
import Foundation

public protocol SensorProbe: AnyObject, Sendable {
    func start()
    func stop()
}

public final class SensorHub: @unchecked Sendable {
    public let workspace = WorkspaceProbe()
    public let input = InputActivityProbe()
    public let audio = AudioMeetingProbe()
    public let spu = SPUSensorProbe()
    public let headphones = HeadphoneMotionProbe()
    public let ble: BLEProximityProbe

    private let lock = NSLock()
    private var started = false

    public init(config: ExteroConfig = .default) {
        self.ble = BLEProximityProbe(targetNameSubstring: config.trackedBluetoothName)
    }

    public func start() {
        lock.lock()
        guard !started else { lock.unlock(); return }
        started = true
        lock.unlock()

        workspace.start()
        input.start()
        audio.start()
        spu.start()
        headphones.start()
        ble.start()
    }

    public func stop() {
        lock.lock()
        guard started else { lock.unlock(); return }
        started = false
        lock.unlock()

        ble.stop()
        headphones.stop()
        spu.stop()
        audio.stop()
        input.stop()
        workspace.stop()
    }

    public func sample(now: Date = Date()) -> SignalSample {
        let ws = workspace.read()
        let inp = input.read(now: now, frontmostBundleId: ws.bundleId)
        let aud = audio.read()
        let hw = spu.read()
        let hp = headphones.read()
        let b = ble.read()

        var healths: [ProbeHealth] = []
        healths.append(ws.health)
        healths.append(inp.health)
        healths.append(aud.health)
        healths.append(contentsOf: hw.healths)
        healths.append(hp.health)
        healths.append(b.health)

        return SignalSample(
            timestamp: now,
            frontmostApp: ws.frontmostApp,
            bundleId: ws.bundleId,
            windowTitle: ws.windowTitle,
            screenLocked: ws.screenLocked,
            displayCount: ws.displayCount,
            externalDisplay: ws.externalDisplay,
            screenMirroring: ws.screenMirroring,
            onACPower: ws.onACPower,
            idleSeconds: inp.idleSeconds,
            keystrokesPerMin: inp.keystrokesPerMin,
            backspaceRatio: inp.backspaceRatio,
            appSwitchesPerMin: inp.appSwitchesPerMin,
            micInUse: aud.micInUse,
            audioPlaying: aud.audioPlaying,
            airpodsConnected: aud.airpodsConnected,
            micClients: aud.micClients,
            audioOutputClients: aud.audioOutputClients,
            outputDeviceName: aud.outputDeviceName,
            imuVibrationRMS: hw.imuVibrationRMS,
            imuPeakImpact: hw.imuPeakImpact,
            imuCarrying: hw.imuCarrying,
            lidAngleDeg: hw.lidAngleDeg,
            ambientLight: hw.ambientLight,
            airpodsPosture: hp.posture,
            bleRSSI: b.rssi,
            probeHealths: healths
        )
    }

    /// Starts probes briefly to allow initial asynchronous callbacks, takes one sample, then stops.
    public func probeOnce(dwellSeconds: Double = 0.6) -> SignalSample {
        start()
        let deadline = Date().addingTimeInterval(dwellSeconds)
        while Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        let snapshot = sample()
        stop()
        return snapshot
    }
}
