// Contract tests for EventRule validation, EventEngine edge/hold semantics, and events.json storage.
// Verifies starter defaults, custom agent rules, seeding safety, corrupt protection, and allowHooks.

import ExteroCore
import Foundation
import XCTest

final class EventRuleTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    private func makeTempStore() throws -> TimelineStore {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("extero-event-rule-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return TimelineStore(homeURL: url)
    }

    func testStarterDefaultsMatchTransitionsWithBaselineNoFire() {
        var engine = EventEngine()
        let rules = EventRule.starterDefaults

        let s0 = DesktopState(timestamp: t0, presence: .active, audioMode: .none, place: .deskDocked)
        XCTAssertTrue(engine.evaluate(rules: rules, state: s0).isEmpty)

        // Away triggers userLeft
        let s1 = DesktopState(timestamp: t0.addingTimeInterval(1), presence: .away, audioMode: .none, place: .deskDocked)
        XCTAssertEqual(engine.evaluate(rules: rules, state: s1).map(\.event.kind), ["userLeft"])

        // Identical state emits nothing
        XCTAssertTrue(engine.evaluate(rules: rules, state: s1).isEmpty)

        // Away -> carrying triggers carryingStarted (userLeft condition stays satisfied)
        let s2 = DesktopState(timestamp: t0.addingTimeInterval(2), presence: .carrying, audioMode: .none, place: .mobile)
        XCTAssertEqual(engine.evaluate(rules: rules, state: s2).map(\.event.kind), ["carryingStarted"])

        // Return triggers userReturned
        let s3 = DesktopState(timestamp: t0.addingTimeInterval(3), presence: .active, audioMode: .none, place: .mobile)
        XCTAssertEqual(engine.evaluate(rules: rules, state: s3).map(\.event.kind), ["userReturned"])

        // Duplex audio start/end populates micClients detail
        let s4 = DesktopState(timestamp: t0.addingTimeInterval(4), presence: .active, audioMode: .duplex, place: .mobile, micClients: ["com.electron.lark"])
        let startMatches = engine.evaluate(rules: rules, state: s4)
        XCTAssertEqual(startMatches.map(\.event.kind), ["duplexAudioStarted"])
        XCTAssertEqual(startMatches.first?.event.detail, "com.electron.lark")

        let s5 = DesktopState(timestamp: t0.addingTimeInterval(5), presence: .active, audioMode: .none, place: .mobile)
        XCTAssertEqual(engine.evaluate(rules: rules, state: s5).map(\.event.kind), ["duplexAudioEnded"])
    }

    func testHoldSecondsForEnterAndExitEdges() {
        var engine = EventEngine()
        let rules = [
            EventRule(id: "slouch", edge: .enter, when: ["posture": .equals("lookingDown")], holdSeconds: 30),
            EventRule(id: "recovered", edge: .exit, when: ["posture": .equals("lookingDown")], holdSeconds: 10)
        ]

        // Baseline: facing
        XCTAssertTrue(engine.evaluate(rules: rules, state: DesktopState(timestamp: t0, presence: .active, posture: .facing)).isEmpty)

        // Brief dip (20s < 30s) resets without firing
        XCTAssertTrue(engine.evaluate(rules: rules, state: DesktopState(timestamp: t0.addingTimeInterval(1), presence: .active, posture: .lookingDown)).isEmpty)
        XCTAssertTrue(engine.evaluate(rules: rules, state: DesktopState(timestamp: t0.addingTimeInterval(21), presence: .active, posture: .lookingDown)).isEmpty)
        XCTAssertTrue(engine.evaluate(rules: rules, state: DesktopState(timestamp: t0.addingTimeInterval(22), presence: .active, posture: .facing)).isEmpty)

        // Sustained 30s fires slouch exactly once
        XCTAssertTrue(engine.evaluate(rules: rules, state: DesktopState(timestamp: t0.addingTimeInterval(30), presence: .active, posture: .lookingDown)).isEmpty)
        XCTAssertTrue(engine.evaluate(rules: rules, state: DesktopState(timestamp: t0.addingTimeInterval(59), presence: .active, posture: .lookingDown)).isEmpty)
        XCTAssertEqual(engine.evaluate(rules: rules, state: DesktopState(timestamp: t0.addingTimeInterval(60), presence: .active, posture: .lookingDown)).map(\.event.kind), ["slouch"])
        XCTAssertTrue(engine.evaluate(rules: rules, state: DesktopState(timestamp: t0.addingTimeInterval(90), presence: .active, posture: .lookingDown)).isEmpty)

        // Exit requires 10s hold
        XCTAssertTrue(engine.evaluate(rules: rules, state: DesktopState(timestamp: t0.addingTimeInterval(100), presence: .active, posture: .facing)).isEmpty)
        XCTAssertTrue(engine.evaluate(rules: rules, state: DesktopState(timestamp: t0.addingTimeInterval(109), presence: .active, posture: .facing)).isEmpty)
        XCTAssertEqual(engine.evaluate(rules: rules, state: DesktopState(timestamp: t0.addingTimeInterval(110), presence: .active, posture: .facing)).map(\.event.kind), ["recovered"])
        XCTAssertTrue(engine.evaluate(rules: rules, state: DesktopState(timestamp: t0.addingTimeInterval(120), presence: .active, posture: .facing)).isEmpty)
    }

