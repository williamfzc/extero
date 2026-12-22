// Wraps CMHeadphoneMotionManager for AirPods head posture without touching the camera.
// Safely refuses to start when NSMotionUsageDescription is absent (e.g. bare CLI invocation).

import CoreMotion
import ExteroCore
import Foundation

public struct HeadphoneReading: Sendable {
    public let posture: PostureState?
    public let health: ProbeHealth
}

public final class HeadphoneMotionProbe: NSObject, SensorProbe, CMHeadphoneMotionManagerDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var manager: CMHeadphoneMotionManager?
    private var latestPosture: PostureState?
    private var lastMotionAt: Date?
    private var health = ProbeHealth(kind: .airpods, status: .unavailable, detail: "Not started")

    public override init() { super.init() }
    deinit { stop() }

    public func start() {
        lock.lock()
        guard manager == nil else { lock.unlock(); return }
        lock.unlock()

        guard Bundle.main.object(forInfoDictionaryKey: "NSMotionUsageDescription") != nil else {
            lock.lock()
            health = ProbeHealth(
                kind: .airpods,
                status: .unavailable,
                detail: "Requires Extero.app bundle with NSMotionUsageDescription"
            )
            lock.unlock()
            return
        }

        let auth = CMHeadphoneMotionManager.authorizationStatus()
        guard auth != .denied && auth != .restricted else {
            lock.lock()
            health = ProbeHealth(kind: .airpods, status: .permissionRequired, detail: "Motion permission denied")
            lock.unlock()
            return
        }

        let mgr = CMHeadphoneMotionManager()
        guard mgr.isDeviceMotionAvailable else {
            lock.lock()
            health = ProbeHealth(kind: .airpods, status: .idle, detail: "No motion-capable headphones")
            lock.unlock()
            return
        }

        mgr.delegate = self
        let queue = OperationQueue()
        queue.name = "com.extero.headphone-motion"
        queue.maxConcurrentOperationCount = 1

        lock.lock()
        manager = mgr
        health = ProbeHealth(kind: .airpods, status: .idle, detail: "Waiting for AirPods")
        lock.unlock()

        mgr.startDeviceMotionUpdates(to: queue) { [weak self] motion, _ in
            guard let self, let motion else { return }
            let posture = Self.classify(motion)
            self.lock.lock()
            self.latestPosture = posture
            self.lastMotionAt = Date()
            self.health = ProbeHealth(kind: .airpods, status: .active, detail: posture.rawValue)
            self.lock.unlock()
        }
    }

    public func stop() {
        lock.lock()
        let mgr = manager
        manager = nil
        latestPosture = nil
        lastMotionAt = nil
        health = ProbeHealth(kind: .airpods, status: .unavailable, detail: "Not started")
        lock.unlock()

        mgr?.delegate = nil
        mgr?.stopDeviceMotionUpdates()
    }

    public func headphoneMotionManagerDidDisconnect(_ manager: CMHeadphoneMotionManager) {
        lock.lock()
        latestPosture = nil
        lastMotionAt = nil
        health = ProbeHealth(kind: .airpods, status: .idle, detail: "Waiting for AirPods")
        lock.unlock()
    }

    public func read() -> HeadphoneReading {
        lock.lock()
        defer { lock.unlock() }
        if let last = lastMotionAt, Date().timeIntervalSince(last) > 5 {
            latestPosture = nil
            lastMotionAt = nil
            health = ProbeHealth(kind: .airpods, status: .idle, detail: "Waiting for AirPods")
        }
        return HeadphoneReading(posture: latestPosture, health: health)
    }

    private static func classify(_ motion: CMDeviceMotion) -> PostureState {
        let pitch = motion.attitude.pitch
        let yaw = motion.attitude.yaw
        let rot = motion.rotationRate
        let angSpeed = sqrt(rot.x * rot.x + rot.y * rot.y + rot.z * rot.z)

        if pitch < -0.32 { return .lookingDown }
        if pitch > 0.35 { return .leaningBack }
        if abs(yaw) > 0.60 { return .turnedAway }
        if angSpeed < 0.01 { return .still }
        return .facing
    }
}
