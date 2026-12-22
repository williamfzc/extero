// Domain primitives for Extero: Signal, State, Segment, Event, summary, and config models.
// Lives in ExteroCore (pure Foundation, zero hardware or UI dependencies).

import Foundation

public enum ProbeKind: String, Codable, Sendable, CaseIterable, Hashable {
    case workspace, input, audio, imu, lid, als, airpods, ble
}

public enum ProbeStatus: String, Codable, Sendable, Equatable {
    case active, idle, permissionRequired, unavailable
}

public struct ProbeHealth: Codable, Sendable, Equatable {
    public var kind: ProbeKind
    public var status: ProbeStatus
    public var detail: String?

    public init(kind: ProbeKind, status: ProbeStatus, detail: String? = nil) {
        self.kind = kind
        self.status = status
        self.detail = detail
    }
}

public enum PresenceState: String, Codable, Sendable, Equatable {
    case active, idle, away, carrying
}

public enum AudioMode: String, Codable, Sendable, Equatable {
    case none, playback, micInput, duplex
}

public enum PostureState: String, Codable, Sendable, Equatable {
    case facing, lookingDown, turnedAway, leaningBack, still, notWorn, unknown
}

public enum PlaceKind: String, Codable, Sendable, Equatable {
    case deskDocked, mobile, presenting, unknown
}

public struct SignalSample: Codable, Sendable, Equatable {
    public var timestamp: Date
    public var frontmostApp: String?
    public var bundleId: String?
    public var windowTitle: String?
    public var screenLocked: Bool
    public var displayCount: Int
    public var externalDisplay: Bool
    public var screenMirroring: Bool
    public var onACPower: Bool
    public var idleSeconds: Double
    public var keystrokesPerMin: Double?
    public var backspaceRatio: Double?
    public var appSwitchesPerMin: Double?
    public var micInUse: Bool
    public var audioPlaying: Bool
    public var airpodsConnected: Bool
    public var micClients: [String]
    public var audioOutputClients: [String]
    public var outputDeviceName: String?
    public var imuVibrationRMS: Double?
    public var imuPeakImpact: Double?
    public var imuCarrying: Bool?
    public var lidAngleDeg: Double?
    public var ambientLight: Double?
    public var airpodsPosture: PostureState?
    public var bleRSSI: Int?
    public var probeHealths: [ProbeHealth]

    public init(
        timestamp: Date = Date(),
        frontmostApp: String? = nil, bundleId: String? = nil, windowTitle: String? = nil,
        screenLocked: Bool = false, displayCount: Int = 1, externalDisplay: Bool = false,
        screenMirroring: Bool = false, onACPower: Bool = true, idleSeconds: Double = 0,
        keystrokesPerMin: Double? = nil, backspaceRatio: Double? = nil, appSwitchesPerMin: Double? = nil,
        micInUse: Bool = false, audioPlaying: Bool = false, airpodsConnected: Bool = false,
        micClients: [String] = [], audioOutputClients: [String] = [], outputDeviceName: String? = nil,
        imuVibrationRMS: Double? = nil, imuPeakImpact: Double? = nil, imuCarrying: Bool? = nil,
        lidAngleDeg: Double? = nil, ambientLight: Double? = nil, airpodsPosture: PostureState? = nil,
        bleRSSI: Int? = nil, probeHealths: [ProbeHealth] = []
    ) {
        self.timestamp = timestamp
        self.frontmostApp = frontmostApp
        self.bundleId = bundleId
        self.windowTitle = windowTitle
        self.screenLocked = screenLocked
        self.displayCount = displayCount
        self.externalDisplay = externalDisplay
        self.screenMirroring = screenMirroring
        self.onACPower = onACPower
        self.idleSeconds = idleSeconds
        self.keystrokesPerMin = keystrokesPerMin
        self.backspaceRatio = backspaceRatio
        self.appSwitchesPerMin = appSwitchesPerMin
        self.micInUse = micInUse
        self.audioPlaying = audioPlaying
        self.airpodsConnected = airpodsConnected
        self.micClients = micClients
        self.audioOutputClients = audioOutputClients
        self.outputDeviceName = outputDeviceName
        self.imuVibrationRMS = imuVibrationRMS
        self.imuPeakImpact = imuPeakImpact
        self.imuCarrying = imuCarrying
        self.lidAngleDeg = lidAngleDeg
        self.ambientLight = ambientLight
        self.airpodsPosture = airpodsPosture
        self.bleRSSI = bleRSSI
        self.probeHealths = probeHealths
    }
}

public struct DesktopState: Codable, Sendable, Equatable {
    public var timestamp: Date
    public var presence: PresenceState
    public var audioMode: AudioMode
    public var posture: PostureState
    public var place: PlaceKind
    public var screenLocked: Bool
    public var idleSeconds: Double
    public var frontmostApp: String?
    public var bundleId: String?
    public var windowTitle: String?
    public var displayCount: Int
    public var onACPower: Bool
    public var micClients: [String]
    public var audioOutputClients: [String]
    public var keystrokesPerMin: Double?
    public var backspaceRatio: Double?
    public var appSwitchesPerMin: Double?
    public var lidAngleDeg: Double?
    public var ambientLight: Double?
    public var imuVibrationRMS: Double?
    public var bleRSSI: Int?
    public var activeProbes: [ProbeKind]
    public var probeHealths: [ProbeHealth]

