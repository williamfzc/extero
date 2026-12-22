// Domain primitives for Extero: Signal, State, Segment, Event, summary, and config models.
// Lives in ExteroCore (pure Foundation, zero hardware or UI dependencies).

import Foundation

public enum ProbeKind: String, Codable, Sendable, CaseIterable, Hashable {
    case workspace
    case input
    case audio
    case imu
    case lid
    case als
    case airpods
    case ble
}

public enum ProbeStatus: String, Codable, Sendable, Equatable {
    case active
    case idle
    case permissionRequired
    case unavailable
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
    case activeDesk
    case reading
    case phoneDistraction
    case talkingNearby
    case resting
    case meeting
    case carrying
    case away
}

public enum ActivityState: String, Codable, Sendable, Equatable {
    case flow
    case steady
    case struggling
    case idle
}

public enum PostureState: String, Codable, Sendable, Equatable {
    case facing
    case lookingDown
    case turnedAway
    case leaningBack
    case still
    case notWorn
    case unknown
}

public enum PlaceKind: String, Codable, Sendable, Equatable {
    case deskDocked
    case mobile
    case presenting
    case unknown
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
        frontmostApp: String? = nil,
        bundleId: String? = nil,
        windowTitle: String? = nil,
        screenLocked: Bool = false,
        displayCount: Int = 1,
        externalDisplay: Bool = false,
        screenMirroring: Bool = false,
        onACPower: Bool = true,
        idleSeconds: Double = 0,
        keystrokesPerMin: Double? = nil,
        backspaceRatio: Double? = nil,
        appSwitchesPerMin: Double? = nil,
        micInUse: Bool = false,
        audioPlaying: Bool = false,
        airpodsConnected: Bool = false,
        imuVibrationRMS: Double? = nil,
        imuPeakImpact: Double? = nil,
        imuCarrying: Bool? = nil,
        lidAngleDeg: Double? = nil,
        ambientLight: Double? = nil,
        airpodsPosture: PostureState? = nil,
        bleRSSI: Int? = nil,
        probeHealths: [ProbeHealth] = []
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
    public var activity: ActivityState
    public var posture: PostureState
    public var place: PlaceKind
    public var inMeeting: Bool
    public var confidence: Double
    public var frontmostApp: String?
    public var windowTitle: String?
    public var lidAngleDeg: Double?
    public var bleRSSI: Int?
    public var activeProbes: [ProbeKind]
    public var probeHealths: [ProbeHealth]

    public init(
        timestamp: Date,
        presence: PresenceState,
        activity: ActivityState,
        posture: PostureState,
        place: PlaceKind,
        inMeeting: Bool,
        confidence: Double,
        frontmostApp: String? = nil,
        windowTitle: String? = nil,
        lidAngleDeg: Double? = nil,
        bleRSSI: Int? = nil,
        activeProbes: [ProbeKind] = [],
        probeHealths: [ProbeHealth] = []
    ) {
        self.timestamp = timestamp
        self.presence = presence
        self.activity = activity
        self.posture = posture
        self.place = place
        self.inMeeting = inMeeting
        self.confidence = confidence
        self.frontmostApp = frontmostApp
        self.windowTitle = windowTitle
        self.lidAngleDeg = lidAngleDeg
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
    public var activity: ActivityState
    public var place: PlaceKind
    public var frontmostApp: String?
    public var inMeeting: Bool

    public init(
        id: String = UUID().uuidString,
        start: Date,
        end: Date,
        presence: PresenceState,
        activity: ActivityState,
        place: PlaceKind,
        frontmostApp: String? = nil,
        inMeeting: Bool = false
    ) {
        self.id = id
        self.start = start
        self.end = end
        self.presence = presence
        self.activity = activity
        self.place = place
        self.frontmostApp = frontmostApp
        self.inMeeting = inMeeting
    }

    public var durationSeconds: Double {
        max(0, end.timeIntervalSince(start))
    }
}

public enum EventKind: String, Codable, Sendable, Equatable {
    case userLeft
    case userReturned
    case flowStarted
    case flowEnded
    case phoneDistraction
    case meetingStarted
    case meetingEnded
    case carryingStarted
}

public struct StateEvent: Codable, Sendable, Equatable {
    public var timestamp: Date
    public var kind: EventKind
    public var fromPresence: PresenceState?
    public var toPresence: PresenceState?
    public var detail: String?

    public init(
        timestamp: Date,
        kind: EventKind,
        fromPresence: PresenceState? = nil,
        toPresence: PresenceState? = nil,
        detail: String? = nil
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
    public var webhookCommand: String?

    public init(
        sampleIntervalSeconds: Double = 1.0,
        trackedBluetoothName: String? = nil,
        bleAwayRSSIThreshold: Int = -80,
        webhookCommand: String? = nil
    ) {
        self.sampleIntervalSeconds = sampleIntervalSeconds
        self.trackedBluetoothName = trackedBluetoothName
        self.bleAwayRSSIThreshold = bleAwayRSSIThreshold
        self.webhookCommand = webhookCommand
    }

    public static let `default` = ExteroConfig()
}
