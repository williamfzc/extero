// Queries CoreAudio device and process-level running flags without opening the microphone.
// Reports active input/output client bundle IDs and AirPods/Beats routing; safe on headless CI.

import CoreAudio
import ExteroCore
import Foundation

public struct AudioReading: Sendable {
    public let micInUse: Bool
    public let audioPlaying: Bool
    public let airpodsConnected: Bool
    public let micClients: [String]
    public let audioOutputClients: [String]
    public let outputDeviceName: String?
    public let health: ProbeHealth
}

public final class AudioMeetingProbe: SensorProbe, @unchecked Sendable {
    public init() {}
    public func start() {}
    public func stop() {}

    public func read() -> AudioReading {
        let inputID = Self.defaultDeviceID(selector: kAudioHardwarePropertyDefaultInputDevice)
        let outputID = Self.defaultDeviceID(selector: kAudioHardwarePropertyDefaultOutputDevice)
        let clients = Self.activeAudioClients()

        if inputID == 0 && outputID == 0 && clients.input.isEmpty && clients.output.isEmpty {
            return AudioReading(
                micInUse: false,
                audioPlaying: false,
                airpodsConnected: false,
                micClients: [],
                audioOutputClients: [],
                outputDeviceName: nil,
                health: ProbeHealth(kind: .audio, status: .unavailable, detail: "No audio devices")
            )
        }

        let micRunning = (inputID != 0 ? Self.isRunningSomewhere(deviceID: inputID) : false) || !clients.input.isEmpty
        let outRunning = (outputID != 0 ? Self.isRunningSomewhere(deviceID: outputID) : false) || !clients.output.isEmpty
        let outName = outputID != 0 ? Self.deviceName(deviceID: outputID) : nil
        let isAirpods = outName.map {
            let lower = $0.lowercased()
            return lower.contains("airpods") || lower.contains("beats")
        } ?? false

        return AudioReading(
            micInUse: micRunning,
            audioPlaying: outRunning,
            airpodsConnected: isAirpods,
            micClients: clients.input,
            audioOutputClients: clients.output,
            outputDeviceName: outName,
            health: ProbeHealth(kind: .audio, status: .active, detail: outName)
        )
    }

    private static func activeAudioClients() -> (input: [String], output: [String]) {
        let systemObject = AudioObjectID(kAudioObjectSystemObject)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(systemObject, &address) else { return ([], []) }

        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(systemObject, &address, 0, nil, &size) == noErr, size > 0 else {
            return ([], [])
        }
        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var processIDs = [AudioObjectID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(systemObject, &address, 0, nil, &size, &processIDs) == noErr else {
            return ([], [])
        }

        var inputs = Set<String>()
        var outputs = Set<String>()
        let actualCount = min(count, Int(size) / MemoryLayout<AudioObjectID>.size)
        for objectID in processIDs.prefix(actualCount) {
            let inRunning = uint32Property(objectID: objectID, selector: kAudioProcessPropertyIsRunningInput) != 0
            let outRunning = uint32Property(objectID: objectID, selector: kAudioProcessPropertyIsRunningOutput) != 0
            guard inRunning || outRunning else { continue }

            let bundleID = stringProperty(objectID: objectID, selector: kAudioProcessPropertyBundleID) ?? ""
            let label: String
            if !bundleID.isEmpty {
                label = bundleID
            } else {
                let pid = pidProperty(objectID: objectID)
                label = "pid:\(pid)"
            }
            if inRunning { inputs.insert(label) }
            if outRunning { outputs.insert(label) }
        }
        return (inputs.sorted(), outputs.sorted())
    }

    private static func defaultDeviceID(selector: AudioObjectPropertySelector) -> AudioDeviceID {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let systemObject = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectHasProperty(systemObject, &address) else { return 0 }

        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(systemObject, &address, 0, nil, &size, &deviceID)
        return status == noErr ? deviceID : 0
    }

    private static func isRunningSomewhere(deviceID: AudioDeviceID) -> Bool {
        uint32Property(objectID: deviceID, selector: kAudioDevicePropertyDeviceIsRunningSomewhere) != 0
    }

    private static func deviceName(deviceID: AudioDeviceID) -> String? {
        stringProperty(objectID: deviceID, selector: kAudioDevicePropertyDeviceNameCFString)
    }

    private static func uint32Property(objectID: AudioObjectID, selector: AudioObjectPropertySelector) -> UInt32 {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(objectID, &address) else { return 0 }

        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(objectID, &address, 0, nil, &size, &value)
        return status == noErr ? value : 0
    }

    private static func pidProperty(objectID: AudioObjectID) -> pid_t {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyPID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(objectID, &address) else { return 0 }

        var value: pid_t = 0
        var size = UInt32(MemoryLayout<pid_t>.size)
        let status = AudioObjectGetPropertyData(objectID, &address, 0, nil, &size, &value)
        return status == noErr ? value : 0
    }

    private static func stringProperty(objectID: AudioObjectID, selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(objectID, &address) else { return nil }

        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(objectID, &address, 0, nil, &size, &value)
        guard status == noErr, let cfString = value?.takeRetainedValue() else { return nil }
        return cfString as String
    }
}