    public init(
        timestamp: Date, presence: PresenceState, audioMode: AudioMode = .none,
        posture: PostureState = .unknown, place: PlaceKind = .unknown,
        screenLocked: Bool = false, idleSeconds: Double = 0,
        frontmostApp: String? = nil, bundleId: String? = nil, windowTitle: String? = nil,
        displayCount: Int = 1, onACPower: Bool = true,
        micClients: [String] = [], audioOutputClients: [String] = [],
        keystrokesPerMin: Double? = nil, backspaceRatio: Double? = nil, appSwitchesPerMin: Double? = nil,
        lidAngleDeg: Double? = nil, ambientLight: Double? = nil, imuVibrationRMS: Double? = nil,
        bleRSSI: Int? = nil, activeProbes: [ProbeKind] = [], probeHealths: [ProbeHealth] = []
    ) {
        self.timestamp = timestamp
        self.presence = presence
        self.audioMode = audioMode
        self.posture = posture
        self.place = place
        self.screenLocked = screenLocked
        self.idleSeconds = idleSeconds
        self.frontmostApp = frontmostApp
        self.bundleId = bundleId
        self.windowTitle = windowTitle
        self.displayCount = displayCount
        self.onACPower = onACPower
        self.micClients = micClients
        self.audioOutputClients = audioOutputClients
        self.keystrokesPerMin = keystrokesPerMin
        self.backspaceRatio = backspaceRatio
        self.appSwitchesPerMin = appSwitchesPerMin
        self.lidAngleDeg = lidAngleDeg
        self.ambientLight = ambientLight
        self.imuVibrationRMS = imuVibrationRMS
        self.bleRSSI = bleRSSI
        self.activeProbes = activeProbes
        self.probeHealths = probeHealths
    }
}

public struct TimelineSegment: Codable, Sendable, Equatable {
    public var id: String
    public var start: Date
    public var end: Date
    public var presence: PresenceState
    public var audioMode: AudioMode
    public var place: PlaceKind
    public var frontmostApp: String?
    public var bundleId: String?
    public var micClients: [String]

    public init(
        id: String = UUID().uuidString, start: Date, end: Date,
        presence: PresenceState, audioMode: AudioMode = .none, place: PlaceKind = .unknown,
        frontmostApp: String? = nil, bundleId: String? = nil, micClients: [String] = []
    ) {
        self.id = id
        self.start = start
        self.end = end
        self.presence = presence
        self.audioMode = audioMode
        self.place = place
        self.frontmostApp = frontmostApp
        self.bundleId = bundleId
        self.micClients = micClients
    }

    public var durationSeconds: Double { max(0, end.timeIntervalSince(start)) }
}

public enum EventKind: String, Codable, Sendable, Equatable {
    case userLeft, userReturned, carryingStarted
    case micStarted, micEnded, duplexAudioStarted, duplexAudioEnded
}

public struct StateEvent: Codable, Sendable, Equatable {
    public var timestamp: Date
    public var kind: EventKind
    public var fromPresence: PresenceState?
    public var toPresence: PresenceState?
    public var detail: String?

    public init(
        timestamp: Date, kind: EventKind,
        fromPresence: PresenceState? = nil, toPresence: PresenceState? = nil, detail: String? = nil
    ) {
        self.timestamp = timestamp
        self.kind = kind
        self.fromPresence = fromPresence
        self.toPresence = toPresence
        self.detail = detail
    }
}

public struct ExteroConfig: Codable, Sendable, Equatable {
    public var sampleIntervalSeconds: Double
    public var trackedBluetoothName: String?
    public var bleAwayRSSIThreshold: Int
    public var allowHooks: Bool

    public init(
        sampleIntervalSeconds: Double = 1.0, trackedBluetoothName: String? = nil,
        bleAwayRSSIThreshold: Int = -80, allowHooks: Bool = true
    ) {
        self.sampleIntervalSeconds = sampleIntervalSeconds
        self.trackedBluetoothName = trackedBluetoothName
        self.bleAwayRSSIThreshold = bleAwayRSSIThreshold
        self.allowHooks = allowHooks
    }

    private enum CodingKeys: String, CodingKey {
        case sampleIntervalSeconds, trackedBluetoothName, bleAwayRSSIThreshold, allowHooks
    }

    private enum LegacyCodingKeys: String, CodingKey {
        case allowTriggerCommands
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let legacy = try decoder.container(keyedBy: LegacyCodingKeys.self)
        self.sampleIntervalSeconds = try c.decodeIfPresent(Double.self, forKey: .sampleIntervalSeconds) ?? 1.0
        self.trackedBluetoothName = try c.decodeIfPresent(String.self, forKey: .trackedBluetoothName)
        self.bleAwayRSSIThreshold = try c.decodeIfPresent(Int.self, forKey: .bleAwayRSSIThreshold) ?? -80
        self.allowHooks = try c.decodeIfPresent(Bool.self, forKey: .allowHooks)
            ?? legacy.decodeIfPresent(Bool.self, forKey: .allowTriggerCommands)
            ?? true
    }

    public static let `default` = ExteroConfig()
}
