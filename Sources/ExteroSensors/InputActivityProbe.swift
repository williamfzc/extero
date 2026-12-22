// Tracks system idle time, app switches, and optional passive keystroke cadence (never key content).
// Uses CGEventSource without permissions; upgrades to a listen-only CGEventTap when Accessibility is trusted.

import ApplicationServices
import CoreGraphics
import ExteroCore
import Foundation

public struct InputReading: Sendable {
    public let idleSeconds: Double
    public let keystrokesPerMin: Double?
    public let backspaceRatio: Double?
    public let appSwitchesPerMin: Double?
    public let health: ProbeHealth
}

public final class InputActivityProbe: SensorProbe, @unchecked Sendable {
    private let lock = NSLock()
    private var keyTimestamps: [Date] = []
    private var backspaceTimestamps: [Date] = []
    private var appSwitchTimestamps: [Date] = []
    private var lastBundleId: String?
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var tapActive = false
    private var started = false

    public init() {}
    deinit { stop() }

    public func start() {
        lock.lock()
        started = true
        lock.unlock()
        tryStartEventTap()
    }

    private func tryStartEventTap() {
        guard AXIsProcessTrusted() else { return }
        lock.lock()
        guard eventTap == nil else { lock.unlock(); return }
        lock.unlock()

        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: { _, type, event, refcon in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let probe = Unmanaged<InputActivityProbe>.fromOpaque(refcon).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    probe.reenableTap()
                    return Unmanaged.passUnretained(event)
                }
                guard type == .keyDown else { return Unmanaged.passUnretained(event) }
                let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
                probe.recordKey(isBackspace: keyCode == 51)
                return Unmanaged.passUnretained(event)
            },
            userInfo: refcon
        ) else {
            return
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        lock.lock()
        eventTap = tap
        runLoopSource = source
        tapActive = true
        lock.unlock()
    }

    private func reenableTap() {
        lock.lock()
        let tap = eventTap
        lock.unlock()
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: true)
        }
    }

    public func stop() {
        lock.lock()
        started = false
        let tap = eventTap
        let source = runLoopSource
        eventTap = nil
        runLoopSource = nil
        tapActive = false
        lock.unlock()

        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
    }

    private func recordKey(isBackspace: Bool) {
        let now = Date()
        lock.lock()
        keyTimestamps.append(now)
        if isBackspace { backspaceTimestamps.append(now) }
        prune(now: now)
        lock.unlock()
    }

    private func prune(now: Date) {
        let cutoff = now.addingTimeInterval(-60)
        keyTimestamps.removeAll { $0 < cutoff }
        backspaceTimestamps.removeAll { $0 < cutoff }
        appSwitchTimestamps.removeAll { $0 < cutoff }
    }

    public func read(now: Date = Date(), frontmostBundleId: String?) -> InputReading {
        lock.lock()
        let shouldRetryTap = started && !tapActive
        lock.unlock()
        if shouldRetryTap && AXIsProcessTrusted() {
            tryStartEventTap()
        }

        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .nullInputEventType)
        let safeIdle = idle.isFinite && idle >= 0 ? idle : 0

        lock.lock()
        if let bundle = frontmostBundleId, let prev = lastBundleId, bundle != prev {
            appSwitchTimestamps.append(now)
        }
        if let bundle = frontmostBundleId {
            lastBundleId = bundle
        }
        prune(now: now)
        let keys = keyTimestamps.count
        let backspaces = backspaceTimestamps.count
        let switches = appSwitchTimestamps.count
        let hasTap = tapActive
        lock.unlock()

        let kpm: Double? = hasTap ? Double(keys) : nil
        let ratio: Double? = hasTap && keys > 0 ? Double(backspaces) / Double(keys) : (hasTap ? 0.0 : nil)
        let detail = hasTap ? "cadence=active" : "idle-only (ax optional)"

        return InputReading(
            idleSeconds: safeIdle,
            keystrokesPerMin: kpm,
            backspaceRatio: ratio,
            appSwitchesPerMin: Double(switches),
            health: ProbeHealth(kind: .input, status: .active, detail: detail)
        )
    }
}

private extension CGEventType {
    static let nullInputEventType = CGEventType(rawValue: ~0)!
}
