// Reads frontmost app, screen lock state, display topology, power source, and optional window title.
// Lives in ExteroSensors; never prompts for Accessibility in headless mode.

import AppKit
import ApplicationServices
import CoreGraphics
import ExteroCore
import Foundation
import IOKit.ps

public struct WorkspaceReading: Sendable {
    public let frontmostApp: String?
    public let bundleId: String?
    public let windowTitle: String?
    public let screenLocked: Bool
    public let displayCount: Int
    public let externalDisplay: Bool
    public let screenMirroring: Bool
    public let onACPower: Bool
    public let health: ProbeHealth
}

public final class WorkspaceProbe: SensorProbe, @unchecked Sendable {
    private let lock = NSLock()
    private var screenLocked = false
    private var observers: [NSObjectProtocol] = []

    public init() {}
    deinit { stop() }

    public func start() {
        lock.lock()
        guard observers.isEmpty else { lock.unlock(); return }
        screenLocked = Self.isSessionLocked()
        lock.unlock()

        let dnc = DistributedNotificationCenter.default()
        let lockObs = dnc.addObserver(
            forName: NSNotification.Name("com.apple.screenIsLocked"),
            object: nil, queue: nil
        ) { [weak self] _ in
            self?.setLocked(true)
        }
        let unlockObs = dnc.addObserver(
            forName: NSNotification.Name("com.apple.screenIsUnlocked"),
            object: nil, queue: nil
        ) { [weak self] _ in
            self?.setLocked(false)
        }
        let wnc = NSWorkspace.shared.notificationCenter
        let sleepObs = wnc.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil, queue: nil
        ) { [weak self] _ in
            self?.setLocked(true)
        }
        let wakeObs = wnc.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil, queue: nil
        ) { [weak self] _ in
            self?.setLocked(Self.isSessionLocked())
        }

        lock.lock()
        observers = [lockObs, unlockObs, sleepObs, wakeObs]
        lock.unlock()
    }

    public func stop() {
        lock.lock()
        let current = observers
        observers.removeAll()
        lock.unlock()

        let dnc = DistributedNotificationCenter.default()
        let wnc = NSWorkspace.shared.notificationCenter
        for obs in current {
            dnc.removeObserver(obs)
            wnc.removeObserver(obs)
        }
    }

    private func setLocked(_ value: Bool) {
        lock.lock()
        screenLocked = value
        lock.unlock()
    }

    public func read() -> WorkspaceReading {
        lock.lock()
        let locked = screenLocked
        lock.unlock()

        let frontApp = NSWorkspace.shared.frontmostApplication
        let appName = frontApp?.localizedName
        let bundleId = frontApp?.bundleIdentifier

        let windowTitle: String? = frontApp.flatMap { app in
            AXIsProcessTrusted() ? Self.focusedWindowTitle(pid: app.processIdentifier) : nil
        }

        var displayIDs = [CGDirectDisplayID](repeating: 0, count: 16)
        var displayCount: UInt32 = 0
        CGGetActiveDisplayList(UInt32(displayIDs.count), &displayIDs, &displayCount)
        let activeIDs = Array(displayIDs.prefix(Int(displayCount)))
        let external = activeIDs.contains { CGDisplayIsBuiltin($0) == 0 }
        let mirroring = activeIDs.contains { CGDisplayIsInMirrorSet($0) != 0 }

        let onAC = Self.isOnACPower()
        let detail = AXIsProcessTrusted() ? "ax=granted" : "ax=optional"

        let isLoginWindow = bundleId == "com.apple.loginwindow" || appName == "loginwindow"
        let effectiveLocked = locked || Self.isSessionLocked() || isLoginWindow

        return WorkspaceReading(
            frontmostApp: appName,
            bundleId: bundleId,
            windowTitle: windowTitle,
            screenLocked: effectiveLocked,
            displayCount: max(Int(displayCount), 0),
            externalDisplay: external,
            screenMirroring: mirroring,
            onACPower: onAC,
            health: ProbeHealth(kind: .workspace, status: .active, detail: detail)
        )
    }

    private static func focusedWindowTitle(pid: pid_t) -> String? {
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.2)
        var windowValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &windowValue) == .success,
              let windowRef = windowValue,
              CFGetTypeID(windowRef) == AXUIElementGetTypeID() else {
            return nil
        }
        let windowElement = unsafeDowncast(windowRef, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(windowElement, 0.2)
        var titleValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(windowElement, kAXTitleAttribute as CFString, &titleValue) == .success,
              let title = titleValue as? String else {
            return nil
        }
        return title.isEmpty ? nil : title
    }

    private static func isSessionLocked() -> Bool {
        guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        if let locked = dict["CGSSessionScreenIsLocked"] as? Bool { return locked }
        if let num = dict["CGSSessionScreenIsLocked"] as? NSNumber { return num.boolValue }
        return false
    }

    private static func isOnACPower() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef],
              !list.isEmpty else {
            return true
        }
        for source in list {
            if let desc = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
               let state = desc[kIOPSPowerSourceStateKey as String] as? String {
                if state == kIOPSACPowerValue as String { return true }
                if state == kIOPSBatteryPowerValue as String { return false }
            }
        }
        return true
    }
}
