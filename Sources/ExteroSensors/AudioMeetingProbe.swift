// Queries CoreAudio device running flags without opening the microphone (zero orange privacy dot).
// Detects active meetings, audio playback, and AirPods/Beats output routing; safe on headless CI.

import CoreAudio
import ExteroCore
import Foundation

public struct AudioReading: Sendable {
    public let micInUse: Bool
    public let audioPlaying: Bool
    public let airpodsConnected: Bool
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

        if inputID == 0 && outputID == 0 {
            return AudioReading(
                micInUse: false,
                audioPlaying: false,
                airpodsConnected: false,
                outputDeviceName: nil,
                health: ProbeHealth(kind: .audio, status: .unavailable, detail: "No audio devices")
            )
        }

        let micRunning = inputID != 0 ? Self.isRunningSomewhere(deviceID: inputID) : false
        let outRunning = outputID != 0 ? Self.isRunningSomewhere(deviceID: outputID) : false
        let outName = outputID != 0 ? Self.deviceName(deviceID: outputID) : nil
        let isAirpods = outName.map {
            let lower = $0.lowercased()
            return lower.contains("airpods") || lower.contains("beats")
        } ?? false

        return AudioReading(
            micInUse: micRunning,
            audioPlaying: outRunning,
            airpodsConnected: isAirpods,
            outputDeviceName: outName,
            health: ProbeHealth(kind: .audio, status: .active, detail: outName)
        )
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
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &address) else { return false }

        var running: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &running)
        return status == noErr && running != 0
    }

    private static func deviceName(deviceID: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceNameCFString,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &address) else { return nil }

        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &name)
        guard status == noErr, let cfName = name?.takeRetainedValue() else { return nil }
        return cfName as String
    }
}