    func testChangeEdgeAndCustomConditions() {
        var engine = EventEngine()
        let rules = [
            EventRule(id: "sync", edge: .change, watch: ["presence", "audioMode", "place"], record: false, command: "echo sync"),
            EventRule(id: "darkRoom", edge: .enter, when: ["ambientLight": .range(lt: 15, lte: nil, gt: nil, gte: nil)]),
            EventRule(id: "larkMic", edge: .enter, when: ["micClients": .contains("lark")])
        ]

        let base = DesktopState(timestamp: t0, presence: .active, audioMode: .none, place: .deskDocked, ambientLight: 100)
        XCTAssertTrue(engine.evaluate(rules: rules, state: base).isEmpty)

        let dark = DesktopState(timestamp: t0.addingTimeInterval(1), presence: .active, audioMode: .none, place: .deskDocked, ambientLight: 8)
        XCTAssertEqual(engine.evaluate(rules: rules, state: dark).map(\.event.kind), ["darkRoom"])

        let lark = DesktopState(timestamp: t0.addingTimeInterval(2), presence: .active, audioMode: .micInput, place: .deskDocked, micClients: ["com.electron.lark"], ambientLight: 8)
        let matches = engine.evaluate(rules: rules, state: lark)
        XCTAssertEqual(Set(matches.map(\.event.kind)), Set(["sync", "larkMic"]))
        XCTAssertEqual(matches.first(where: { $0.rule.id == "sync" })?.rule.record, false)
        XCTAssertEqual(matches.first(where: { $0.rule.id == "larkMic" })?.event.detail, "com.electron.lark")
    }

    func testSeedingRespectsExplicitEmptyAndProtectsCorruptFile() throws {
        let store = try makeTempStore()
        try store.seedDefaultEventsIfMissing()
        XCTAssertEqual(store.loadEventRules().count, EventRule.starterDefaults.count)

        // Writing explicit [] must NOT be overwritten by seeding
        try "[]".write(to: store.eventsURL, atomically: true, encoding: .utf8)
        try store.seedDefaultEventsIfMissing()
        XCTAssertTrue(store.loadEventRules().isEmpty)

        // Upsert, delete, and reset
        try store.upsertEventRule(EventRule(id: "r1", edge: .enter, when: ["screenLocked": .bool(true)]))
        XCTAssertEqual(store.loadEventRules().count, 1)
        XCTAssertTrue(try store.deleteEventRule(id: "r1"))
        XCTAssertFalse(try store.deleteEventRule(id: "r1"))
        try store.resetEventRulesToDefaults()
        XCTAssertEqual(store.loadEventRules().count, EventRule.starterDefaults.count)

        // Corrupt JSON throws without wiping
        let corrupt = "{broken json"
        try corrupt.write(to: store.eventsURL, atomically: true, encoding: .utf8)
        XCTAssertNil(TimelineStore.decodeEventRules(store.eventsRawData()))
        XCTAssertThrowsError(try store.loadEventRulesOrThrow())
        XCTAssertThrowsError(try store.upsertEventRule(EventRule(id: "r2", edge: .enter, when: ["screenLocked": .bool(true)])))
        XCTAssertThrowsError(try store.deleteEventRule(id: "r2"))
        XCTAssertEqual(try String(contentsOf: store.eventsURL, encoding: .utf8), corrupt)
    }

    func testAllowHooksOnlyGatesCommands() throws {
        let plain = try EventRule.fromMCPArguments(
            ["id": "dim", "when": ["ambientLight": ["lt": 10]]],
            allowHooks: false
        )
        XCTAssertEqual(plain.id, "dim")
        XCTAssertEqual(plain.edge, .enter)
        XCTAssertTrue(plain.record)

        XCTAssertThrowsError(try EventRule.fromMCPArguments(
            ["id": "dimCmd", "when": ["ambientLight": ["lt": 10]], "command": "echo hi"],
            allowHooks: false
        ))

        let watchRule = try EventRule.fromMCPArguments(["id": "sync", "watch": ["presence"]], allowHooks: true)
        XCTAssertEqual(watchRule.edge, .change)
    }
}
